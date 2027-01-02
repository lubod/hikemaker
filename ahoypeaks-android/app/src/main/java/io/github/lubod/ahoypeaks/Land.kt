package io.github.lubod.ahoypeaks

import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.stream.IntStream
import java.util.zip.Inflater
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Gives the content of a file of the app, for example "land/tatry/meta.json". */
fun interface Files {
    fun read(path: String): ByteArray
}

/** Gives a tile of detailed heights, for example "tatry" and "dem_0_0.bin"; null when it is not in the phone. */
fun interface Tiles {
    fun read(area: String, tile: String): ByteArray?
}

/** Heights in a regular grid, row by row from the north-west corner, kept in square tiles that need not be all loaded. */
class Grid(
    val west: Double, val north: Double, val step: Double,
    private val cols: Int, private val rows: Int, private val side: Int,
    private val base: Double, private val unit: Double,
) {
    val across = (cols + side - 1) / side
    val tiles = arrayOfNulls<ShortArray>(across * ((rows + side - 1) / side))

    fun covers(e: Double, n: Double): Boolean =
        e >= west && n <= north && e < west + (cols - 1) * step && n > north - (rows - 1) * step

    /** NaN where the tile is not loaded. The point has to be covered by the grid. */
    fun height(e: Double, n: Double): Double {
        val u = (e - west) / step
        val v = (north - n) / step
        val c = u.toInt()
        val r = v.toInt()
        val fu = u - c
        val fv = v - r
        val lc = c % side
        val lr = r % side
        val a: Double
        val b: Double
        if (lc < side - 1 && lr < side - 1) {
            val t = tiles[r / side * across + c / side] ?: return Double.NaN
            val at = lr * side + lc
            a = (t[at].toInt() and 0xFFFF) * (1 - fu) + (t[at + 1].toInt() and 0xFFFF) * fu
            b = (t[at + side].toInt() and 0xFFFF) * (1 - fu) + (t[at + side + 1].toInt() and 0xFFFF) * fu
        } else {
            a = raw(c, r) * (1 - fu) + raw(c + 1, r) * fu
            b = raw(c, r + 1) * (1 - fu) + raw(c + 1, r + 1) * fu
        }
        return base + unit * (a * (1 - fv) + b * fv)
    }

    /** The height of the nearest point that the grid covers. */
    fun clamped(e: Double, n: Double): Double = height(e.coerceIn(west, west + (cols - 1) * step - 0.01), n.coerceIn(north - (rows - 1) * step + 0.01, north))

    private fun raw(c: Int, r: Int): Double {
        val t = tiles[r / side * across + c / side] ?: return Double.NaN
        return (t[r % side * side + c % side].toInt() and 0xFFFF).toDouble()
    }
}

/**
 * One map of the game or of tools/build_land.py: its heights, coarser heights for distant looks, and two rings of coarse land around it.
 * The detailed heights are there only when somebody has downloaded them, without them the rough ones of the small map serve.
 */
class Area(val name: String, private val files: Files, private val tiles: Tiles) {
    private val meta = JSONObject(String(files.read("land/$name/meta.json"), Charsets.UTF_8))
    val e0 = meta.getDouble("e0")
    val n0 = meta.getDouble("n0")
    private val spacing = meta.getDouble("vertex_spacing")
    val tilesX = meta.getJSONArray("tiles").getInt(0)
    val tilesZ = meta.getJSONArray("tiles").getInt(1)
    val tileSize = TILE * spacing
    val west = e0 - tilesX * tileSize / 2
    val north = n0 + tilesZ * tileSize / 2
    val east = west + tilesX * tileSize
    val south = north - tilesZ * tileSize
    private val base = meta.getDouble("height_base") + meta.getDouble("elevation_offset_m")
    private val unit = meta.getDouble("height_step")
    private val thin = (COARSE / spacing).roundToInt()

    val fine = grid()

    /** The finest heights without any tile loaded. */
    fun grid() = Grid(west, north, spacing, tilesX * TILE, tilesZ * TILE, TILE, base, unit)

    fun tile(i: Int): ShortArray? = tiles.read(name, "dem_${i % tilesX}_${i / tilesX}.bin")?.let(::detailed)

    /** Heights every 40 m, always there. They are at the beginning of the file with the small map, see tools/build_map.py. */
    val rough: Grid by lazy {
        val b = ByteBuffer.wrap(files.read("map/$name.dat"))
        val w = b.int
        val h = b.int
        check(w >= h) { "an overview has to be at least as wide as high" }
        val packed = ByteArray(b.int)
        b.int
        b.get(packed)
        Grid(west, north, ROUGH, w, h, w, 0.0, 0.1).also { it.tiles[0] = unpack(packed, w, w * h) }
    }

    /** The detailed heights were downloaded or deleted. */
    fun forget() {
        fine.tiles.fill(null)
        coarse.tiles.fill(null)
    }

    // A coarse height is the highest of thin x thin heights and stands in the middle of them
    val coarse = Grid(
        west + (thin - 1) * spacing / 2, north - (thin - 1) * spacing / 2, spacing * thin,
        tilesX * TILE / thin, tilesZ * TILE / thin, TILE / thin, base, unit,
    )
    val rings: List<Grid> = meta.getJSONArray("horizon").let { all ->
        (0 until all.length()).map { i ->
            val ring = all.getJSONObject(i)
            val step = ring.getDouble("step")
            val w = ring.getJSONArray("cells").getInt(0)
            val h = ring.getJSONArray("cells").getInt(1)
            Grid(e0 - w * step / 2, n0 + h * step / 2, step, w + 1, h + 1, w + 1, 0.0, 0.1).also {
                it.tiles[0] = unpack(files.read("land/$name/${ring.getString("file")}"), w + 1, (w + 1) * (h + 1))
            }
        }
    }

