package io.github.lubod.hikeahead

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.CornerPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.opengl.GLES30.*
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max

/** Trails, roads, water and the route painted from above and laid on the land: a small detailed picture around the camera and two larger ones. */
class Carpet(private val maps: Maps, private val workers: Workers) {
    class Sheet(val mpp: Double) {
        val size = mpp * PIXELS
        var texture = 0
        /** The middle of what is on the graphics card. */
        var e = Double.NaN
        var n = Double.NaN
        @Volatile var made: Made? = null
        var wantedE = Double.NaN
        var wantedN = Double.NaN
        var version = -1
    }
    class Made(val e: Double, val n: Double, val pixels: ByteBuffer, val version: Int)

    val sheets = listOf(Sheet(0.2), Sheet(1.6), Sheet(12.8))
    @Volatile private var route: Line? = null
    @Volatile private var version = 0

    /** From afar the route has to be wider. */
    var far = false
        set(value) {
            if (field == value) return
            field = value
            version++
        }

    fun show(line: Line?) {
        route = line
        version++
    }

    fun start() = sheets.forEach {
        it.texture = Gl.texture(wrap = GL_CLAMP_TO_EDGE)
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, PIXELS, PIXELS, 0, GL_RGBA, GL_UNSIGNED_BYTE, null)
        it.e = Double.NaN
        it.wantedE = Double.NaN
        it.made = null
    }

    val complete get() = sheets.all { !it.e.isNaN() && it.e == it.wantedE && it.n == it.wantedN && it.version == version }

    /** Paints again what the camera has left; puts at most one finished picture on the graphics card. */
    fun move(e: Double, n: Double) {
        for (s in sheets) {
            val grid = s.size / 16
            if (s.wantedE.isNaN() || abs(s.wantedE - e) > s.size * 0.14 || abs(s.wantedN - n) > s.size * 0.14 || s.version != version) {
                val toE = floor(e / grid + 0.5) * grid
                val toN = floor(n / grid + 0.5) * grid
                s.wantedE = toE
                s.wantedN = toN
                val number = version
                s.version = number
                workers.add(-1e9 + s.mpp) { if (s.wantedE == toE && s.wantedN == toN) s.made = Made(toE, toN, paint(toE, toN, s.mpp), number) }
            }
        }
        val s = sheets.firstOrNull { it.made != null } ?: return
        val made = s.made!!
        s.made = null
        glActiveTexture(GL_TEXTURE0)
        glBindTexture(GL_TEXTURE_2D, s.texture)
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, PIXELS, PIXELS, GL_RGBA, GL_UNSIGNED_BYTE, made.pixels)
        glGenerateMipmap(GL_TEXTURE_2D)
        s.e = made.e
        s.n = made.n
    }

    private fun paint(e: Double, n: Double, mpp: Double): ByteBuffer {
        val bitmap = Bitmap.createBitmap(PIXELS, PIXELS, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val half = PIXELS * mpp / 2
        ways(canvas, maps, e - half, n + half, mpp, PIXELS) { kind -> look(kind, mpp) }
        route?.let { r ->
            val p = Path()
            val from = FloatArray(r.size) { (r.e[it] - Network.EAST).toFloat() }
            val to = FloatArray(r.size) { (r.n[it] - Network.NORTH).toFloat() }
            MapPainter.add(p, from, to, 0, r.size, e - half, n + half, mpp)
            // Near only a narrow strip in the middle of the path, from afar wide enough to be seen
            if (mpp > 1) canvas.drawPath(p, pen(0x90402010.toInt(), 1f, 5f, mpp))
            canvas.drawPath(p, pen(if (mpp < 1) 0xB0FFC93C.toInt() else 0xF0FFC93C.toInt(), if (far) 1.3f else 0.45f, if (mpp < 1) 1f else 3f, mpp))
        }
        val out = Gl.pixels(bitmap)
        bitmap.recycle()
        return out
    }

    private fun look(kind: Int, mpp: Double): Paint? = when (kind) {
        MapLines.STREAM -> if (mpp < 5) pen(WATER, 1.6f, 1.2f, mpp) else null
        MapLines.RIVER -> pen(WATER, 9f, 1.4f, mpp)
        MapLines.SHORE -> Paint(Paint.ANTI_ALIAS_FLAG).apply { color = WATER }
        MapLines.PATH -> if (mpp < 1) pen(0x90846B4C.toInt(), 0.9f, 1f, mpp) else if (mpp < 5) pen(0x50846B4C, 1f, 1f, mpp) else null
        MapLines.TRACK -> if (mpp < 5) pen(0xB08A7454.toInt(), 2.8f, 1f, mpp) else null
        MapLines.MINOR -> if (mpp < 5) pen(0xF08B8880.toInt(), 4f, 1.2f, mpp) else null
        MapLines.ROAD -> pen(0xFF77767A.toInt(), 7f, 1f, mpp)
        MapLines.RAIL -> if (mpp < 5) pen(0xFF6E6257.toInt(), 3f, 1f, mpp) else null
        TRAIL -> if (mpp < 5) pen(0xE8A08A68.toInt(), 1.3f, 1.3f, mpp) else pen(0x80A08A68.toInt(), 1f, 1f, mpp)
        else -> null
    }

    companion object {
        const val PIXELS = 1024
        const val TRAIL = 100
        /** No red at all: the shader knows water by it. */
        private const val WATER = 0xFF003848.toInt()

        /** A line so many metres wide, but at least `least` pixels. */
        fun pen(color: Int, metres: Float, least: Float, mpp: Double) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeJoin = Paint.Join.ROUND
            strokeCap = Paint.Cap.ROUND
            this.color = color
            strokeWidth = max((metres / mpp).toFloat(), least)
            if (mpp < 5) pathEffect = CornerPathEffect((5 / mpp).toFloat()) // nobody turns on the spot
        }

        /** Draws everything that lies on the land, with the paints `look` gives to the kinds of MapLines and to TRAIL. */
        fun ways(canvas: Canvas, maps: Maps, west: Double, north: Double, mpp: Double, pixels: Int, look: (Int) -> Paint?) {
            val size = pixels * mpp
            val margin = 12.0
            val by = HashMap<Int, Path>()
            val lines = maps.lines
            for (i in lines.inside(west - margin, north - size - margin, west + size + margin, north + margin)) {
                val kind = lines.kind[i].toInt()
                MapPainter.add(by.getOrPut(kind) { Path() }, lines.e, lines.n, lines.first[i], lines.first[i + 1], west, north, mpp)
            }
            val net = maps.network
            for (i in 0 until net.edges) if (net.touches(i, west - margin, north - size - margin, west + size + margin, north + margin)) {
                MapPainter.add(by.getOrPut(TRAIL) { Path() }, net.e, net.n, net.first[i], net.first[i + 1], west, north, mpp)
            }
            for (kind in ORDER) by[kind]?.let { path -> look(kind)?.let { canvas.drawPath(path, it) } }
        }

        private val ORDER = intArrayOf(MapLines.STREAM, MapLines.RIVER, MapLines.SHORE, MapLines.PATH, MapLines.TRACK, MapLines.MINOR, MapLines.RAIL, MapLines.ROAD, TRAIL)
        /** For the mask of Plants: where nothing grows; `more` metres stay free beside the ways. */
        fun clearing(kind: Int, more: Float, mpp: Double): Paint? = when (kind) {
            MapLines.SHORE -> Paint().apply { color = Color.BLACK }
            MapLines.ROAD -> pen(Color.BLACK, 8f + 2 * more, 1f, mpp)
            MapLines.MINOR, MapLines.RAIL, MapLines.RIVER -> pen(Color.BLACK, 5f + 2 * more, 1f, mpp)
            MapLines.TRACK -> pen(Color.BLACK, 2.6f + 1.2f * more, 1f, mpp)
            TRAIL -> pen(Color.BLACK, 1.4f + 2 * more, 1f, mpp)
            MapLines.STREAM -> pen(Color.BLACK, 1.8f + more, 1f, mpp)
            MapLines.PATH -> pen(Color.BLACK, 0.8f + more, 1f, mpp)
            else -> null
        }
    }
}
