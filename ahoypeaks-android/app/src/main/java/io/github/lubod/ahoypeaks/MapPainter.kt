package io.github.lubod.ahoypeaks

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathDashPathEffect
import android.graphics.RectF
import java.util.Calendar
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Draws squares of the map: shaded land with its cover, contours, water, roads and marked trails. `density` is pixels per dp. */
class MapPainter(private val maps: Maps, private val density: Float, /** Winter with pistes and lifts. */ private val ski: Ski? = null, private val closed: Set<Int> = emptySet(), /** Cycle routes instead of the trails. */ private val bike: Bike? = null) {
    private fun line(color: Int, width: Float, vararg dash: Float) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        strokeCap = if (dash.isEmpty()) Paint.Cap.ROUND else Paint.Cap.BUTT
        this.color = color
        strokeWidth = width * density
        if (dash.isNotEmpty()) pathEffect = DashPathEffect(FloatArray(dash.size) { dash[it] * density }, 0f)
    }

    private val covers = if (ski == null) COVER else WINTER
    private val today = Calendar.getInstance().let { (it.get(Calendar.MONTH) + 1) * 100 + it.get(Calendar.DAY_OF_MONTH) }
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
    private val contour = line(0x55895A2B, 0.6f)
    private val thickContour = line(0x88895A2B.toInt(), 1.0f)
    private val water = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFFA6D2EA.toInt() }
    private val shore = line(0xFF4D8FB8.toInt(), 0.7f)
    private val stream = line(0xFF5B9CC4.toInt(), 0.8f)
    private val river = line(0xFF4D8FB8.toInt(), 1.7f)
    private val path = line(0xFF7D6142.toInt(), 0.9f, 3.5f, 2f)
    private val track = line(0xFF8C6C48.toInt(), 1.2f, 8f, 2f)
    private val minorEdge = line(0xFF9B9184.toInt(), 2.4f)
    private val minor = line(Color.WHITE, 1.5f)
    private val roadEdge = line(0xFF8D7A5C.toInt(), 4.0f)
    private val road = line(0xFFFCE5A2.toInt(), 2.8f)
    private val thinRoad = line(0xFFC29B4A.toInt(), 1.3f)
    private val rail = line(0xFF555555.toInt(), 1.8f)
    private val sleepers = line(Color.WHITE, 1.0f, 4f, 4f)
    private val lift = line(0xFF3C3C3C.toInt(), 1.0f)
    private val trailEdge = line(0xE6FFFFFF.toInt(), 3.8f)
    private val marks = TRAILS.map { line(it, 2.2f) }
    private val dashes = TRAILS.map { line(it, 2.2f, 6f, 6f) }
    private val thinMarks = TRAILS.map { line(it, 1.4f) }
    private val shut = line(0xF0FFFFFF.toInt(), 2.4f, 5f, 4f)
    private val aid = line(0xFF202020.toInt(), 5.0f, 1.2f, 1.8f)

    /** Square number (x, y) from EAST and NORTH to the south-east, with pixels of 2^k metres. */
    fun paint(k: Int, x: Int, y: Int): Bitmap {
        val mpp = (1 shl k).toDouble()
        val west = Network.EAST + x * SIZE * mpp
        val north = Network.NORTH - y * SIZE * mpp
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val side = SIZE / STEP + 3 // one more point on each side for the slopes
        val land = maps.relief.window(west - STEP * mpp, north + STEP * mpp, STEP * mpp, side)
        canvas.drawBitmap(shaded(land, side, STEP * mpp), null, RectF(-STEP * 1.5f, -STEP * 1.5f, SIZE + STEP * 1.5f, SIZE + STEP * 1.5f), smooth)
        contours(canvas, land, side, k)
        val margin = 8 * density * mpp
        val all = maps.lines.inside(west - margin, north - SIZE * mpp - margin, west + SIZE * mpp + margin, north + margin)
        lines(canvas, all, k, west, north, mpp)
        if (bike != null) cycling(canvas, bike, k, west, north, mpp, margin)
        else if (ski == null) trails(canvas, k, west, north, mpp, margin) else {
            trails(canvas, max(k, 5), west, north, mpp, margin)
            canvas.drawColor(0x59F7FAFF) // under the snow everything is paler
            pistes(canvas, ski, k, west, north, mpp, margin)
        }
        return bitmap
    }

    private fun shaded(w: Relief.Window, side: Int, step: Double): Bitmap {
        val pixels = IntArray(side * side)
        val h = w.heights
        val soft = if (step < 3) 3 else if (step < 5) 1 else 0
        val steep = (if (step < 30) 1.0 else if (step < 130) 1.6 else 2.6) / (2 * step)
        for (r in 0 until side) for (c in 0 until side) {
            val at = r * side + c
            val here = h[at]
            if (here.isNaN()) {
                pixels[at] = NOTHING
                continue
            }
            val l = h[if (c > 0) at - 1 else at].let { if (it.isNaN()) here else it }
            val e = h[if (c < side - 1) at + 1 else at].let { if (it.isNaN()) here else it }
            val u = h[if (r > 0) at - side else at].let { if (it.isNaN()) here else it }
            val d = h[if (r < side - 1) at + side else at].let { if (it.isNaN()) here else it }
            val dx = (e - l) * steep
            val dy = (d - u) * steep // to the south
            // Light from the north-west, as on every map
            val light = (0.5 * dx + 0.5 * dy + 0.7071) / sqrt(1 + dx * dx + dy * dy) / 0.7071
            val f = (0.52 + 0.48 * light).coerceIn(0.50, 1.08)
            // The cover has cells of 10 m; from near their edges are blurred
            var red = 0
            var green = 0
            var blue = 0
            var count = 0
            for (i in max(0, r - soft)..min(side - 1, r + soft)) for (j in max(0, c - soft)..min(side - 1, c + soft)) {
                val cover = covers[w.cover[i * side + j].toInt()]
                red += cover shr 16 and 255
                green += cover shr 8 and 255
                blue += cover and 255
                count++
            }
            pixels[at] = Color.rgb(min(255, (red * f / count).toInt()), min(255, (green * f / count).toInt()), min(255, (blue * (0.12 + 0.88 * f) / count).toInt()))
        }
        return Bitmap.createBitmap(pixels, side, side, Bitmap.Config.ARGB_8888)
    }

    /** Lines of the same height by marching squares. */
    private fun contours(canvas: Canvas, w: Relief.Window, side: Int, k: Int) {
        val gap = when (k) { 0, 1 -> 10; 2 -> 20; 3 -> 50; 4 -> 100; else -> return }
        val many = if (gap == 20) 5 else if (gap == 50) 4 else 5
        val h = w.heights
        var thin = FloatArray(4096)
        var thick = FloatArray(1024)
        var thinSize = 0
        var thickSize = 0
        val x = FloatArray(4)
        val y = FloatArray(4)
        for (r in 1 until side - 2) for (c in 1 until side - 2) {
            val a = h[r * side + c]
            val b = h[r * side + c + 1]
            val d = h[(r + 1) * side + c]
            val e = h[(r + 1) * side + c + 1]
            val low = min(min(a, b), min(d, e))
            val high = max(max(a, b), max(d, e))
            if (low.isNaN() || high.isNaN()) continue
            var level = (floor(low / gap) + 1).toInt()
            while (level * gap <= high) {
                val v = level * gap.toFloat()
                var n = 0
                fun cut(p: Float, q: Float, px: Int, py: Int, qx: Int, qy: Int) {
                    if ((p < v) != (q < v)) {
                        val t = (v - p) / (q - p)
                        x[n] = (c - 1 + px + t * (qx - px)) * STEP
                        y[n++] = (r - 1 + py + t * (qy - py)) * STEP
                    }
                }
                cut(a, b, 0, 0, 1, 0)
                cut(b, e, 1, 0, 1, 1)
                cut(e, d, 1, 1, 0, 1)
                cut(d, a, 0, 1, 0, 0)
                for (i in 0 until n - 1 step 2) {
                    if (level % many == 0) {
                        if (thickSize + 4 > thick.size) thick = thick.copyOf(thick.size * 2)
                        thick[thickSize++] = x[i]; thick[thickSize++] = y[i]; thick[thickSize++] = x[i + 1]; thick[thickSize++] = y[i + 1]
                    } else {
                        if (thinSize + 4 > thin.size) thin = thin.copyOf(thin.size * 2)
                        thin[thinSize++] = x[i]; thin[thinSize++] = y[i]; thin[thinSize++] = x[i + 1]; thin[thinSize++] = y[i + 1]
                    }
                }
                level++
            }
        }
        canvas.drawLines(thin, 0, thinSize, contour)
        canvas.drawLines(thick, 0, thickSize, thickContour)
    }

    private fun lines(canvas: Canvas, all: IntArray, k: Int, west: Double, north: Double, mpp: Double) {
        val by = arrayOfNulls<Path>(9)
        for (i in all) {
            val kind = maps.lines.kind[i].toInt()
            if (k > UNTIL[kind]) continue
            val p = by[kind] ?: Path().also { by[kind] = it }
            add(p, maps.lines.e, maps.lines.n, maps.lines.first[i], maps.lines.first[i + 1], west, north, mpp)
        }
        by[MapLines.STREAM]?.let { canvas.drawPath(it, stream) }
        by[MapLines.RIVER]?.let { canvas.drawPath(it, if (k > 3) stream else river) }
        by[MapLines.SHORE]?.let {
            canvas.drawPath(it, water)
            if (k < 5) canvas.drawPath(it, shore)
        }
        by[MapLines.PATH]?.let { canvas.drawPath(it, path) }
        by[MapLines.TRACK]?.let { canvas.drawPath(it, track) }
        by[MapLines.MINOR]?.let {
            canvas.drawPath(it, minorEdge)
            canvas.drawPath(it, minor)
        }
        by[MapLines.RAIL]?.let {
            canvas.drawPath(it, if (k > 4) lift else rail)
            if (k <= 4) canvas.drawPath(it, sleepers)
        }
        by[MapLines.ROAD]?.let {
            if (k <= 4) {
                canvas.drawPath(it, roadEdge)
                canvas.drawPath(it, road)
            } else canvas.drawPath(it, thinRoad)
        }
        by[MapLines.LIFT]?.let { canvas.drawPath(it, lift) }
    }

    private val pisteEdge = line(0xF2FFFFFF.toInt(), 5.4f)
    private val pistes = PISTES.map { line(it, 3.4f) }
    private val liftEdge = line(0xE6FFFFFF.toInt(), 4.2f)
    private val cable = line(PISTES[Ski.LIFT], 1.8f)
    private val barred = line(0xF2FFFFFF.toInt(), 2.6f, 5f, 4f)
    private val arrows = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.WHITE
        strokeWidth = 1.2f * density
        pathEffect = PathDashPathEffect(Path().apply { // a small arrow down the piste
            for (side in intArrayOf(-1, 1)) {
                moveTo(-1.6f * density, side * 1.7f * density)
                lineTo(1.2f * density, 0f)
                lineTo(-0.2f * density, 0f)
                lineTo(-3f * density, side * 1.7f * density)
                close()
            }
        }, 46 * density, 23 * density, PathDashPathEffect.Style.ROTATE)
    }

    private fun pistes(canvas: Canvas, ski: Ski, k: Int, west: Double, north: Double, mpp: Double, margin: Double) {
        val w = west - margin
        val s = north - SIZE * mpp - margin
        val e = west + SIZE * mpp + margin
        val n = north + margin
        for (a in ski.surfaces) if (a.touches(w, s, e, n)) {
            water.color = PISTES[a.level] and 0xFFFFFF or 0x38000000
            canvas.drawPath(Path().also { add(it, a.e, a.n, 0, a.e.size, west, north, mpp) }, water)
        }
        val net = ski.network
        val found = (0 until net.edges).filter { ski.runs[it] != null && net.touches(it, w, s, e, n) }.sortedByDescending { net.color(it) != Ski.LIFT }
        val ways = found.map { edge -> Path().also { add(it, net.e, net.n, net.first[edge], net.first[edge + 1], west, north, mpp) } }
        for ((i, edge) in found.withIndex()) if (net.color(edge) != Ski.LIFT) canvas.drawPath(ways[i], pisteEdge)
        for ((i, edge) in found.withIndex()) {
            val color = net.color(edge)
            if (color == Ski.LIFT) {
                canvas.drawPath(ways[i], liftEdge)
                canvas.drawPath(ways[i], cable)
            } else {
                canvas.drawPath(ways[i], pistes[color])
                if (k <= 3) canvas.drawPath(ways[i], arrows)
            }
            if (edge in closed) canvas.drawPath(ways[i], barred)
        }
    }

    private val cycleEdge = line(0xF2FFFFFF.toInt(), 6.2f)
    private val cycles = CYCLING.map { line(it, 3.6f) }
    private val cycleDashes = CYCLING.map { line(it, 3.6f, 9f, 9f) }
    private val thinCycles = CYCLING.map { line(it, 2f) }

    private fun cycling(canvas: Canvas, bike: Bike, k: Int, west: Double, north: Double, mpp: Double, margin: Double) {
        val net = bike.network
        val found = (0 until net.edges).filter { net.color(it) <= Bike.OTHER && net.touches(it, west - margin, north - SIZE * mpp - margin, west + SIZE * mpp + margin, north + margin) }
            .sortedByDescending { net.color(it) }
        val ways = found.map { edge -> Path().also { add(it, net.e, net.n, net.first[edge], net.first[edge + 1], west, north, mpp) } }
        if (k <= 5) for (p in ways) canvas.drawPath(p, cycleEdge)
        for ((i, edge) in found.withIndex()) {
            canvas.drawPath(ways[i], (if (k <= 5) cycles else thinCycles)[net.color(edge)])
            // The colours of the other routes on the same road alternate with the first one
            if (k <= 4) for (c in bike.ways(edge).map { it.color }.distinct()) if (c != net.color(edge) && c != Bike.OTHER) canvas.drawPath(ways[i], cycleDashes[c])
        }
    }

    private fun trails(canvas: Canvas, k: Int, west: Double, north: Double, mpp: Double, margin: Double) {
        val net = maps.network
        val found = (0 until net.edges).filter { net.touches(it, west - margin, north - SIZE * mpp - margin, west + SIZE * mpp + margin, north + margin) }
        val ways = found.map { edge -> Path().also { add(it, net.e, net.n, net.first[edge], net.first[edge + 1], west, north, mpp) } }
        if (k <= 4) for (p in ways) canvas.drawPath(p, trailEdge)
        for ((i, edge) in found.withIndex()) {
            canvas.drawPath(ways[i], (if (k <= 4) marks else thinMarks)[net.color(edge)])
            // The other marks of the same trail alternate with the first one
            if (k <= 4) for (c in TRAILS.indices) if (c != net.color(edge) && net.colors(edge) shr c and 1 == 1) canvas.drawPath(ways[i], dashes[c])
        }
        fun parts(paint: Paint, wanted: (Int) -> Boolean) {
            for (edge in found) {
                var from = -1
                for (i in net.first[edge] until net.first[edge + 1]) {
                    val on = wanted(i)
                    if (on && from < 0) from = i
                    if (from >= 0 && (!on || i == net.first[edge + 1] - 1)) {
                        val until = if (on) i + 1 else i
                        if (until > from + 1) canvas.drawPath(Path().also { add(it, net.e, net.n, from, until, west, north, mpp) }, paint)
                        from = -1
                    }
                }
            }
        }
        // Trails closed today are interrupted by white
        if (k <= 4) parts(shut) { net.closed(it)?.holds(today) == true }
        if (k <= 2) parts(aid, net::marked)
    }

    companion object {
        /** Points nearer than a pixel and a half to the last one are left out. */
        fun add(path: Path, e: FloatArray, n: FloatArray, from: Int, until: Int, west: Double, north: Double, mpp: Double) {
            val w = (west - Network.EAST).toFloat()
            val s = (north - Network.NORTH).toFloat()
            val f = (1 / mpp).toFloat()
            var lx = 0f
            var ly = 0f
            for (i in from until until) {
                val x = (e[i] - w) * f
                val y = (s - n[i]) * f
                if (i == from) path.moveTo(x, y) else {
                    val dx = x - lx
                    val dy = y - ly
                    if (dx * dx + dy * dy < 2.2f && i < until - 1) continue
                    path.lineTo(x, y)
                }
                lx = x
                ly = y
            }
        }

        const val SIZE = 512
        const val LEVELS = 9
        private const val STEP = 2 // pixels between heights
        private const val NOTHING = 0xFFE4E6E2.toInt()
        val TRAILS = intArrayOf(0xFFD92B2B.toInt(), 0xFF1F5FBF.toInt(), 0xFF2A8A38.toInt(), 0xFFF2B400.toInt()) // red, blue, green, yellow as in network.dat
        /** The same colours for cycle routes, one without them, a road, a track, a path, a cycleway and no way at all. */
        val CYCLING = TRAILS + intArrayOf(0xFF37424A.toInt(), 0xFF6E6E6E.toInt(), 0xFF8C6C48.toInt(), 0xFFB5651D.toInt(), 0xFF2F7FA8.toInt(), 0xFF8E44AD.toInt())
        /** Land beyond the maps, forest, dwarf pine, grass, scree, rock, fields and meadows, houses. */
        private val COVER = intArrayOf(0xE6E7E1, 0xC6DDAE, 0xD6E3B4, 0xEBEFCB, 0xE2DED6, 0xD3CFC9, 0xF6F2DC, 0xE9D9CF)
        private val WINTER = intArrayOf(0xEEF0F2, 0xC9D8CD, 0xDAE5DD, 0xF2F6F8, 0xE6E9EE, 0xD6DAE1, 0xF7F9FA, 0xE6DAD4)
        /** Pistes by their level, then lifts and ways on foot. */
        val PISTES = intArrayOf(0xFF1E9646.toInt(), 0xFF1464D7.toInt(), 0xFFD72328.toInt(), 0xFF161616.toInt(), 0xFF3C3C46.toInt(), 0xFF8A8A92.toInt())
        /** The coarsest level every kind of line is drawn at, in the order of MapLines. */
        private val UNTIL = intArrayOf(7, 4, 3, 2, 6, 3, 6, 5, 7)
    }
}
