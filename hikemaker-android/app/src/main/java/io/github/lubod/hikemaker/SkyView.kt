package io.github.lubod.hikemaker

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.util.AttributeSet
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import kotlin.properties.Delegates
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** Draws the outlines of the ridges and the names of places over the camera picture, or over a drawn landscape without the camera. */
class SkyView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    /** Fills in the current look; false while the direction is not known yet. */
    var look: (Gaze) -> Boolean = { false }
    /** Focal length in pixels of this view. */
    var focal: () -> Double = { Lens.forAngle(65.0, width, height) }
    var onDrag: (dx: Float, dy: Float) -> Unit = { _, _ -> }
    var onPinch: (factor: Float) -> Unit = {}
    var onPlace: (Seen?) -> Unit = {}
    var kinds: Set<Kind> by drawn(Kind.entries.toSet())
    /** Brighter outlines while the user lays them over the mountains. */
    var aligning by drawn(false)
    /** Whether the land is drawn; false over the camera picture. */
    var landscape by drawn(true)
    /** Space at the edges taken by the system bars and the lower panel. */
    var topInset by drawn(0)
    var bottomInset by drawn(0)

    var panorama: Panorama? = null
        set(value) {
            field = value
            shot = null
            val pixels = value?.picture
            if (pixels != null) {
                val bitmap = Bitmap.createBitmap(pixels, Panorama.SHOT_COLUMNS, Panorama.SHOT_ROWS, Bitmap.Config.ARGB_8888)
                shot = BitmapShader(bitmap, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            }
            shown.clear()
            invalidate()
        }
    private var shot: BitmapShader? = null
    private val painted get() = landscape && shot != null

    private class Label(val seen: Seen, val box: RectF, val x: Float, val y: Float, val row: Int) {
        val foot = if (box.top > y) box.top else box.bottom
    }

    /** Whether the line from a name to its place runs over another name. */
    private fun crosses(line: Label, name: Label) = line.x > name.box.left - 3 * density && line.x < name.box.right + 3 * density &&
        min(line.foot, line.y) < name.box.bottom && max(line.foot, line.y) > name.box.top

    private val gaze = Gaze()
    private val shown = LinkedHashMap<Place, Label>()
    private val density = resources.displayMetrics.density
    private val font = resources.displayMetrics.density * resources.configuration.fontScale
    private val point = FloatArray(2)
    private var lines = FloatArray(4096)

    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private val plate = Paint(Paint.ANTI_ALIAS_FLAG)
    private val big = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 14 * font; textAlign = Paint.Align.CENTER; isFakeBoldText = true }
    private val small = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 11.5f * font; textAlign = Paint.Align.CENTER; color = PALE }
    private val ground = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val air = Paint()

    private fun <T> drawn(first: T) = Delegates.observable(first) { _, old, new -> if (old != new) invalidate() }

    /** Draws again only when the look has moved, which spares the battery. */
    private val watch = object : Runnable {
        private val now = Gaze()

        override fun run() {
            if (!isAttachedToWindow || panorama == null) return
            if (look(now) && (now.differs(gaze, 0.0002) || focal() != lastFocal)) invalidate() else postOnAnimation(this)
        }
    }
    private var lastFocal = 0.0

    @SuppressLint("DrawAllocation")
    override fun onDraw(canvas: Canvas) {
        removeCallbacks(watch)
        postOnAnimation(watch)
        val view = panorama ?: return
        if (!look(gaze)) return
        val f = focal()
        lastFocal = f
        if (f <= 0) return // the camera is not ready yet
        if (painted) {
            sky(canvas, f)
            land(canvas, f)
        }
        ridges(canvas, view, f)
        labels(canvas, view, f)
        ribbon(canvas, f)
    }

    /** Puts the picture of the direction (east, north, up) into `point`; false when it is behind the camera. */
    private fun project(e: Double, n: Double, u: Double, f: Double): Boolean {
        val z = e * gaze.ahead[0] + n * gaze.ahead[1] + u * gaze.ahead[2]
        if (z < 0.12) return false
        point[0] = (width / 2.0 + f * (e * gaze.right[0] + n * gaze.right[1] + u * gaze.right[2]) / z).toFloat()
        point[1] = (height / 2.0 - f * (e * gaze.up[0] + n * gaze.up[1] + u * gaze.up[2]) / z).toFloat()
        return true
    }

    /** Half of the angle that has to be looked through around the azimuth of the camera. */
    private fun reach(f: Double): Double {
        val half = kotlin.math.atan(hypot(width.toDouble(), height.toDouble()) / 2 / f)
        val slant = cos(min(PI / 2, kotlin.math.abs(gaze.pitch) + half * 0.6))
        return if (slant < 0.25) PI else min(PI, half / slant + 0.05)
    }

    private fun ridges(canvas: Canvas, view: Panorama, f: Double) {
        val columns = Panorama.COLUMNS
        val half = (reach(f) / (2 * PI) * columns).toInt().coerceAtMost(columns / 2 - 1)
        val middle = (gaze.azimuth / (2 * PI) * columns).toInt() + columns
        // Three bands of distance, the farther the thinner, and a dark edge under all of them
        for (band in 0..2) {
            var size = 0
            for (i in -half until half) {
                val c = (middle + i) % columns
                for (k in view.first[c] until view.first[c + 1]) {
                    val d = view.distance[k]
                    if ((if (d < 3000) 0 else if (d < 12000) 1 else 2) != band) continue
                    if (!project(Panorama.sine[c], Panorama.cosine[c], view.left[k].toDouble(), f)) continue
                    val x = point[0]
                    val y = point[1]
                    if (!project(Panorama.sine[c + 1], Panorama.cosine[c + 1], view.right[k].toDouble(), f)) continue
                    if (max(x, point[0]) < 0 || min(x, point[0]) > width || max(y, point[1]) < 0 || min(y, point[1]) > height) continue
                    if (size + 4 > lines.size) lines = lines.copyOf(lines.size * 2)
                    lines[size++] = x
                    lines[size++] = y
                    lines[size++] = point[0]
                    lines[size++] = point[1]
                }
            }
            val wide = (if (band == 0) 2.2f else if (band == 1) 1.7f else 1.3f) * (if (painted) 0.6f else 1f) * density
            ink.strokeWidth = wide + (if (painted) 1f else 2f) * density
            ink.color = if (painted) 0x30101C20 else 0x66101C20
            canvas.drawLines(lines, 0, size, ink)
            ink.strokeWidth = wide
            ink.color = if (aligning) ALIGN else if (painted) RIDGE else LINE
            canvas.drawLines(lines, 0, size, ink)
        }
    }

    private class Wish(val seen: Seen, val x: Float, val y: Float, val before: Label?) {
        // A name that is on the screen stays there until a clearly more important one needs its room
        val score = seen.score * (if (before == null) 1.0 else 1.6)
    }

    private fun labels(canvas: Canvas, view: Panorama, f: Double) {
        val wishes = ArrayList<Wish>()
        val least = 0.05 * min(1.0, Lens.forAngle(65.0, width, height) / f) // a closer look shows also lesser summits
        for (s in view.seen) {
            if (s.score < least) break
            if (s.place.kind !in kinds || !project(s.east, s.north, s.slope, f)) continue
            val before = shown[s.place]
            val edge = (if (before == null) 6 else -24) * density // a name comes in a bit later than it goes out
            if (point[0] < edge || point[0] > width - edge || point[1] < topInset + edge || point[1] > height - bottomInset - edge) continue
            wishes += Wish(s, point[0], point[1], before)
        }
        wishes.sortByDescending { it.score }
        val taken = ArrayList<Label>()
        for (wish in wishes) {
            if (taken.size >= MOST) break
            val s = wish.seen
            val w = max(big.measureText(title(s)), small.measureText(facts(s))) + 16 * density
            val h = big.textSize + small.textSize + 15 * density
            val left = (wish.x - w / 2).coerceIn(4 * density, max(4 * density, width - w - 4 * density))
            // Places on the skyline have their names in the sky, one over another; those in front of higher land below them
            for (k in -1..ROWS) {
                val row = if (k < 0) wish.before?.row ?: continue else if (s.onSkyline) k else (k + ROWS) % (ROWS + 1)
                val bottom = if (row < ROWS) wish.y - (26 + row * 8) * density - row * h else wish.y + 26 * density + h
                val box = RectF(left, bottom - h, left + w, bottom)
                if (box.top < topInset + RIBBON * density || box.bottom > height - bottomInset) continue
                val label = Label(s, box, wish.x, wish.y, row)
                if (taken.any { RectF.intersects(it.box, box) || crosses(it, label) || crosses(label, it) }) continue
                taken += label
                break
            }
        }
        shown.clear()
        for (l in taken) {
            ink.strokeWidth = 3.5f * density
            ink.color = 0x70101C20
            canvas.drawLine(l.x, l.foot, l.x, l.y, ink)
            ink.strokeWidth = 1.5f * density
            ink.color = color(l.seen.place.kind)
            canvas.drawLine(l.x, l.foot, l.x, l.y, ink)
            canvas.drawCircle(l.x, l.y, 3 * density, ink)
        }
        for (l in taken) {
            plate.color = PLATE
            canvas.drawRoundRect(l.box, 7 * density, 7 * density, plate)
            big.color = color(l.seen.place.kind)
            canvas.drawText(title(l.seen), l.box.centerX(), l.box.top + big.textSize + 3 * density, big)
            canvas.drawText(facts(l.seen), l.box.centerX(), l.box.bottom - 6 * density, small)
            shown[l.seen.place] = l
        }
    }

    private fun title(s: Seen) = "${s.place.kind.symbol} ${s.place.name}"

    private fun facts(s: Seen) = "${Words.metres(s.place.height)} · ${Words.distance(s.distance)}"

    /** The compass along the upper edge. */
    private fun ribbon(canvas: Canvas, f: Double) {
        val y = topInset.toFloat()
        plate.color = 0x80101C20.toInt()
        canvas.drawRect(0f, 0f, width.toFloat(), y + RIBBON * density, plate)
        val middle = Math.toDegrees(gaze.azimuth)
        val perDegree = f * PI / 180
        val half = ceil(width / 2 / perDegree).toInt() + 5
        val from = Math.floorDiv((middle - half).toInt(), 5) * 5
        ink.color = PALE
        for (a in from..(middle + half).toInt() step 5) {
            val x = (width / 2 + (a - middle) * perDegree).toFloat()
            val side = Math.floorMod(a, 45) == 0
            ink.strokeWidth = (if (side) 2f else 1f) * density
            canvas.drawLine(x, y + (if (side) 19 else if (a % 15 == 0) 22 else 25) * density, x, y + 29 * density, ink)
            if (side) {
                big.color = if (Math.floorMod(a, 360) == 0) NORTH else Color.WHITE
                canvas.drawText(Words.side(Math.toRadians(a.toDouble())), x, y + 15 * density, big)
            }
        }
        ink.color = LINE
        ink.strokeWidth = 2.5f * density
        canvas.drawLine(width / 2f, y + 20 * density, width / 2f, y + RIBBON * density, ink)
    }

    private fun sky(canvas: Canvas, f: Double) {
        val horizon = (height / 2.0 + f * kotlin.math.tan(gaze.pitch.coerceIn(-1.3, 1.3))).toFloat()
        val deep = (f * 0.9).toFloat()
        // Under the lower edge of the drawn land is dark ground
        air.shader = LinearGradient(
            0f, horizon - deep, 0f, horizon + deep, intArrayOf(0xFF5E93C8.toInt(), HAZE, HAZE, GROUND, GROUND), floatArrayOf(0f, 0.5f, 0.55f, 0.7f, 1f), Shader.TileMode.CLAMP,
        )
        canvas.drawPaint(air)
    }

    /** The drawn land as a net of cells, each bent the way the camera would see it. */
    private fun land(canvas: Canvas, f: Double) {
        val acrossAll = 120 // cells around
        val down = 20
        val half = ceil(reach(f) / (2 * PI) * acrossAll).toInt().coerceAtMost(acrossAll / 2)
        val middle = Math.floorMod(Math.floor(gaze.azimuth / (2 * PI) * acrossAll).toInt(), acrossAll)
        val corner = FloatArray((down + 1) * 2)
        val before = FloatArray((down + 1) * 2)
        val verts = FloatArray((2 * half + 1) * down * 12)
        val texts = FloatArray(verts.size)
        var size = 0
        val cell = Panorama.SHOT_COLUMNS.toFloat() / acrossAll
        for (i in -half..half + 1) {
            val a = (middle + i) * 2 * PI / acrossAll
            val u = (Math.floorMod(middle + i - 1, acrossAll) * cell)
            for (r in 0..down) {
                val angle = Math.toRadians(Panorama.SHOT_TOP - r * (Panorama.SHOT_TOP - Panorama.SHOT_BOTTOM) / down)
                if (project(kotlin.math.sin(a), cos(a), kotlin.math.tan(angle), f)) {
                    corner[r * 2] = point[0]
                    corner[r * 2 + 1] = point[1]
                } else {
                    corner[r * 2] = Float.NaN
                }
            }
            if (i > -half) for (r in 0 until down) {
                if (corner[r * 2].isNaN() || corner[r * 2 + 2].isNaN() || before[r * 2].isNaN() || before[r * 2 + 2].isNaN()) continue
                if (size + 12 > verts.size) break
                val v0 = r * Panorama.SHOT_ROWS.toFloat() / down
                val v1 = (r + 1) * Panorama.SHOT_ROWS.toFloat() / down
                for (k in CELL) {
                    val east = k and 1
                    val low = k shr 1
                    val from = if (east == 1) corner else before
                    verts[size] = from[(r + low) * 2]
                    verts[size + 1] = from[(r + low) * 2 + 1]
                    texts[size] = u + east * cell
                    texts[size + 1] = if (low == 1) v1 else v0
                    size += 2
                }
            }
            corner.copyInto(before)
        }
        ground.shader = shot
        canvas.drawVertices(Canvas.VertexMode.TRIANGLES, size, verts, 0, texts, 0, null, 0, null, 0, 0, ground)
    }

    private val pinch = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScale(detector: ScaleGestureDetector): Boolean {
            onPinch(detector.scaleFactor)
            return true
        }
    })
    private val touch = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent) = true

        override fun onScroll(e1: MotionEvent?, e2: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
            if (!pinch.isInProgress && e2.pointerCount == 1) onDrag(-distanceX, -distanceY)
            return true
        }

        override fun onSingleTapUp(e: MotionEvent): Boolean {
            val slack = 6 * density
            onPlace(shown.values.firstOrNull { it.box.contains(e.x, e.y) || hypot(e.x - it.x, e.y - it.y) < 3 * slack }?.seen)
            performClick()
            return true
        }
    }).apply { setIsLongpressEnabled(false) } // a finger that rests before it drags must not stop the drag

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        pinch.onTouchEvent(event)
        touch.onTouchEvent(event)
        return true
    }

    /** Names on the screen now. */
    fun names(): List<String> = shown.keys.map { it.name }

    private fun color(kind: Kind): Int = when (kind) {
        Kind.PEAK -> 0xFFFFEDBD.toInt()
        Kind.HUT -> 0xFFFFBD75.toInt()
        Kind.PASS -> 0xFFE6DCC2.toInt()
        Kind.WATER -> 0xFF9EDBFF.toInt()
        Kind.SIGHT -> 0xFFF0CCFF.toInt()
        Kind.START -> 0xFFB8F0A8.toInt()
    }

    private companion object {
        const val MOST = 13
        const val ROWS = 7
        const val RIBBON = 34
        val CELL = intArrayOf(0, 1, 2, 1, 3, 2) // corners of two triangles: bit 0 east, bit 1 lower
        val PALE = 0xFFE8EAE4.toInt()
        val PLATE = 0xD0101C20.toInt()
        val HAZE = 0xFFC4DBEA.toInt()
        val GROUND = 0xFF2E3D30.toInt()
        val RIDGE = 0xFFE9E3CC.toInt()
        val LINE = 0xFFFFD45C.toInt()
        val ALIGN = 0xFF5CF2FF.toInt()
        val NORTH = 0xFFFF8A70.toInt()
    }
}
