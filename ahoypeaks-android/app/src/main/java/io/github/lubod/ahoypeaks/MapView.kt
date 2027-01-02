package io.github.lubod.ahoypeaks

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.util.AttributeSet
import android.util.LruCache
import android.view.GestureDetector
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.widget.OverScroller
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** The map: squares of MapPainter with the route, the recorded track, names and the position over them. */
class MapView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    class Me(val e: Double, val n: Double, val accuracy: Double)

    var maps: Maps? = null
        set(value) {
            field = value
            repaint()
        }
    /** The ski resort whose lifts and pistes are shown over a winter map, with those that are closed today. */
    var resort: Ski.Resort? = null
        private set

    fun ski(resort: Ski.Resort?, closed: Set<Int>) {
        this.resort = resort
        this.closed = closed
        repaint()
    }

    private var closed: Set<Int> = emptySet()

    /** Cycle routes instead of the trails for walking, null without the bike. */
    var bike: Bike? = null
        set(value) {
            if (field === value) return
            field = value
            repaint()
        }

    /** The old squares stay until the new ones are painted. */
    private fun repaint() {
        painter = maps?.let { MapPainter(it, density, if (resort == null) null else it.ski, closed, bike) }
        anew()
    }
    /** A tap on a name, or on the empty map with null. */
    var onPlace: (Place?) -> Unit = {}
    /** A long press on the map. */
    var onPoint: (e: Double, n: Double) -> Unit = { _, _ -> }
    var onMoved: () -> Unit = {}

    var me: Me? = null
        set(value) {
            field = value
            if (following && value != null) centre(value.e, value.n) else invalidate()
        }
    /** Where the phone points, as an azimuth in radians. */
    var azimuth: Double? = null
        set(value) {
            val old = field
            if (value == null && old == null || value != null && old != null && abs(Heading.wrap(value - old)) < 0.03) return
            field = value
            if (me != null) invalidate()
        }
    /** Where the person walks, as an azimuth in radians; null when they stand. */
    var course: Double? = null
        set(value) {
            field = value
            if (me != null) invalidate()
        }
    private val front get() = course ?: azimuth

    /** The map moves with the position until the finger moves it. */
    var following = false
    /** The direction of walking is up while the map follows the position, otherwise north is. */
    var ahead = false
        set(value) {
            field = value
            invalidate()
        }
    /** The azimuth that is up. */
    private var top = 0.0
    /** The point of the route to go to. */
    var lead: Line.Spot? = null
        set(value) {
            field = value
            invalidate()
        }
    /** The next turn of the route. */
    var turn: Line.Spot? = null
        set(value) {
            field = value
            invalidate()
        }
    var route: Route? = null
        set(value) {
            field = value
            ridden = value?.takeIf { it.net.sport == Sport.SKI }?.let { r -> maps?.ski?.legs(r)?.map { it.run }?.toSet() } ?: emptySet()
            cycled = value?.takeIf { it.net.sport == Sport.BIKE }?.let { r -> maps?.bike?.stretches(r)?.mapNotNull { it.way }?.toSet() } ?: emptySet()
            invalidate()
        }
    var track: Line? = null
        set(value) {
            field = value
            invalidate()
        }
    var chosen: Place? = null
        set(value) {
            field = value
            invalidate()
        }
    /** The lifts and pistes of the route. */
    private var ridden: Set<Run> = emptySet()
    private var cycled: Set<Way> = emptySet()
    /** A point shown by the finger on the profile. */
    var pointer: Line.Spot? = null
        set(value) {
            field = value
            invalidate()
        }
    var topInset = 0
    var bottomInset = 0
        set(value) {
            if (field != value) invalidate()
            field = value
        }
    var leftInset = 0
        set(value) {
            if (field != value) invalidate()
            field = value
        }

    var e = Network.EAST
        private set
    var n = Network.NORTH
        private set
    /** Metres in a pixel. */
    var mpp = 20.0
        private set

    private val density = resources.displayMetrics.density
    private val font = density * resources.configuration.fontScale
    private var painter: MapPainter? = null

    // --- squares ---

    private val worker = Executors.newFixedThreadPool(THREADS)
    private class Painted(val picture: Bitmap, val age: Int)

    private val ready = object : LruCache<Long, Painted>(80) {}
    @Volatile private var age = 0 // grows when the heights change
    private var wanted = ArrayDeque<Long>()
    private val started = HashSet<Long>()

    private fun key(k: Int, x: Int, y: Int) = (k.toLong() shl 50) or ((x + 100000).toLong() shl 25) or (y + 100000).toLong()

    /** Every frame says anew what it lacks; squares that have left the screen in the meantime are never drawn. */
    private fun want(keys: List<Long>) {
        if (worker.isShutdown) return
        synchronized(wanted) {
            wanted.clear()
            keys.filterTo(wanted) { it !in started }
            repeat(min(THREADS, wanted.size)) { worker.execute(::paintNext) }
        }
    }

    private fun paintNext() {
        while (true) {
            val key = synchronized(wanted) { wanted.removeFirstOrNull()?.also { started.add(it) } } ?: return
            val now = age
            val made = runCatching { painter?.paint((key shr 50).toInt(), (key shr 25 and 0x1FFFFFF).toInt() - 100000, (key and 0x1FFFFFF).toInt() - 100000) }
            made.onFailure { android.util.Log.w("AhoyPeaks", "A square of the map cannot be drawn", it) }
            synchronized(wanted) { started.remove(key) }
            made.getOrNull()?.let {
                synchronized(ready) { ready.put(key, Painted(it, now)) }
                postInvalidate()
            }
        }
    }

    /** Whether everything on the screen is drawn in full detail. */
    var complete = false
        private set

    // --- look ---

    fun centre(toE: Double, toN: Double, scale: Double = mpp) {
        mpp = scale.coerceIn(NEAREST / density, FARTHEST / density)
        e = toE.coerceIn(Network.EAST - 180000, Network.EAST + 260000)
        n = toN.coerceIn(Network.NORTH - 120000, Network.NORTH + 130000)
        onMoved()
        invalidate()
    }

    /** Shows the whole line between the insets. */
    fun fit(line: Line) = frame(line.e.min(), line.n.min(), line.e.max(), line.n.max())

    fun show(areas: List<Area>) = frame(areas.minOf { it.west }, areas.minOf { it.south }, areas.maxOf { it.east }, areas.maxOf { it.north })

    /** The middle of the part that no panel covers. */
    val middle: Utm.Point get() = upright((width + leftInset) / 2f, (height + topInset - bottomInset) / 2f).let { (x, y) -> Utm.Point(eastAt(x), northAt(y)) }

    /** Shows a rectangle of the land as large as the free part of the screen allows. */
    fun frame(west: Double, south: Double, east: Double, north: Double) {
        val freeWidth = (width - leftInset - 48 * density).coerceAtLeast(100f)
        // Margins above and below, and the button for the position; on a small screen the panel leaves no place for all of it
        val room = (height - topInset - bottomInset).toFloat()
        val spare = min(1f, room * 0.35f / (100 * density)).coerceAtLeast(0f)
        val under = bottomInset + 36 * density * spare
        val freeHeight = (room - 100 * density * spare).coerceAtLeast(60f)
        val scale = max(max((east - west) / freeWidth, (north - south) / freeHeight), 3.0 / density).coerceAtMost(FARTHEST / density)
        following = false
        top = 0.0
        centre((east + west) / 2 - leftInset / 2 * scale, (north + south) / 2 + (topInset - under) / 2 * scale, scale)
    }

    fun zoom(factor: Double, x: Float = width / 2f, y: Float = height / 2f) {
        val scale = (mpp / factor).coerceIn(NEAREST / density, FARTHEST / density)
        val (px, py) = upright(x, y)
        centre(eastAt(px) - (px - width / 2) * scale, northAt(py) + (py - height / 2) * scale, scale)
    }

    /** A point of the screen on the map that is not turned, and the other way round. Everything below is counted there. */
    private fun upright(x: Float, y: Float) = spin(x, y, top)
    private fun turned(x: Float, y: Float) = spin(x, y, -top)

    private fun spin(x: Float, y: Float, by: Double): Pair<Float, Float> {
        if (by == 0.0) return x to y
        val (dx, dy) = spun(x - width / 2f, y - height / 2f, by)
        return width / 2f + dx to height / 2f + dy
    }

    private fun spun(dx: Float, dy: Float, by: Double): Pair<Float, Float> {
        val c = cos(by).toFloat()
        val s = sin(by).toFloat()
        return dx * c - dy * s to dx * s + dy * c
    }

    /** What the screen can show on the map that is not turned. */
    private fun reach(): RectF {
        val c = abs(cos(top))
        val s = abs(sin(top))
        val w = ((width * c + height * s) / 2).toFloat()
        val h = ((width * s + height * c) / 2).toFloat()
        return RectF(width / 2f - w, height / 2f - h, width / 2f + w, height / 2f + h)
    }

    /** Goes on turning the map a little. */
    private fun turnOn() {
        val wanted = if (!following) top else if (ahead) front ?: top else 0.0
        val rest = Heading.wrap(wanted - top)
        if (rest == 0.0) return
        if (abs(rest) < 0.01) top = wanted else {
            top = Heading.wrap(top + rest * 0.25)
            postInvalidateOnAnimation()
        }
    }

    /** Keeps the position in the part of the screen that nothing covers, lower when the way ahead is up. */
    private fun hold() {
        me?.takeIf { following }?.let { put(it.e, it.n, if (ahead) 0.7f else 0.5f) }
    }

    private fun put(pe: Double, pn: Double, down: Float) {
        val (x, y) = upright((width + leftInset) / 2f, topInset + (height - topInset - bottomInset) * down)
        e = pe - (x - width / 2) * mpp
        n = pn + (y - height / 2) * mpp
    }

    /** Shows the point in the middle of the part of the screen that nothing covers. */
    fun show(pe: Double, pn: Double, scale: Double = mpp) {
        following = false
        centre(pe, pn, scale)
        put(pe, pn, 0.5f)
    }

    private fun eastAt(x: Float) = e + (x - width / 2) * mpp
    private fun northAt(y: Float) = n - (y - height / 2) * mpp
    private fun xOf(pe: Double) = ((pe - e) / mpp + width / 2).toFloat()
    private fun yOf(pn: Double) = ((n - pn) / mpp + height / 2).toFloat()

    // --- drawing ---

    private val picture = Paint(Paint.FILTER_BITMAP_FLAG)
    private val whole = Rect(0, 0, MapPainter.SIZE, MapPainter.SIZE)
    private val box = RectF()
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        strokeCap = Paint.Cap.ROUND
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { isFakeBoldText = true }
    private val arrow = Path()

    @SuppressLint("DrawAllocation")
    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(0xFFE4E6E2.toInt())
        if (maps == null) return
        turnOn()
        hold()
        canvas.save()
        canvas.rotate(Math.toDegrees(-top).toFloat(), width / 2f, height / 2f)
        squares(canvas)
        // Of dozens of lines only those of the route should be seen first
        if (resort != null && route != null) canvas.drawColor(0x8CF2F5FA.toInt())
        if (bike != null && route != null) canvas.drawColor(0x66F4F5F0)
        (chosen as? SkiPlace)?.run?.let { glow(canvas, maps!!.ski.network, it.edges, MapPainter.PISTES[it.color]) }
        (chosen as? WayPlace)?.way?.let { glow(canvas, maps!!.bike.network, it.edges, MapPainter.CYCLING[it.color]) }
        // The colour of the marks to follow is in the middle of the route
        route?.let { along(canvas, it, ROUTE, BAND, 7f) }
        track?.let { along(canvas, it, 0xE0FFFFFF.toInt(), if (resort == null) TRACK else ON_SNOW, 4f) }
        route?.let { ends(canvas, it) }
        turn?.let { ring(canvas, xOf(it.e), yOf(it.n), 11f, GOLD) }
        lead?.let(::leadOver)?.let { canvas.drawPath(it, stroke) }
        canvas.restore()
        names(canvas)
        canvas.save()
        canvas.rotate(Math.toDegrees(-top).toFloat(), width / 2f, height / 2f)
        chosen?.takeIf { (it as? SkiPlace)?.run == null && it !is WayPlace }?.let { ring(canvas, xOf(it.e), yOf(it.n), 13f, 0xFFC62828.toInt()) }
        pointer?.let {
            fill.color = Color.WHITE
            canvas.drawCircle(xOf(it.e), yOf(it.n), 9 * density, fill)
            fill.color = ROUTE
            canvas.drawCircle(xOf(it.e), yOf(it.n), 6.5f * density, fill)
        }
        me(canvas)
        canvas.restore()
        if (top != 0.0) north(canvas)
        scale(canvas)
    }

    /** A dashed line from the phone to the route. */
    private fun leadOver(to: Line.Spot): Path? {
        val at = me ?: return null
        stroke.color = ROUTE
        stroke.strokeWidth = 4 * density
        visible.rewind()
        val x = xOf(at.e)
        val y = yOf(at.n)
        val far = hypot(xOf(to.e) - x, yOf(to.n) - y)
        val part = 14 * density
        // Only the dashes near the phone are needed, the route may be far behind the edge of the screen
        for (i in 0 until min(200, (far / part).toInt())) {
            val a = i * part / far
            val b = (i * part + part * 0.45f) / far
            visible.moveTo(x + (xOf(to.e) - x) * a, y + (yOf(to.n) - y) * a)
            visible.lineTo(x + (xOf(to.e) - x) * b, y + (yOf(to.n) - y) * b)
        }
        return visible
    }

    /** Where north is when the map is turned. */
    private fun north(canvas: Canvas) {
        val x = leftInset + 32 * density
        val y = topInset + 34 * density
        fill.color = 0xE6FFFFFF.toInt()
        canvas.drawCircle(x, y, 20 * density, fill)
        canvas.save()
        canvas.rotate(Math.toDegrees(-top).toFloat(), x, y)
        arrow.rewind()
        arrow.moveTo(x, y - 18 * density)
        arrow.lineTo(x + 6 * density, y - 7 * density)
        arrow.lineTo(x - 6 * density, y - 7 * density)
        arrow.close()
        fill.color = 0xFFC62828.toInt()
        canvas.drawPath(arrow, fill)
        text.textAlign = Paint.Align.CENTER
        text.textSize = 15 * density
        text.style = Paint.Style.FILL
        text.color = 0xFF202020.toInt()
        canvas.drawText(Words.side(0.0), x, y + 9 * density, text)
        canvas.restore()
    }

    private fun squares(canvas: Canvas) {
        val k = floor(log2(mpp / 0.72)).toInt().coerceIn(0, MapPainter.LEVELS - 1)
        val size = MapPainter.SIZE * (1 shl k).toDouble()
        val reach = reach()
        val x0 = floor((eastAt(reach.left) - Network.EAST) / size).toInt()
        val x1 = floor((eastAt(reach.right) - Network.EAST) / size).toInt()
        val y0 = floor((Network.NORTH - northAt(reach.top)) / size).toInt()
        val y1 = floor((Network.NORTH - northAt(reach.bottom)) / size).toInt()
        val far = (size / mpp * 0.71).toFloat()
        val missing = ArrayList<Long>()
        for (y in y0..y1) for (x in x0..x1) {
            if (top != 0.0) { // the corners of the turned map are not seen
                val (mx, my) = turned(xOf(Network.EAST + (x + 0.5) * size), yOf(Network.NORTH - (y + 0.5) * size))
                if (mx < -far || mx > width + far || my < -far || my > height + far) continue
            }
            box.set(xOf(Network.EAST + x * size), yOf(Network.NORTH - y * size), xOf(Network.EAST + (x + 1) * size), yOf(Network.NORTH - (y + 1) * size))
            val painted = synchronized(ready) { ready[key(k, x, y)] }
            if (painted != null) canvas.drawBitmap(painted.picture, whole, box, picture) else instead(canvas, k, x, y)
            // One with the old heights stays until the new one is painted
            if (painted?.age != age) missing.add(key(k, x, y))
        }
        // The middle of the screen first
        val cx = (x0 + x1) / 2.0
        val cy = (y0 + y1) / 2.0
        missing.sortBy { hypot((it shr 25 and 0x1FFFFFF) - 100000 - cx, (it and 0x1FFFFFF) - 100000 - cy) }
        complete = missing.isEmpty()
        want(missing)
    }

    private val part = Rect()

    /** A piece of a coarser square until the right one is drawn. */
    private fun instead(canvas: Canvas, k: Int, x: Int, y: Int) {
        for (up in 1..4) {
            if (k + up >= MapPainter.LEVELS) return
            val bitmap = synchronized(ready) { ready[key(k + up, x shr up, y shr up)] }?.picture ?: continue
            val size = MapPainter.SIZE shr up
            val left = (x and ((1 shl up) - 1)) * size
            val top = (y and ((1 shl up) - 1)) * size
            part.set(left, top, left + size, top + size)
            canvas.drawBitmap(bitmap, part, box, picture)
            return
        }
    }

    /** The chosen lift, piste or cycle route. */
    private fun glow(canvas: Canvas, net: Network, edges: IntArray, color: Int) {
        visible.rewind()
        for (k in edges) for (i in net.first[k] until net.first[k + 1]) {
            val x = xOf(net.e[i] + Network.EAST)
            val y = yOf(net.n[i] + Network.NORTH)
            if (i == net.first[k]) visible.moveTo(x, y) else visible.lineTo(x, y)
        }
        stroke.color = 0xFF3A3000.toInt()
        stroke.strokeWidth = 9 * density
        canvas.drawPath(visible, stroke)
        stroke.color = GOLD
        stroke.strokeWidth = 7 * density
        canvas.drawPath(visible, stroke)
        stroke.color = color
        stroke.strokeWidth = 3 * density
        canvas.drawPath(visible, stroke)
    }

    private val visible = Path()
    private val marks = Array(maxOf(MapPainter.PISTES.size, MapPainter.CYCLING.size)) { Path() }

    /** Only what is on the screen is made into a path, a whole day's walk would be slow. Parts of a route are sorted by the colour of their marks. */
    private fun along(canvas: Canvas, line: Line, edge: Int, band: Int, width: Float) {
        visible.rewind()
        marks.forEach { it.rewind() }
        val network = (line as? Route)?.net
        val colors = if (network?.sport == Sport.SKI) MapPainter.PISTES else MapPainter.CYCLING // it begins with the marks for walking
        val m = 20 * density
        val reach = reach()
        val left = reach.left - m
        val right = reach.right + m
        val above = reach.top - m
        val below = reach.bottom + m
        var lx = xOf(line.e[0])
        var ly = yOf(line.n[0])
        var drawing = false
        var last = -1
        for (i in 1 until line.size) {
            val x = xOf(line.e[i])
            val y = yOf(line.n[i])
            val color = network?.let { val k = line.edgeAt(i); if (k < 0) -1 - k else it.color(k) } ?: 0
            if (abs(x - lx) + abs(y - ly) < 2 && i < line.size - 1 && color == last) continue
            if (max(x, lx) > left && min(x, lx) < right && max(y, ly) > above && min(y, ly) < below) {
                if (!drawing) visible.moveTo(lx, ly)
                visible.lineTo(x, y)
                if (network != null) {
                    if (!drawing || color != last) marks[color].moveTo(lx, ly)
                    marks[color].lineTo(x, y)
                }
                drawing = true
            } else drawing = false
            lx = x
            ly = y
            last = color
        }
        stroke.color = edge
        stroke.strokeWidth = (width + 3) * density
        canvas.drawPath(visible, stroke)
        stroke.color = band
        stroke.strokeWidth = width * density
        canvas.drawPath(visible, stroke)
        if (network != null) for ((i, path) in marks.withIndex()) if (!path.isEmpty) {
            stroke.color = colors[i]
            stroke.strokeWidth = 3 * density
            canvas.drawPath(path, stroke)
        }
    }

    private fun ends(canvas: Canvas, r: Route) {
        for ((i, color) in listOf(0 to 0xFF2A8A38.toInt(), r.size - 1 to 0xFFC62828.toInt())) {
            val x = xOf(r.e[i])
            val y = yOf(r.n[i])
            fill.color = Color.WHITE
            canvas.drawCircle(x, y, 8.5f * density, fill)
            fill.color = color
            canvas.drawCircle(x, y, 6 * density, fill)
        }
    }

    private fun ring(canvas: Canvas, x: Float, y: Float, size: Float, color: Int) {
        stroke.color = Color.WHITE
        stroke.strokeWidth = 6 * density
        canvas.drawCircle(x, y, size * density, stroke)
        stroke.color = color
        stroke.strokeWidth = 3 * density
        canvas.drawCircle(x, y, size * density, stroke)
    }

    private fun me(canvas: Canvas) {
        val at = me ?: return
        val x = xOf(at.e)
        val y = yOf(at.n)
        fill.color = 0x2E1976D2
        canvas.drawCircle(x, y, max(14 * density, (at.accuracy / mpp).toFloat()), fill)
        front?.let { a ->
            fun point(angle: Double, far: Float, first: Boolean) {
                val px = x + (far * density * sin(angle)).toFloat()
                val py = y - (far * density * cos(angle)).toFloat()
                if (first) arrow.moveTo(px, py) else arrow.lineTo(px, py)
            }
            arrow.rewind()
            point(a, 27f, true)
            point(a + 0.55, 13f, false)
            point(a - 0.55, 13f, false)
            arrow.close()
            fill.color = 0xFF1976D2.toInt()
            canvas.drawPath(arrow, fill)
        }
        fill.color = Color.WHITE
        canvas.drawCircle(x, y, 10 * density, fill)
        fill.color = 0xFF1976D2.toInt()
        canvas.drawCircle(x, y, 7 * density, fill)
    }

    private fun scale(canvas: Canvas) {
        val most = 110 * density * mpp
        val round = 10.0.pow(floor(ln(most) / ln(10.0)))
        val metres = listOf(5.0, 2.0, 1.0).first { it * round <= most } * round
        val long = (metres / mpp).toFloat()
        val x = leftInset + 14 * density
        val y = height - bottomInset - 12 * density
        for ((w, c) in listOf(5f to Color.WHITE, 2f to 0xFF303030.toInt())) {
            stroke.color = c
            stroke.strokeWidth = w * density
            canvas.drawLine(x, y, x + long, y, stroke)
        }
        text.textSize = 12 * font
        text.textAlign = Paint.Align.LEFT
        halo(canvas, if (metres < 1000) "${metres.toInt()} m" else "${(metres / 1000).toInt()} km", x, y - 6 * density, 0xFF303030.toInt())
    }

    private fun halo(canvas: Canvas, words: String, x: Float, y: Float, color: Int) {
        text.style = Paint.Style.STROKE
        text.strokeWidth = 3.2f * density
        text.strokeJoin = Paint.Join.ROUND
        text.color = 0xE6FFFFFF.toInt()
        canvas.drawText(words, x, y, text)
        text.style = Paint.Style.FILL
        text.color = color
        canvas.drawText(words, x, y, text)
    }

    // --- names ---

    private class Name(val place: Place, val x: Float, val y: Float, val box: RectF)

    private val shown = ArrayList<Name>()

    /** Names on the screen, the most important first. */
    fun names(): List<String> = shown.map { it.place.name }

    /** Importance of a place at a scale of `dp` metres in a dp, 0 when it is not shown. */
    private fun rank(p: Place, dp: Double): Double = if (p is WayPlace) (if (p.way.ref.isNotEmpty()) 2.35 + min(1.0, p.way.metres / 60_000) else if (dp < 6 || route != null) 1.5 else 0.0) else if (p is SkiPlace) {
        val run = p.run
        if (run == null) (if (dp > 40) 0.0 else if (p === resort?.base || p === resort?.top) 5.0 else 4.0)
        else if (run.ref.isEmpty() || dp > 24 || route != null && run !in ridden) 0.0 else 2.5 + min(1.0, run.metres / 4000)
    } else when (p.kind) {
        Kind.PEAK -> if (p.alone > dp * 40) ln(p.alone / dp) / ln(10.0) + (if (p.note.isEmpty()) 0.0 else 0.6) else 0.0
        Kind.HUT -> if (dp < 45) 2.9 else 0.0
        Kind.START -> when {
            p.note == Maps.POST -> if (dp < 7) 1.0 else 0.0
            p.note == "Mesto" -> if (dp < 260) 3.4 else 0.0
            else -> if (dp < 50) 2.3 else 0.0
        }
        Kind.PASS -> if (dp < 22) 2.2 else 0.0
        Kind.WATER -> if (dp < 18) 2.1 else 0.0
        Kind.SIGHT -> if (dp < 16) 2.0 else 0.0
    }

    private fun names(canvas: Canvas) {
        shown.clear()
        val dp = mpp * density
        val reach = reach()
        val west = eastAt(reach.left)
        val east = eastAt(reach.right)
        val south = northAt(reach.bottom)
        val north = northAt(reach.top)
        val found = ArrayList<Pair<Double, Place>>()
        fun look(p: Place) {
            if (p.e < west || p.e > east || p.n < south || p.n > north) return
            val (x, y) = turned(xOf(p.e), yOf(p.n))
            if (x < leftInset || x > width || y < 0 || y > height - bottomInset) return
            val r = if (p === chosen) 9.0 else if (resort == null || p is SkiPlace) rank(p, dp) else winter(p, dp)
            if (r > 0) found.add(r to p)
        }
        maps!!.places.forEach(::look)
        resort?.let { r ->
            r.stations.forEach(::look)
            r.runs.forEach { look(it.place) }
        }
        bike?.let { b ->
            // The farther the map, the fewer boards of the same route
            val step = (dp / 12).toInt().coerceAtLeast(1)
            for (w in b.ways) if (w in cycled || route == null && w.metres > dp * 130) for (i in step / 2 until w.places.size step step) look(w.places[i])
        }
        if (resort == null && bike == null && dp < 7) maps!!.posts.forEach(::look)
        found.sortByDescending { it.first }
        text.textAlign = Paint.Align.CENTER
        // Places under the buttons and the scale stay without names
        val taken = arrayListOf(
            RectF(width - 66 * density, 0f, width.toFloat(), topInset + 176 * density),
            RectF(leftInset.toFloat(), height - bottomInset - 32 * density, leftInset + 130 * density, height.toFloat()),
            if (top == 0.0) RectF() else RectF(leftInset.toFloat(), 0f, leftInset + 56 * density, topInset + 58 * density),
        )
        for ((_, p) in found) {
            if (shown.size >= 60) break
            val (x, y) = turned(xOf(p.e), yOf(p.n))
            val run = (p as? SkiPlace)?.run
            if (run != null) {
                badge(canvas, p, run.ref, MapPainter.PISTES[run.color], x, y, taken, run.edges[0] in closed)
                continue
            }
            if (p is WayPlace) {
                badge(canvas, p, p.way.board, MapPainter.CYCLING[p.way.color], x, y, taken, false)
                continue
            }
            val post = p.note == Maps.POST
            text.textSize = (if (post) 11f else 13f) * font
            val wide = text.measureText(p.name) / 2
            val b = RectF(x - max(wide, 9 * density), y - 8 * density, x + max(wide, 9 * density), y + (if (post || p.kind == Kind.START) 20 else 33) * font)
            if (taken.any { RectF.intersects(it, b) }) continue
            taken.add(b)
            shown.add(Name(p, x, y, b))
            val color = if (post) 0xFF4A4A4A.toInt() else COLORS.getValue(p.kind)
            if (post) {
                fill.color = Color.WHITE
                canvas.drawCircle(x, y, 4 * density, fill)
                fill.color = 0xFF5A4630.toInt()
                canvas.drawCircle(x, y, 2.8f * density, fill)
            } else if (p is SkiPlace) {
                fill.color = Color.WHITE
                canvas.drawCircle(x, y, 5.5f * density, fill)
                fill.color = MapPainter.PISTES[Ski.LIFT]
                canvas.drawCircle(x, y, 3.8f * density, fill)
            } else if (p.kind != Kind.START) {
                text.textSize = 14 * font
                halo(canvas, p.kind.symbol, x, y + 5 * font, color)
            }
            text.textSize = (if (post) 11f else 13f) * font
            val line = y + (if (post) 16 else if (p is SkiPlace) 18 else if (p.kind == Kind.START) 5 else 19) * font
            halo(canvas, p.name, x, line, color)
            if (!post && p.kind != Kind.START && p.height > 0) {
                text.textSize = 11 * font
                halo(canvas, "${p.height}", x, line + 12 * font, color)
            }
        }
    }

    /** In the winter only what a skier looks for is left: summits, huts and villages, all behind the stations. */
    private fun winter(p: Place, dp: Double): Double = when (p.kind) {
        Kind.PEAK, Kind.HUT -> rank(p, dp).coerceAtMost(2.0)
        Kind.START -> if (p.note == "Mesto") rank(p, dp) else 0.0
        else -> 0.0
    }

    /** The number of a piste, a lift or a cycle route on its colour, as on their boards. */
    private fun badge(canvas: Canvas, p: Place, words: String, color: Int, x: Float, y: Float, taken: ArrayList<RectF>, shut: Boolean) {
        text.textSize = 12 * font
        val wide = max(text.measureText(words) / 2 + 5 * density, 10 * density)
        val b = RectF(x - wide, y - 9 * font, x + wide, y + 9 * font)
        if (taken.any { RectF.intersects(it, b) }) return
        taken.add(b)
        shown.add(Name(p, x, y, b))
        fill.color = Color.WHITE
        canvas.drawRoundRect(b.left - 1.5f * density, b.top - 1.5f * density, b.right + 1.5f * density, b.bottom + 1.5f * density, 6 * density, 6 * density, fill)
        fill.color = color
        canvas.drawRoundRect(b, 5 * density, 5 * density, fill)
        text.style = Paint.Style.FILL
        text.color = if (color == MapPainter.TRAILS[3]) 0xFF202020.toInt() else Color.WHITE // white on yellow cannot be read
        canvas.drawText(words, x, y + 4.3f * font, text)
        if (shut) {
            stroke.color = Color.WHITE
            stroke.strokeWidth = 4 * density
            canvas.drawLine(b.left, b.bottom, b.right, b.top, stroke)
            stroke.color = 0xFFD72328.toInt()
            stroke.strokeWidth = 2 * density
            canvas.drawLine(b.left, b.bottom, b.right, b.top, stroke)
        }
    }

    // --- fingers ---

    private val scroller = OverScroller(context)
    private var flungX = 0
    private var flungY = 0

    override fun computeScroll() {
        if (!scroller.computeScrollOffset()) return
        val (dx, dy) = spun((scroller.currX - flungX).toFloat(), (scroller.currY - flungY).toFloat(), top)
        centre(e - dx * mpp, n + dy * mpp)
        flungX = scroller.currX
        flungY = scroller.currY
    }

    private val pinch = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScale(d: ScaleGestureDetector): Boolean {
            zoom(d.scaleFactor.toDouble(), d.focusX, d.focusY)
            return true
        }
    })
    private val touch = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(ev: MotionEvent): Boolean {
            scroller.forceFinished(true)
            return true
        }

        override fun onScroll(a: MotionEvent?, b: MotionEvent, dx: Float, dy: Float): Boolean {
            following = false
            val (x, y) = spun(dx, dy, top)
            centre(e + x * mpp, n - y * mpp)
            return true
        }

        override fun onFling(a: MotionEvent?, b: MotionEvent, vx: Float, vy: Float): Boolean {
            flungX = 0
            flungY = 0
            scroller.fling(0, 0, vx.toInt(), vy.toInt(), -20000, 20000, -20000, 20000)
            invalidate()
            return true
        }

        override fun onDoubleTap(ev: MotionEvent): Boolean {
            zoom(2.0, ev.x, ev.y)
            return true
        }

        override fun onSingleTapConfirmed(ev: MotionEvent): Boolean {
            performClick()
            val near = shown.filter { it.box.contains(ev.x, ev.y) || hypot(it.x - ev.x, it.y - ev.y) < 26 * density }.minByOrNull { hypot(it.x - ev.x, it.y - ev.y) }
            // A lift, a piste or a cycle route can be tapped anywhere
            val (x, y) = upright(ev.x, ev.y)
            onPlace(near?.place ?: if (resort != null) maps?.ski?.at(eastAt(x), northAt(y), 18 * density * mpp)?.place else bike?.at(eastAt(x), northAt(y), 18 * density * mpp)?.let { all ->
                // The next tap chooses the next route on the same road
                all.getOrNull((all.indexOf((chosen as? WayPlace)?.way) + 1) % maxOf(all.size, 1))?.nearest(eastAt(x), northAt(y))
            })
            return true
        }

        override fun onLongPress(ev: MotionEvent) {
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            val (x, y) = upright(ev.x, ev.y)
            onPoint(eastAt(x), northAt(y))
        }
    })

    @SuppressLint("ClickableViewAccessibility") // a tap calls performClick in the detector
    override fun onTouchEvent(ev: MotionEvent): Boolean {
        pinch.onTouchEvent(ev)
        if (!pinch.isInProgress) touch.onTouchEvent(ev)
        return true
    }

    /** The land has other heights now. */
    fun anew() {
        age++
        invalidate()
    }

    /** Lets the drawn squares go, they take tens of megabytes. */
    fun rest() {
        synchronized(wanted) { wanted.clear() }
        synchronized(ready) { ready.evictAll() }
    }

    fun close() {
        worker.shutdownNow()
    }

    companion object {
        private val THREADS = (Runtime.getRuntime().availableProcessors() - 2).coerceIn(1, 3)
        private const val NEAREST = 1.8 // metres in a dp
        private const val FARTHEST = 1000.0 // all the maps fit on a narrow phone
        private const val ROUTE = 0xFF7B1FA2.toInt()
        private const val BAND = 0xFFF0DCF7.toInt()
        private const val GOLD = 0xFFE8A800.toInt()
        private const val TRACK = 0xFF212121.toInt()
        const val ON_SNOW = 0xFFF57C00.toInt() // a black track would look like a piste
        private val COLORS = mapOf(
            Kind.PEAK to 0xFF4E3420.toInt(), Kind.HUT to 0xFF8E1B1B.toInt(), Kind.PASS to 0xFF5A4630.toInt(),
            Kind.WATER to 0xFF1B5E8C.toInt(), Kind.SIGHT to 0xFF6A1B7A.toInt(), Kind.START to 0xFF202020.toInt(),
        )
    }
}
