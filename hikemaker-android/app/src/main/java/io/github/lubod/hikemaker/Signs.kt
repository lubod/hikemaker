package io.github.lubod.hikemaker

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** Chooses the places whose names belong to the picture of the 3D walk. Used only by the thread that draws. */
class Signs(places: List<Place>) {
    /** A place in the picture: x to the right and y down from 0 to 1, metres from the camera. */
    class Mark(val place: Place, val x: Float, val y: Float, val far: Double)

    /** A point of the picture, from 0 to 1. */
    class Spot(val x: Float, val y: Float)

    private class Sign(val place: Place) {
        var weight = 0.0
        var seen = false
        var known = false
    }

    private val all = places.map(::Sign)
    private var near = emptyList<Sign>()
    private var e = Double.NaN
    private var n = Double.NaN
    private var next = 0
    private val point = DoubleArray(3)

    private fun around(look: Look) {
        if (hypot(look.e - e, look.n - n) < 150) return
        e = look.e
        n = look.n
        for (s in all) {
            val p = s.place
            val d = hypot(p.e - e, p.n - n)
            s.weight = when {
                d > if (p.kind == Kind.PEAK) 35_000.0 else if (p.kind == Kind.HUT) 6000.0 else 3000.0 -> 0.0
                p.kind == Kind.PEAK -> min(p.alone, 5000.0) / (d + 700)
                else -> p.kind.weight * 2500 / (d + 400)
            }
            if (s.weight == 0.0) s.known = false
        }
        near = all.filter { it.weight > 0.02 }.sortedByDescending { it.weight }.take(120)
    }

    /** The most important first. Only a few places are checked at once, whether the land hides them. */
    fun marks(look: Look, visible: (Double, Double, Double) -> Boolean): List<Mark> {
        around(look)
        val found = ArrayList<Mark>()
        val inside = ArrayList<Sign>()
        for (s in near) {
            val p = s.place
            val far = hypot(p.e - look.e, p.n - look.n)
            if (far < 15) continue
            val top = p.ground + if (p.kind == Kind.HUT) 11.0 else 3.0
            look.project(p.e - look.e, top - far * far * Scene.CURVE - look.h, look.n - p.n, point)
            if (point[2] <= 0 || abs(point[0]) > 1 || abs(point[1]) > 1) continue
            inside.add(s)
            if (s.known && s.seen) found.add(Mark(p, (0.5 + point[0] / 2).toFloat(), (0.5 - point[1] / 2).toFloat(), far))
        }
        for (k in 0 until min(CHECKS, inside.size)) {
            val s = inside[(next + k) % inside.size]
            s.seen = visible(s.place.e, s.place.n, s.place.ground + if (s.place.kind == Kind.HUT) 8.0 else 1.0)
            s.known = true
        }
        next = if (inside.isEmpty()) 0 else (next + CHECKS) % inside.size
        return found
    }

    /** Where the head of the person is when the camera is far from them. */
    fun person(look: Look): Spot? {
        if (!look.person || hypot(look.e - look.personE, look.n - look.personN) < 40) return null
        look.project(look.personE - look.e, look.personH + 2 - look.h, look.n - look.personN, point)
        return if (point[2] <= 0) null else Spot((0.5 + point[0] / 2).toFloat(), (0.5 - point[1] / 2).toFloat())
    }

    private companion object {
        const val CHECKS = 6
    }
}

