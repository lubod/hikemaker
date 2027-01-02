package io.github.lubod.hikeahead

import android.opengl.GLES30.*
import java.nio.ByteBuffer
import java.util.concurrent.PriorityBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Work in the background, the nearest first. */
class Workers(threads: Int) {
    private class Job(val order: Double, val run: () -> Unit) : Runnable, Comparable<Job> {
        override fun run() = run.invoke()
        override fun compareTo(other: Job) = order.compareTo(other.order)
    }

    private val pool = ThreadPoolExecutor(threads, threads, 1, TimeUnit.SECONDS, PriorityBlockingQueue()) { r ->
        Thread({
            // After the drawing, but not "background": Android would leave only the slow cores to it
            runCatching { android.os.Process.setThreadPriority(5) }
            r.run()
        }, "walk")
    }

    fun add(order: Double, run: () -> Unit) {
        if (!pool.isShutdown) pool.execute(Job(order) { runCatching(run).onFailure { android.util.Log.w("HikeAhead", "A part of the 3D land cannot be made", it) } })
    }

    fun close() {
        pool.shutdownNow()
    }
}

/** The land as squares of SIDE x SIDE cells: small and detailed ones near the camera, large ones far from it. */
class Ground(private val relief: Relief, private val workers: Workers, private val finest: (e: Double, n: Double) -> Int) {
    class Square(val level: Int, val x: Int, val y: Int) {
        val step = STEP * (1 shl level)
        val size = step * SIDE
        val west = Network.EAST + x * size
        val north = Network.NORTH - y * size
        val heights = FloatArray((SIDE + 1) * (SIDE + 1))
        var low = 0f
        var high = 0f
        @Volatile var data: ByteBuffer? = null
        var array = 0
        var buffer = 0
        var used = 0L
        val ready get() = array != 0

        /** Height of the drawn land, the same triangles as on the screen. */
        fun height(e: Double, n: Double): Double {
            val u = ((e - west) / step).coerceIn(0.0, SIDE - 1e-6)
            val v = ((north - n) / step).coerceIn(0.0, SIDE - 1e-6)
            val c = u.toInt()
            val r = v.toInt()
            val fu = u - c
            val fv = v - r
            val at = r * (SIDE + 1) + c
            val a = heights[at]
            val b = heights[at + 1]
            val d = heights[at + SIDE + 1]
            val f = heights[at + SIDE + 2]
            return if (fu + fv <= 1) a + (b - a) * fu + (d - a) * fv else f + (d - f) * (1 - fu) + (b - f) * (1 - fv)
        }
    }

    private val squares = HashMap<Long, Square>()
    private val drawn = ArrayList<Square>()
    private var indices = 0
    private var frame = 0L
    /** Whether everything is drawn in full detail. */
    var complete = false
        private set

    private fun key(level: Int, x: Int, y: Int) = (level.toLong() shl 50) or ((x + 100000).toLong() shl 25) or (y + 100000).toLong()

    /** Starts anew after the graphics card has forgotten everything. */
    fun start() {
        squares.clear()
        val wide = SIDE + 3
        val order = Gl.bytes((wide - 1) * (wide - 1) * 12)
        for (r in 0 until wide - 1) for (c in 0 until wide - 1) {
            val a = r * wide + c
            for (i in intArrayOf(a, a + wide, a + 1, a + 1, a + wide, a + wide + 1)) order.putShort(i.toShort())
        }
        order.rewind()
        glBindVertexArray(0)
        indices = Gl.buffer(GL_ELEMENT_ARRAY_BUFFER, order)
    }

