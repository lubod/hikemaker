package io.github.lubod.hikemaker

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.ceil
import kotlin.math.max

/** Heights along a route or a track; the finger reads them. */
class ProfileView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    var line: Line? = null
        set(value) {
            if (field === value) return
            field = value
            pointed = null
            shape = null
            invalidate()
        }
    /** Metres walked from the start, drawn as done. */
    var done: Double? = null
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }
    var onPoint: (Line.Spot?) -> Unit = {}
    var pointed: Line.Spot? = null
        private set

    private val density = resources.displayMetrics.density
    private val font = density * resources.configuration.fontScale
    private var shape: Path? = null
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 11 * font
        color = 0xFFE8EAE4.toInt()
    }

    private val left get() = 42 * font
    private val right get() = width - 8 * density
    private val top get() = 8 * font
    private val bottom get() = height - 17 * font
    private var low = 0.0
    private var high = 1.0

    private fun x(at: Double) = (left + (right - left) * at / max(1.0, line!!.length)).toFloat()
    private fun y(h: Double) = (bottom - (bottom - top) * (h - low) / (high - low)).toFloat()

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        shape = null
    }

    override fun onDraw(canvas: Canvas) {
        val l = line ?: return
        // At least 100 m between the edges, so that a walk on the flat does not look like mountains
        val middle = (l.low + l.high) / 2.0
        val half = max(50.0, (l.high - l.low) * 0.55)
        low = middle - half
        high = middle + half
        val gap = listOf(20, 50, 100, 200, 500, 1000).first { (high - low) / it <= 4.5 }
        text.textAlign = Paint.Align.RIGHT
        ink.style = Paint.Style.STROKE
        ink.strokeWidth = density
        ink.color = 0x40FFFFFF
        for (v in ceil(low / gap).toInt()..(high / gap).toInt()) {
            val at = y(v * gap.toDouble())
            canvas.drawLine(left, at, right, at, ink)
            canvas.drawText("${v * gap}", left - 5 * density, at + 4 * font, text)
        }
        val km = l.length / 1000
        val every = listOf(0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0).first { km / it <= 6 }
        text.textAlign = Paint.Align.CENTER
        var k = 1
        while (k * every < km * 0.97) {
            val v = k++ * every
            canvas.drawText((if (every < 1) "%.1f".format(v).replace('.', ',') else "${v.toInt()}") + if (k == 2) " km" else "", x(v * 1000), height - 4 * density, text)
        }
        val area = shape ?: Path().also { p ->
            p.moveTo(x(0.0), bottom)
            var last = -9f
            for (i in 0 until l.size) {
                val at = x(l.at[i])
                if (at - last < 1 && i < l.size - 1) continue
                p.lineTo(at, y(l.h[i].toDouble()))
                last = at
            }
            p.lineTo(x(l.length), bottom)
            p.close()
            shape = p
        }
        ink.style = Paint.Style.FILL
        ink.color = 0xB0FFD45C.toInt()
        canvas.drawPath(area, ink)
        done?.let {
            canvas.save()
            canvas.clipRect(left, 0f, x(it.coerceIn(0.0, l.length)), bottom)
            ink.color = 0xFF8FB0B4.toInt()
            canvas.drawPath(area, ink)
            canvas.restore()
        }
        if (l is Route) {
            // Chains and ladders
            ink.color = 0xFFE53935.toInt()
            for (i in 1 until l.size) if (l.aided(i)) canvas.drawRect(x(l.at[i - 1]), bottom, max(x(l.at[i]), x(l.at[i - 1]) + 2 * density), bottom + 3 * density, ink)
        }
        pointed?.let {
            ink.color = Color.WHITE
            canvas.drawRect(x(it.at) - density * 0.7f, top, x(it.at) + density * 0.7f, bottom, ink)
            canvas.drawCircle(x(it.at), y(it.h), 4 * density, ink)
        }
    }

    @SuppressLint("ClickableViewAccessibility") // the finger only reads the heights
    override fun onTouchEvent(ev: MotionEvent): Boolean {
        val l = line ?: return false
        parent.requestDisallowInterceptTouchEvent(true)
        pointed = if (ev.actionMasked == MotionEvent.ACTION_UP || ev.actionMasked == MotionEvent.ACTION_CANCEL) null else l.spot((ev.x - left) / (right - left) * l.length)
        onPoint(pointed)
        invalidate()
        return true
    }
}