/** Names over the 3D walk, the stick for free walking, and the fingers: one turns the view, two move the camera away. */
class SignsView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    /** x and y from -1 to 1, to the right and ahead. */
    var onStick: (Double, Double) -> Unit = { _, _ -> }
    var onDrag: (dx: Float, dy: Float) -> Unit = { _, _ -> }
    var onPinch: (factor: Float) -> Unit = {}
    var onPlace: (Place) -> Unit = {}
    /** Space at the edges taken by the system bars and the panel. */
    var topInset = 0
    var bottomInset = 0
        set(value) {
            field = value
            invalidate()
        }
    var leftInset = 0
        set(value) {
            field = value
            invalidate()
        }

    /** Where the buttons in the upper right corner are; no names go under them. */
    val buttons = RectF()

    @Volatile private var marks: List<Signs.Mark> = emptyList()
    @Volatile private var person: Signs.Spot? = null
    private val arrow = Path()
    private val density = resources.displayMetrics.density
    private val font = density * resources.configuration.fontScale
    private val boxes = ArrayList<Pair<RectF, Place>>()
    private val big = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 13 * font; textAlign = Paint.Align.CENTER; isFakeBoldText = true; color = Color.WHITE }
    private val small = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 11 * font; textAlign = Paint.Align.CENTER; color = 0xFFE8EAE4.toInt() }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG)

    /** From the thread that draws. */
    fun show(new: List<Signs.Mark>, who: Signs.Spot? = null) {
        // Nothing is drawn again while nothing moves
        val old = marks
        if (new.size == old.size && new.indices.all { new[it].place === old[it].place && abs(new[it].x - old[it].x) + abs(new[it].y - old[it].y) < 2e-4f } && who?.x == person?.x && who?.y == person?.y) return
        marks = new
        person = who
        postInvalidateOnAnimation()
    }

    /** What can be read now. */
    fun names(): List<String> = boxes.map { it.second.name }

    private val stickSize get() = 46 * density
    /** Beside the panel the person would stand under it, so there it is on the other side. */
    private val stickX get() = if (leftInset > 0) buttons.right - 72 * density else 72 * density
    private val stickY get() = height - bottomInset - 72 * density
    private var thumbX = 0f
    private var thumbY = 0f

    override fun onDraw(canvas: Canvas) {
        boxes.clear()
        person?.let { p ->
            val x = p.x * width
            val y = p.y * height
            arrow.rewind()
            arrow.moveTo(x, y)
            arrow.lineTo(x - 8 * density, y - 14 * density)
            arrow.lineTo(x + 8 * density, y - 14 * density)
            arrow.close()
            ink.style = Paint.Style.STROKE
            ink.strokeWidth = 3 * density
            ink.color = 0xC0101C20.toInt()
            canvas.drawPath(arrow, ink)
            ink.style = Paint.Style.FILL
            ink.color = 0xFFFFD45C.toInt()
            canvas.drawPath(arrow, ink)
        }
        for (m in marks) {
            val x = m.x * width
            val y = m.y * height
            if (y > height - bottomInset) continue
            val name = "${m.place.kind.symbol} ${m.place.name}"
            val facts = if (m.place.kind == Kind.PEAK || m.place.kind == Kind.HUT) "${Words.metres(m.place.height)} · ${Words.distance(m.far)}" else Words.distance(m.far)
            val half = max(big.measureText(name), small.measureText(facts)) / 2 + 6 * density
            val tall = 32 * font
            if (x - half < 0 || x + half > width) continue
            var box: RectF? = null
            for (row in 0..3) {
                val bottom = y - 16 * density - row * (tall + 3 * density)
                if (bottom - tall < topInset + 4 * density) break
                val b = RectF(x - half, bottom - tall, x + half, bottom)
                if (!RectF.intersects(buttons, b) && boxes.none { (o, _) -> RectF.intersects(o, b) }) {
                    box = b
                    break
                }
            }
            if (box == null) continue
            boxes.add(box to m.place)
            ink.color = 0xB0FFFFFF.toInt()
            ink.strokeWidth = density
            canvas.drawLine(x, box.bottom, x, y, ink)
            ink.color = 0x96101C20.toInt()
            canvas.drawRoundRect(box, 7 * density, 7 * density, ink)
            canvas.drawText(name, x, box.top + 14 * font, big)
            canvas.drawText(facts, x, box.top + 27 * font, small)
        }
        ink.color = 0x46101C20
        canvas.drawCircle(stickX, stickY, stickSize, ink)
        ink.color = if (stick >= 0) 0xD0FFD45C.toInt() else 0x8CE8EAE4.toInt()
        canvas.drawCircle(stickX + thumbX, stickY + thumbY, 20 * density, ink)
    }

    private var stick = -1 // the finger on the stick
    private var lastX = 0f
    private var lastY = 0f
    private var lastSpread = 0f
    private var fingers = 0
    private var moved = 0f
    private var tap = false

    private fun steer(x: Float, y: Float) {
        val far = max(1f, hypot(x, y) / stickSize)
        thumbX = x / far
        thumbY = y / far
        onStick((thumbX / stickSize).toDouble(), (-thumbY / stickSize).toDouble())
        invalidate()
    }

    @SuppressLint("ClickableViewAccessibility") // the buttons under the picture do the same
    override fun onTouchEvent(ev: MotionEvent): Boolean {
        val i = ev.actionIndex
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                val onStick = stick < 0 && hypot(ev.getX(i) - stickX, ev.getY(i) - stickY) < stickSize * 1.35f
                if (onStick) stick = ev.getPointerId(i)
                if (ev.actionMasked == MotionEvent.ACTION_DOWN) moved = 0f
                tap = ev.actionMasked == MotionEvent.ACTION_DOWN && !onStick
            }
            MotionEvent.ACTION_UP -> if (tap && moved < 8 * density) {
                boxes.firstOrNull { (b, _) -> ev.x > b.left - 4 * density && ev.x < b.right + 4 * density && ev.y > b.top - 6 * density && ev.y < b.bottom + 6 * density }?.let { onPlace(it.second) }
            }
        }
        val gone = when (ev.actionMasked) {
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> -1
            MotionEvent.ACTION_POINTER_UP -> i
            else -> -2
        }
        // The middle of the fingers that are not on the stick, and how far they are from each other
        var x = 0f
        var y = 0f
        var count = 0
        var first = -1
        var spread = 0f
        var steered = false
        for (k in 0 until ev.pointerCount) {
            if (gone == -1 || k == gone) continue
            if (ev.getPointerId(k) == stick) {
                steer(ev.getX(k) - stickX, ev.getY(k) - stickY)
                steered = true
                continue
            }
            if (first < 0) first = k else if (count == 1) spread = hypot(ev.getX(k) - ev.getX(first), ev.getY(k) - ev.getY(first))
            x += ev.getX(k)
            y += ev.getY(k)
            count++
        }
        if (stick >= 0 && !steered) {
            stick = -1
            steer(0f, 0f)
        }
        if (count > 0) {
            x /= count
            y /= count
            if (count == fingers) {
                moved += hypot(x - lastX, y - lastY)
                if (moved > 4 * density) onDrag(x - lastX, y - lastY)
                if (count > 1 && lastSpread > 20 * density && spread > 20 * density) onPinch(spread / lastSpread)
            }
            lastX = x
            lastY = y
            lastSpread = spread
        }
        fingers = count
        return true
    }
}