    /** Metres from a point to this map, 0 on it. */
    fun away(e: Double, n: Double): Double = hypot(max(0.0, max(west - e, e - east)), max(0.0, max(n - north, south - n)))

    /** Jobs that load the tiles needed around a point; tiles that are no longer needed are let go at once. */
    fun jobs(e: Double, n: Double): List<Runnable> = (0 until tilesX * tilesZ).mapNotNull { i ->
        val x = i % tilesX
        val z = i / tilesX
        val de = max(0.0, abs(e - (west + (x + 0.5) * tileSize)) - tileSize / 2)
        val dn = max(0.0, abs(n - (north - (z + 0.5) * tileSize)) - tileSize / 2)
        val far = hypot(de, dn)
        if (far > Land.FINE + 500) fine.tiles[i] = null
        val needFine = far < Land.FINE + 100 && fine.tiles[i] == null
        val needCoarse = far < Land.REACH && coarse.tiles[i] == null
        if (!needFine && !needCoarse) null else Runnable {
            val heights = tile(i) ?: return@Runnable
            if (needCoarse) coarse.tiles[i] = if (thin == 1) heights else highest(heights, thin) // the same array serves both
            if (needFine) fine.tiles[i] = heights
        }
    }

    companion object {
        const val TILE = 1024
        private const val COARSE = 10.0
        const val ROUGH = 40.0

        /** Inverse of pack() in buildSrc/PackLand.java. */
        fun detailed(packed: ByteArray): ShortArray {
            val count = TILE * TILE
            val raw = inflate(packed, count * 2)
            val out = ShortArray(count)
            var i = 0
            for (r in 0 until TILE) {
                var west = 0
                var corner = 0
                for (c in 0 until TILE) {
                    val north = if (r == 0) west else out[i - TILE].toInt() and 0xFFFF
                    val guess = if (r == 0) west else if (c == 0) north else if (corner >= max(west, north)) min(west, north) else if (corner <= min(west, north)) max(west, north) else west + north - corner
                    val z = (raw[i].toInt() and 0xFF) or ((raw[count + i].toInt() and 0xFF) shl 8)
                    west = guess + ((z ushr 1) xor -(z and 1))
                    out[i++] = west.toShort()
                    corner = north
                }
            }
            return out
        }

        private fun inflate(packed: ByteArray, size: Int): ByteArray {
            val raw = ByteArray(size)
            val inflater = Inflater()
            inflater.setInput(packed)
            var got = 0
            while (got < size) {
                val n = inflater.inflate(raw, got, size - got)
                check(n > 0) { "damaged height file" }
                got += n
            }
            inflater.end()
            return raw
        }

        /** Inverse of pack_u16 in ahoypeaks-godot/tools/range_dem.py. */
        fun unpack(packed: ByteArray, width: Int, count: Int): ShortArray {
            val raw = inflate(packed, count * 2)
            val out = ShortArray(count)
            var first = 0
            for (row in 0 until count step width) {
                first += (raw[row].toInt() and 0xFF) + (raw[count + row].toInt() and 0xFF) * 256
                out[row] = first.toShort()
                var v = first
                for (i in row + 1 until row + width) {
                    v += (raw[i].toInt() and 0xFF) + (raw[count + i].toInt() and 0xFF) * 256
                    out[i] = v.toShort()
                }
            }
            return out
        }

        fun highest(heights: ShortArray, thin: Int): ShortArray {
            val n = TILE / thin
            val out = ShortArray(n * n)
            for (r in 0 until n) for (c in 0 until n) {
                var top = 0
                for (j in r * thin until r * thin + thin) for (i in c * thin until c * thin + thin) {
                    top = max(top, heights[j * TILE + i].toInt() and 0xFFFF)
                }
                out[r * n + c] = top.toShort()
            }
            return out
        }
    }
}

/** The land of all maps together. */
class Land(files: Files, tiles: Tiles, names: List<String> = MAPS) {
    val areas = names.map { Area(it, files, tiles) }.toTypedArray() // an array, height() is called millions of times

    /** Loads what a look from this point needs. Call it before height(), never at the same time. */
    fun prepare(e: Double, n: Double) {
        val jobs = areas.flatMap { it.jobs(e, n) }
        IntStream.range(0, jobs.size).parallel().forEach { jobs[it].run() }
    }

    /** Height above sea level, NaN outside of the data. `far` takes the coarser heights. */
    fun height(e: Double, n: Double, far: Boolean = false): Double {
        for (a in areas) {
            val g = if (far) a.coarse else a.fine
            if (g.covers(e, n)) {
                val h = g.height(e, n)
                return if (h.isNaN()) a.rough.clamped(e, n) else h
            }
        }
        for (ring in 0..1) for (a in areas) {
            if (a.rings[ring].covers(e, n)) {
                // Under the finer land of its own map a ring has no heights
                val h = a.rings[ring].height(e, n)
                if (h > 50) return h
            }
        }
        return Double.NaN
    }

    fun covers(e: Double, n: Double): Boolean = areas.any { a -> a.rings[1].covers(e, n) }

    /** Whether the point lies on one of the maps with trails. */
    fun mapped(e: Double, n: Double): Boolean = areas.any { it.fine.covers(e, n) }

    companion object {
        val MAPS = listOf("slovensky_raj", "tatry", "nizke_tatry", "male_karpaty", "male_karpaty_sever") // the finest one first
        const val FINE = 6000.0 // metres with the full detail
        const val REACH = 80000.0
    }
}
