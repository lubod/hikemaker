package io.github.lubod.ahoypeaks

import android.content.Context
import android.util.LruCache
import java.io.File
import java.nio.ByteBuffer
import java.util.zip.Inflater
import kotlin.math.hypot

/** Everything the app knows about the land. It is read once for the camera, the map and the recording together. */
class Maps(files: Files, tiles: Tiles) {
    val land = Land(files, tiles)
    val places: List<Place> = Place.read(files.read("places.tsv").toString(Charsets.UTF_8)) + Place.read(files.read("sights.tsv").toString(Charsets.UTF_8))
    val facts by lazy { Facts { files.read(it).toString(Charsets.UTF_8) } }
    val network = Network(files.read("map/network.dat"))
    val relief = Relief(land, files)
    val lines by lazy { MapLines(files.read("map/lines.dat")) }
    val ski by lazy { Ski(files.read("map/ski.dat")) }
    val bike by lazy { Bike(files.read("map/bike.dat")) }
    /** Ways from files that were opened in this phone. */
    @Volatile var tracks: Tracks? = null
    /** Guideposts as places. */
    val posts: List<Place> = network.posts.map { Place(Kind.START, it.name, it.e, it.n, network.nearest(it.e, it.n, 60.0)?.h ?: 0.0, null, 0.0, POST) }

    /** Name of the place a person stands at or near, with the distance. */
    fun near(e: Double, n: Double, limit: Double): Pair<Place, Double>? =
        places.filter { it.kind != Kind.PEAK || it.alone > 150 }.minByOrNull { hypot(it.e - e, it.n - n) }?.let { it to hypot(it.e - e, it.n - n) }?.takeIf { it.second < limit }

    /** The detailed heights of a range were downloaded or deleted. */
    fun changed(range: Range) {
        for (a in range.of(land)) a.forget()
        relief.forget(range.areas.toList())
    }

    companion object {
        /** Note of a guidepost. */
        const val POST = "Rázcestník"

        @Volatile internal var shared: Maps? = null

        /** Takes about a second for the first time, so not on the main thread. */
        fun of(context: Context): Maps = (shared ?: synchronized(this) {
            val assets = context.applicationContext.assets
            shared ?: Maps({ assets.open(it).use { f -> f.readBytes() } }, Packs.of(context)::read).also { shared = it }
        }).also { it.tracks = Tracks(File(context.filesDir, "tracks")) }
    }
}

/** Heights and land cover for the map. It has its own tiles, so that it never waits for a panorama. */
class Relief(private val land: Land, private val files: Files) {
    private class Overview(val cover: ByteArray, val cols: Int, val rows: Int, val data: ByteArray, val blocks: Int, val blocksAcross: Int, val blocksAt: Int, val cells: Int, val cellRows: Int)

    private val tiles = object : LruCache<Int, ShortArray>(24) {} // 2 MB each, the 3D walk needs about 20
    private val unpacking = Array(16) { Any() }
    private val blocks = object : LruCache<Int, ByteArray>(260) {}
    private val overviews = arrayOfNulls<Overview>(land.areas.size)

    /** Several threads may want the same tile at once, only one of them unpacks it. */
    private fun tile(area: Int, i: Int): ShortArray? {
        val key = area * 1000 + i
        return tiles[key] ?: synchronized(unpacking[key % unpacking.size]) { tiles[key] ?: land.areas[area].tile(i)?.also { tiles.put(key, it) } }
    }

    fun forget(areas: List<String>) {
        for ((k, a) in land.areas.withIndex()) if (a.name in areas) for (i in 0 until a.tilesX * a.tilesZ) tiles.remove(k * 1000 + i)
    }