    private fun square(level: Int, x: Int, y: Int, away: Double): Square {
        val s = squares.getOrPut(key(level, x, y)) {
            Square(level, x, y).also { new -> workers.add(away - level * 1e6) { new.data = make(new) } } // large squares first, they stand in for the others
        }
        s.used = frame
        val data = s.data
        if (!s.ready && data != null && uploads > 0) {
            uploads--
            s.array = Gl.array()
            s.buffer = Gl.buffer(GL_ARRAY_BUFFER, data)
            Gl.attribute(0, 1, GL_FLOAT, false, BYTES, 0)
            Gl.attribute(1, 4, GL_BYTE, true, BYTES, 4)
            Gl.attribute(2, 4, GL_UNSIGNED_BYTE, true, BYTES, 8)
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, indices)
            glBindVertexArray(0)
            s.data = null
        }
        return s
    }

    private var uploads = 0

    private fun make(s: Square): ByteBuffer {
        val wide = SIDE + 3
        val w = relief.window(s.west - s.step, s.north + s.step, s.step, wide)
        val h = w.heights
        for (i in h.indices) if (h[i].isNaN()) h[i] = 0f
        for (r in 0..SIDE) h.copyInto(s.heights, r * (SIDE + 1), (r + 1) * wide + 1, (r + 1) * wide + SIDE + 2)
        s.low = s.heights.min()
        s.high = s.heights.max()
        val out = Gl.bytes(wide * wide * BYTES)
        val near = if (s.step < 8) 1 else 0
        val sums = IntArray(8)
        for (r in 0 until wide) for (c in 0 until wide) {
            val y = r.coerceIn(1, SIDE + 1)
            val x = c.coerceIn(1, SIDE + 1)
            val at = y * wide + x
            val dx = (h[at + 1] - h[at - 1]) / (2 * s.step)
            val dy = (h[at + wide] - h[at - wide]) / (2 * s.step) // to the south
            val l = 127 / sqrt(1 + dx * dx + dy * dy)
            // The edge hangs down, so that there are no gaps between squares of different detail
            out.putFloat(if (x == c && y == r) h[at] else h[at] - s.step.toFloat() * 2.5f)
            sums.fill(0)
            for (i in y - near..y + near) for (j in x - near..x + near) sums[cover(w.cover[i * wide + j].toInt(), h[at], dx, dy)]++
            val all = (2 * near + 1) * (2 * near + 1)
            out.put((-dx * l).toInt().toByte()).put((-dy * l).toInt().toByte()).put((127 * sums[DWARF] / all).toByte()).put((127 * sums[TOWN] / all).toByte())
            for (k in intArrayOf(FOREST, SCREE, ROCK, FIELD)) out.put((255 * sums[k] / all).toByte())
        }
        out.rewind()
        return out
    }

    /** Beyond the maps the cover is guessed from the height and the slope. */
    private fun cover(known: Int, h: Float, dx: Double, dy: Double): Int = if (known != Relief.UNKNOWN) known else {
        val slope = hypot(dx, dy)
        if (h > 1950) ROCK else if (h > 1750) SCREE else if (h > 1550) GRASS else if (slope > 0.16 || h > 1000) FOREST else FIELD
    }

    /** Chooses the squares for this frame. Positions in `eye` are metres of the maps and the height. */
    fun choose(eye: DoubleArray, sees: (e0: Double, n0: Double, e1: Double, n1: Double, low: Double, high: Double) -> Boolean, maxUploads: Int = 6): List<Square> {
        frame++
        uploads = maxUploads
        drawn.clear()
        complete = true
        val size = STEP * (1 shl TOP) * SIDE
        val cx = floor((eye[0] - Network.EAST) / size).toInt()
        val cy = floor((Network.NORTH - eye[1]) / size).toInt()
        for (y in cy - ROOTS..cy + ROOTS) for (x in cx - ROOTS..cx + ROOTS) visit(TOP, x, y, eye, sees)
        if (frame % 30 == 0L && squares.size > KEPT) {
            val old = squares.entries.filter { it.value.used < frame - 1 && (it.value.ready || it.value.data != null) }.sortedBy { it.value.used }.take(squares.size - KEPT)
            for ((k, s) in old) {
                Gl.delete(buffer = s.buffer, array = s.array)
                squares.remove(k)
            }
        }
        drawn.sortBy { away(it, eye) }
        return drawn
    }

    private fun away(s: Square, eye: DoubleArray): Double {
        val de = max(0.0, max(s.west - eye[0], eye[0] - s.west - s.size))
        val dn = max(0.0, max(eye[1] - s.north, s.north - s.size - eye[1]))
        val dh = if (s.ready) max(0.0, eye[2] - s.high) else 0.0
        return sqrt(de * de + dn * dn + dh * dh)
    }

    private fun visit(level: Int, x: Int, y: Int, eye: DoubleArray, sees: (Double, Double, Double, Double, Double, Double) -> Boolean) {
        val size = STEP * (1 shl level) * SIDE
        val west = Network.EAST + x * size
        val north = Network.NORTH - y * size
        val rough = hypot(max(0.0, max(west - eye[0], eye[0] - west - size)), max(0.0, max(eye[1] - north, north - size - eye[1])))
        val s = square(level, x, y, rough)
        if (!s.ready) {
            complete = false
            return
        }
        if (!sees(s.west, s.north - s.size, s.west + s.size, s.north, s.low - s.step * 2.5, s.high.toDouble())) return
        if (level > 0 && away(s, eye) < DETAIL * size && level > finest(west + size / 2, north - size / 2)) {
            var all = true
            for (i in 0..3) if (!square(level - 1, x * 2 + (i and 1), y * 2 + (i shr 1), rough).ready) all = false
            if (all) {
                for (i in 0..3) visit(level - 1, x * 2 + (i and 1), y * 2 + (i shr 1), eye, sees)
                return
            }
            complete = false
        }
        drawn.add(s)
    }

    /** Height of the land as detailed as it is known now, NaN when nothing is known yet. */
    fun height(e: Double, n: Double): Double {
        for (level in 0..TOP) {
            val size = STEP * (1 shl level) * SIDE
            val s = squares[key(level, floor((e - Network.EAST) / size).toInt(), floor((Network.NORTH - n) / size).toInt())]
            if (s != null && s.ready) return s.height(e, n)
        }
        return Double.NaN
    }

    fun draw(s: Square) {
        glBindVertexArray(s.array)
        glDrawElements(GL_TRIANGLES, (SIDE + 2) * (SIDE + 2) * 6, GL_UNSIGNED_SHORT, 0)
    }

    companion object {
        const val SIDE = 64
        const val STEP = 2.5 // metres between points of the smallest squares
        private const val TOP = 7
        private const val ROOTS = 3
        private const val DETAIL = 2.4 // a square is divided when it is nearer than this many of its sizes
        private const val KEPT = 420
        private const val BYTES = 12
        // Kinds of cover as in hikeahead-godot/tools/range_cover.py
        const val FOREST = 1
        const val DWARF = 2
        const val GRASS = 3
        const val SCREE = 4
        const val ROCK = 5
        const val FIELD = 6
        const val TOWN = 7
    }
}
