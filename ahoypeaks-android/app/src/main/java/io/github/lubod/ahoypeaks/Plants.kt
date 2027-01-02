package io.github.lubod.ahoypeaks

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.opengl.GLES30.*
import java.nio.ByteBuffer
import java.util.Random
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max

/** Trees, dwarf pines and grass around the camera: pictures from walk/trees.webp that turn to it. The same plants always stand in the same places. */
class Plants(private val maps: Maps, private val workers: Workers) {
    class Tile(val west: Double, val north: Double) {
        @Volatile var data: ByteBuffer? = null
        var array = 0
        var buffer = 0
        var count = 0
        var used = 0L
        var asked = false
        var done = false
    }

    private val fine = maps.land.areas.first { it.name == "slovensky_raj" }.fine
    private val huts = maps.places.filter { it.kind == Kind.HUT }
    private val yard = Paint().apply { color = Color.BLACK }

    /** Plants of one kind of density: `size` metres of a tile, seen to `reach` metres. */
    inner class Layer(val size: Double, val reach: Double, private val make: (Tile, Random) -> ArrayList<FloatArray>) {
        private val tiles = HashMap<Long, Tile>()
        private val near = ArrayList<Tile>()
        var complete = false
            private set

        fun start() = tiles.clear()

        fun choose(e: Double, n: Double, frame: Long, uploads: Int): List<Tile> {
            near.clear()
            complete = true
            val cx = floor((e - Network.EAST) / size).toInt()
            val cy = floor((Network.NORTH - n) / size).toInt()
            val k = (reach / size).toInt() + 1
            var left = uploads
            for (y in cy - k..cy + k) for (x in cx - k..cx + k) {
                val west = Network.EAST + x * size
                val north = Network.NORTH - y * size
                val away = away(west, north, e, n)
                if (away > reach) continue
                val t = tiles.getOrPut((x + 1000000L) shl 32 or (y + 1000000L)) { Tile(west, north) }
                t.used = frame
                if (!t.asked) {
                    t.asked = true
                    workers.add(away + 50) { t.data = pack(make(t, Random((x * 73856093L) xor (y * 19349663L)))) }
                }
                val data = t.data
                if (data != null && left > 0) {
                    left--
                    t.data = null
                    t.done = true
                    t.count = data.remaining() / BYTES
                    if (t.count > 0) {
                        t.array = Gl.array()
                        t.buffer = Gl.buffer(GL_ARRAY_BUFFER, data)
                        Gl.attribute(0, 4, GL_FLOAT, false, BYTES, 0, 1)
                        Gl.attribute(1, 2, GL_FLOAT, false, BYTES, 16, 1)
                        glBindVertexArray(0)
                    }
                }
                if (!t.done) complete = false
                if (t.array != 0) near.add(t)
            }
            if (frame % 20 == 0L) tiles.entries.removeAll { (_, t) ->
                (t.used < frame - 60 && (t.done || t.data != null)).also { if (it) Gl.delete(buffer = t.buffer, array = t.array) }
            }
            near.sortBy { away(it.west, it.north, e, n) }
            return near
        }

        private fun pack(all: ArrayList<FloatArray>): ByteBuffer {
            val out = Gl.bytes(all.size * BYTES)
            for (p in all) for (v in p) out.putFloat(v)
            out.rewind()
            return out
        }

        fun away(west: Double, north: Double, e: Double, n: Double) =
            hypot(max(0.0, max(west - e, e - west - size)), max(0.0, max(n - north, north - size - n)))

    }

    val trees = Layer(160.0, 1000.0) { t, random -> grow(t, random, 160.0, 5.0) { kind, h, e -> tree(random, kind, h, e) } }
    val bushes = Layer(80.0, 320.0) { t, random -> grow(t, random, 80.0, 2.6) { kind, _, _ -> if (kind == Ground.DWARF) floatArrayOf(6f + random.nextInt(2), 1.5f + random.nextFloat()) else null } }
    val grass = Layer(20.0, 55.0) { t, random ->
        grow(t, random, 20.0, 0.75) { kind, h, _ ->
            val much = when (kind) { Ground.GRASS, Ground.FIELD -> 1f; Ground.DWARF -> 0.8f; Ground.FOREST -> 0.35f; else -> 0.04f }
            if (random.nextFloat() > much) null else floatArrayOf(8f + random.nextInt(2), (0.32f + 0.3f * random.nextFloat()) * if (h > 1700) 0.7f else 1f)
        }
    }