    private fun overview(area: Int): Overview = synchronized(overviews) {
        overviews[area] ?: run {
            val a = land.areas[area]
            val data = files.read("map/${a.name}.dat")
            val b = ByteBuffer.wrap(data)
            val w = b.int
            val h = b.int
            val heights = b.int // they belong to Area.rough
            val cover = ByteArray(b.int)
            b.position(b.position() + heights)
            b.get(cover)
            val cells = b.int
            val rows = b.int
            val count = b.int
            Overview(inflate(cover, 0, cover.size, w * h), w, h, data, b.position() + 4 * count, (cells + BLOCK - 1) / BLOCK, b.position(), cells, rows).also { overviews[area] = it }
        }
    }

    private fun block(area: Int, o: Overview, i: Int): ByteArray = synchronized(blocks) { blocks[area * 10000 + i] } ?: run {
        val ends = ByteBuffer.wrap(o.data, o.blocksAt, o.blocks - o.blocksAt).slice()
        val from = if (i == 0) 0 else ends.getInt(4 * (i - 1))
        inflate(o.data, o.blocks + from, ends.getInt(4 * i) - from, BLOCK * BLOCK).also { synchronized(blocks) { blocks.put(area * 10000 + i, it) } }
    }

    /** Height of one place, NaN beyond the data. */
    fun height(e: Double, n: Double): Double = window(e - 1, n + 1, 2.0, 2, false).heights.let { h -> (h[0] + h[1] + h[2] + h[3]) / 4.0 }

    /** Heights and covers of points `step` metres apart from the north-west corner; `side` of them in a row. */
    class Window(val heights: FloatArray, val cover: ByteArray)

    fun window(west: Double, north: Double, step: Double, side: Int, withCover: Boolean = true): Window {
        val east = west + step * (side - 1)
        val south = north - step * (side - 1)
        val rough = step >= 24
        val heights = FloatArray(side * side) { Float.NaN }
        val cover = ByteArray(if (withCover) side * side else 0)
        for ((k, a) in land.areas.withIndex()) {
            val reachE = a.west + a.tilesX * a.tileSize
            val reachN = a.north - a.tilesZ * a.tileSize
            if (west > reachE || east < a.west || south > a.north || north < reachN) continue
            val grid = if (rough) a.rough else a.grid().also { g ->
                val x0 = ((west - a.west) / a.tileSize).toInt().coerceIn(0, a.tilesX - 1)
                val x1 = ((east - a.west + 10) / a.tileSize).toInt().coerceIn(0, a.tilesX - 1)
                val z0 = ((a.north - north) / a.tileSize).toInt().coerceIn(0, a.tilesZ - 1)
                val z1 = ((a.north - south + 10) / a.tileSize).toInt().coerceIn(0, a.tilesZ - 1)
                for (z in z0..z1) for (x in x0..x1) g.tiles[z * a.tilesX + x] = tile(k, z * a.tilesX + x)
            }
            val o = if (withCover) overview(k) else null
            for (r in 0 until side) for (c in 0 until side) {
                val at = r * side + c
                if (!heights[at].isNaN()) continue
                val e = west + c * step
                val n = north - r * step
                if (!grid.covers(e, n)) continue
                heights[at] = grid.height(e, n).let { if (it.isNaN()) a.rough.clamped(e, n) else it }.toFloat()
                if (o != null) cover[at] = if (rough) {
                    o.cover[((a.north - n) / ROUGH).toInt().coerceAtMost(o.rows - 1) * o.cols + ((e - a.west) / ROUGH).toInt().coerceAtMost(o.cols - 1)]
                } else {
                    val x = ((e - a.west) / CELL).toInt().coerceAtMost(o.cells - 1)
                    val z = ((a.north - n) / CELL).toInt().coerceAtMost(o.cellRows - 1)
                    block(k, o, z / BLOCK * o.blocksAcross + x / BLOCK)[z % BLOCK * BLOCK + x % BLOCK]
                }
            }
        }
        for (ring in 0..1) for (a in land.areas) {
            val g = a.rings[ring]
            if (heights.none { it.isNaN() }) break
            for (r in 0 until side) for (c in 0 until side) {
                val at = r * side + c
                if (!heights[at].isNaN()) continue
                val e = west + c * step
                val n = north - r * step
                if (!g.covers(e, n)) continue
                // Under the finer land of its own map a ring has no heights
                val h = g.height(e, n)
                if (h > 50) heights[at] = h.toFloat()
            }
        }
        return Window(heights, cover)
    }