    /** Returns the picture and the height in metres. */
    private fun tree(random: Random, kind: Int, h: Double, e: Double): FloatArray? {
        if (kind != Ground.FOREST) return if (kind == Ground.DWARF && random.nextFloat() < 0.012f) floatArrayOf(5f, 3f + 3 * random.nextFloat()) else null
        // Beeches and oaks in the Little Carpathians, spruces in the high mountains
        val leafy = if (e < LITTLE) 0.86 else ((1000 - h) / 500).coerceIn(0.03, 0.6)
        val dice = random.nextDouble()
        val cell = if (dice < leafy) 2 + random.nextInt(2) else if (dice > 0.965) 4 else listOf(0, 1, 5)[random.nextInt(3)]
        val tall = (1.0 - ((h - 1250) / 420).coerceIn(0.0, 0.72)) * if (cell in 2..3) 19 else 23
        return floatArrayOf(cell.toFloat(), (tall * (0.72 + 0.42 * random.nextDouble())).toFloat())
    }

    private fun grow(t: Tile, random: Random, size: Double, gap: Double, what: (kind: Int, h: Double, e: Double) -> FloatArray?): ArrayList<FloatArray> {
        // The same points as the finest squares of Ground have, so that the plants stand on the drawn land
        val step = if (fine.covers(t.west + size / 2, t.north - size / 2)) Ground.STEP else 2 * Ground.STEP
        val side = (size / step).toInt() + 1
        val w = maps.relief.window(t.west, t.north, step, side)
        val count = (size / gap).toInt()
        val out = ArrayList<FloatArray>(count * count)
        if (w.cover.all { it.toInt() == Relief.UNKNOWN }) return out
        val mpp = if (size < 50) 0.2 else 1.0
        val pixels = (size / mpp).toInt()
        val mask = Bitmap.createBitmap(pixels, pixels, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(mask)
        Carpet.ways(canvas, maps, t.west, t.north, mpp, pixels) { Carpet.clearing(it, if (size < 50) 0f else 1.8f, mpp) }
        for (p in huts) if (abs(p.e - t.west) < 300 && abs(p.n - t.north) < 300) canvas.drawCircle(((p.e - t.west) / mpp).toFloat(), ((t.north - p.n) / mpp).toFloat(), (13 / mpp).toFloat(), yard)
        val taken = IntArray(pixels * pixels).also { mask.getPixels(it, 0, pixels, 0, 0, pixels, pixels) }
        mask.recycle()
        for (r in 0 until count) for (c in 0 until count) {
            val x = (c + random.nextDouble()) * size / count
            val y = (r + random.nextDouble()) * size / count
            val u = x / step
            val v = y / step
            val i = u.toInt().coerceAtMost(side - 2)
            val j = v.toInt().coerceAtMost(side - 2)
            val at = j * side + i
            val fu = u - i
            val fv = v - j
            val a = w.heights
            val h = if (fu + fv <= 1) a[at] + (a[at + 1] - a[at]) * fu + (a[at + side] - a[at]) * fv
            else a[at + side + 1] + (a[at + side] - a[at + side + 1]) * (1 - fu) + (a[at + 1] - a[at + side + 1]) * (1 - fv)
            val steep = hypot((w.heights[at + 1] - w.heights[at]).toDouble(), (w.heights[at + side] - w.heights[at]).toDouble()) / step
            val near = (if (fv > 0.5) side else 0) + if (fu > 0.5) 1 else 0
            val plant = what(w.cover[at + near].toInt(), h, t.west + x) ?: continue
            if (h.isNaN() || steep > 1.3 || taken[(y / mpp).toInt().coerceAtMost(pixels - 1) * pixels + (x / mpp).toInt().coerceAtMost(pixels - 1)] != 0) continue
            out.add(floatArrayOf(x.toFloat(), (h - 0.04 * plant[1] * (1 + steep)).toFloat(), y.toFloat(), plant[1], plant[0], random.nextFloat()))
        }
        out.shuffle(random) // so that a part of them can be left out from afar
        return out
    }

    companion object {
        private const val BYTES = 24
        /** West of this there are the Little Carpathians. */
        const val LITTLE = 300000.0
    }
}