    companion object {
        const val UNKNOWN = 0 // beyond the maps; the others are those of ahoypeaks-godot/tools/range_cover.py
        private const val ROUGH = Area.ROUGH
        private const val CELL = 10.0
        private const val BLOCK = 256

        private fun inflate(data: ByteArray, from: Int, size: Int, count: Int): ByteArray {
            val out = ByteArray(count)
            val inflater = Inflater()
            inflater.setInput(data, from, size)
            var got = 0
            while (got < count) {
                val n = inflater.inflate(out, got, count - got)
                check(n > 0) { "damaged map file" }
                got += n
            }
            inflater.end()
            return out
        }
    }
}

/** Roads, paths, streams and shores. Made by tools/build_map.py. */
class MapLines(data: ByteArray) {
    val kind: ByteArray
    val first: IntArray
    val e: FloatArray // from Network.EAST and NORTH
    val n: FloatArray
    private val cells = HashMap<Int, IntArray>()

    init {
        val b = ByteBuffer.wrap(data)
        val count = b.int
        val points = b.int
        kind = ByteArray(count)
        first = IntArray(count + 1)
        e = FloatArray(points)
        n = FloatArray(points)
        val found = HashMap<Int, ArrayList<Int>>()
        for (k in 0 until count) {
            kind[k] = b.get()
            val size = b.short.toInt() and 0xFFFF
            val at = first[k]
            first[k + 1] = at + size
            var x = b.int - Network.EAST.toInt()
            var y = b.int - Network.NORTH.toInt()
            var west = x
            var east = x
            var south = y
            var north = y
            for (i in at until at + size) {
                if (i > at) {
                    x += b.short
                    y += b.short
                }
                e[i] = x.toFloat()
                n[i] = y.toFloat()
                west = minOf(west, x)
                east = maxOf(east, x)
                south = minOf(south, y)
                north = maxOf(north, y)
            }
            for (cy in Math.floorDiv(south, CELL)..Math.floorDiv(north, CELL)) for (cx in Math.floorDiv(west, CELL)..Math.floorDiv(east, CELL)) {
                found.getOrPut(key(cx, cy)) { ArrayList() }.add(k)
            }
        }
        for ((key, list) in found) cells[key] = list.toIntArray()
    }

    /** Numbers of the lines that may touch a rectangle, sorted by kind. */
    fun inside(west: Double, south: Double, east: Double, north: Double): IntArray {
        val all = ArrayList<IntArray>()
        for (cy in Math.floorDiv((south - Network.NORTH).toInt(), CELL)..Math.floorDiv((north - Network.NORTH).toInt(), CELL)) {
            for (cx in Math.floorDiv((west - Network.EAST).toInt(), CELL)..Math.floorDiv((east - Network.EAST).toInt(), CELL)) cells[key(cx, cy)]?.let(all::add)
        }
        if (all.size == 1) return all[0]
        val out = IntArray(all.sumOf { it.size })
        var at = 0
        for (part in all) {
            part.copyInto(out, at)
            at += part.size
        }
        out.sort()
        var kept = 0
        for (i in out.indices) if (i == 0 || out[i] != out[i - 1]) out[kept++] = out[i]
        return out.copyOf(kept)
    }

    companion object {
        const val ROAD = 0
        const val MINOR = 1
        const val TRACK = 2
        const val PATH = 3
        const val RIVER = 4
        const val STREAM = 5
        const val RAIL = 6
        const val LIFT = 7
        const val SHORE = 8
        private const val CELL = 4096
        private fun key(x: Int, y: Int) = (x + 500) * 1000 + y + 500
    }
}
