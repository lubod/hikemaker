package io.github.lubod.ahoypeaks

import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Reads files of other programs. They are not to be trusted: whatever is in them, it ends with ways or with an error. */
object Gpx {
    /** A track or a planned route as it stands in the file, in degrees. Heights may be missing (NaN). */
    class Way(val name: String, val sport: Sport?, val latitude: DoubleArray, val longitude: DoubleArray, val height: FloatArray) {
        /** About how long it is, for the choice among more ways. */
        val metres: Double get() = (1 until latitude.size).sumOf { i -> 111_200 * hypot(latitude[i] - latitude[i - 1], (longitude[i] - longitude[i - 1]) * cos(Math.toRadians(latitude[i]))) }
    }
    /** A named point. */
    class Mark(val name: String, val latitude: Double, val longitude: Double)
    class Content(val ways: List<Way>, val marks: List<Mark>)

    private class Points {
        private var all = DoubleArray(3000)
        var size = 0
            private set

        fun add(latitude: Double, longitude: Double, height: Double) {
            check(size < MOST) { "too many points" }
            if (size * 3 == all.size) all = all.copyOf(all.size * 2)
            all[size * 3] = latitude
            all[size * 3 + 1] = longitude
            all[size * 3 + 2] = height
            size++
        }

        fun way(name: String, sport: Sport?) = Way(name, sport, DoubleArray(size) { all[it * 3] }, DoubleArray(size) { all[it * 3 + 1] }, FloatArray(size) { all[it * 3 + 2].toFloat() })
    }

    /** Recorded tracks, or planned routes when there are none. A way without a name has that of the file. */
    fun read(input: InputStream, file: String = ""): Content {
        val p = Xml.newPullParser()
        p.setInput(input, null)
        val tracks = ArrayList<Way>()
        val routes = ArrayList<Way>()
        val marks = ArrayList<Mark>()
        val above = ArrayList<String>()
        var points = Points()
        var whole = "" // the name of the file inside of it
        var name = ""
        var type = ""
        var latitude = Double.NaN
        var longitude = Double.NaN
        var height = Double.NaN
        var mark = ""
        var first = true
        while (p.next() != XmlPullParser.END_DOCUMENT) when (p.eventType) {
            XmlPullParser.START_TAG -> {
                val tag = p.name.substringAfter(':')
                require(!first || tag == "gpx") { "it is not a GPX file" }
                first = false
                above.add(tag)
                check(above.size < 50) { "too deep" }
                when (tag) {
                    "trk", "rte" -> {
                        points = Points()
                        name = ""
                        type = ""
                    }
                    "trkpt", "rtept", "wpt" -> {
                        latitude = p.getAttributeValue(null, "lat")?.trim()?.toDoubleOrNull() ?: Double.NaN
                        longitude = p.getAttributeValue(null, "lon")?.trim()?.toDoubleOrNull() ?: Double.NaN
                        height = Double.NaN
                        mark = ""
                    }
                }
            }
            XmlPullParser.TEXT -> if (above.size > 1) {
                val text = p.text.trim().take(200)
                if (text.isNotEmpty()) when (above.last()) {
                    "ele" -> height = text.toDoubleOrNull()?.takeIf { it in -500.0..9000.0 } ?: Double.NaN
                    "type" -> if (above[above.size - 2] in WAYS) type += text
                    "name" -> when (above[above.size - 2]) {
                        "trk", "rte" -> name += text
                        "metadata", "gpx" -> whole += text
                        "wpt", "rtept" -> mark += text
                    }
                }
            }
            XmlPullParser.END_TAG -> {
                val tag = above.removeLastOrNull() ?: ""
                when (tag) {
                    "trkpt", "rtept", "wpt" -> if (latitude in -85.0..85.0 && longitude in -180.0..180.0) {
                        if (tag != "wpt") points.add(latitude, longitude, height)
                        if (tag != "trkpt" && mark.isNotEmpty() && marks.size < 1000) marks.add(Mark(clean(mark), latitude, longitude))
                    }
                    "trk", "rte" -> if (points.size > 1) (if (tag == "trk") tracks else routes).add(points.way(name, sport(type)))
                }
            }
        }
        require(!first) { "it is not a GPX file" }
        check(above.isEmpty()) { "the end is missing" }
        val named = (tracks.ifEmpty { routes }).map { w -> Way(clean(w.name).ifEmpty { clean(whole) }.ifEmpty { clean(file) }, w.sport, w.latitude, w.longitude, w.height) }
        return Content(named, marks)
    }

    private fun clean(name: String) = name.replace(Regex("\\s+"), " ").trim().take(80)

    /** What the program that made the file calls it: "cycling", "Mountain Bike", "hiking"… */
    private fun sport(type: String): Sport? = type.lowercase(Locale.ROOT).let { t ->
        if (listOf("cycl", "bik", "mtb").any { it in t }) Sport.BIKE else if (listOf("hik", "walk", "run", "trek", "foot").any { it in t }) Sport.FOOT else null
    }

    private val WAYS = setOf("trk", "rte")
    private const val MOST = 1_000_000
}

/** A way from a file, in the grid of the maps and without the wandering of a rest. Heights may be missing (NaN). */
class Track(val id: String, val name: String, val sport: Sport?, val e: DoubleArray, val n: DoubleArray, val h: FloatArray, /** Named points from the file. */ val marks: List<Place>, /** A part of it was too far away from the maps. */ val cut: Boolean = false) {
    val at = DoubleArray(e.size).also { for (i in 1 until it.size) it[i] = it[i - 1] + hypot(e[i] - e[i - 1], n[i] - n[i - 1]) }
    val length get() = at.last()
    /** Metres where the file has no points and the way is only a straight line. */
    val straight: Double get() = (1 until e.size).sumOf { i -> (at[i] - at[i - 1]).let { if (it > GAP) it else 0.0 } }
    /** It ends where it began. */
    val round get() = length > 500 && hypot(e[0] - e.last(), n[0] - n.last()) < 100

    companion object {
        private const val GAP = 300.0
        private const val STEP = 6.0 // metres between points
        private const val REST = 220.0 // metres that somebody walks around one place
        private const val BACK = 12.0
        private const val AROUND = 35.0
        private const val SHAKE = 4.0

        /** Null when the way is too short or nowhere near the maps. */
        fun of(land: Land, way: Gpx.Way, marks: List<Gpx.Mark>): Track? {
            val near = way.latitude.indices.filter { way.latitude[it] in 45.0..52.0 && way.longitude[it] in 12.0..26.0 }
            val points = ArrayList<Utm.Point>()
            var cut = false
            val heights = ArrayList<Float>()
            for (i in near) {
                val p = Utm.fromDegrees(way.latitude[i], way.longitude[i])
                val covered = land.covers(p.e, p.n)
                if (!covered) cut = true
                if (!covered || points.isNotEmpty() && i != near.last() && hypot(p.e - points.last().e, p.n - points.last().n) < STEP) continue
                points.add(p)
                heights.add(way.height[i])
            }
            if (points.size < 2) return null
            val rested = tidy(points)
            val kept = simple(rested.map { points[it] }).map { rested[it] }
            val e = DoubleArray(kept.size) { points[kept[it]].e }
            val n = DoubleArray(kept.size) { points[kept[it]].n }
            val h = FloatArray(kept.size) { heights[kept[it]] }
            val named = marks.filter { it.latitude in 45.0..52.0 && it.longitude in 12.0..26.0 }.map { m -> Utm.fromDegrees(m.latitude, m.longitude).let { Place(Kind.START, m.name, it.e, it.n, 0.0, null, 0.0, "") } }
            return Track("", way.name, way.sport, e, n, h, named, cut || near.size < way.latitude.size).takeIf { it.length > 50 }
        }

        /** Without the points that only make a straight way shake, which would make it longer than it is. */
        private fun simple(p: List<Utm.Point>): List<Int> {
            val keep = BooleanArray(p.size)
            keep[0] = true
            keep[p.size - 1] = true
            val parts = ArrayDeque<IntArray>()
            parts.add(intArrayOf(0, p.size - 1))
            while (parts.isNotEmpty()) {
                val (a, b) = parts.removeLast()
                var far = SHAKE
                var at = -1
                for (i in a + 1 until b) {
                    val t = Geo.along(p[i].e, p[i].n, p[a].e, p[a].n, p[b].e, p[b].n)
                    val d = hypot(p[i].e - p[a].e - t * (p[b].e - p[a].e), p[i].n - p[a].n - t * (p[b].n - p[a].n))
                    if (d > far) {
                        far = d
                        at = i
                    }
                }
                if (at < 0) continue
                keep[at] = true
                parts.add(intArrayOf(a, at))
                parts.add(intArrayOf(at, b))
            }
            return p.indices.filter { keep[it] }
        }

        /** Around a rest the satellites draw a tangle; what comes back to the same spot after a few steps is left out. */
        private fun tidy(p: List<Utm.Point>): List<Int> {
            val kept = ArrayList<Int>()
            var i = 0
            while (i < p.size) {
                kept.add(i)
                var far = 0.0
                var walked = 0.0
                var next = i + 1
                var j = i + 1
                while (j < p.size) {
                    walked += hypot(p[j].e - p[j - 1].e, p[j].n - p[j - 1].n)
                    val d = hypot(p[j].e - p[i].e, p[j].n - p[i].n)
                    far = max(far, d)
                    if (walked > REST || far > AROUND) break
                    if (d < BACK && walked > 3 * BACK) next = j
                    j++
                }
                i = next
            }
            return kept
        }
    }
}

/** The ways from files that were opened, each in a file of the app: a line about it, then a point on each line. */
class Tracks(private val folder: File) {
    class Head(val id: String, val name: String, val sport: Sport?, val metres: Double, /** When it was opened the last time. */ val time: Long)

    private var last: Track? = null

    private fun file(id: String) = File(folder, "$id.tsv")

    /** Keeps a way; the same one again is only the newest again. */
    @Synchronized
    fun add(t: Track): Track {
        val body = buildString {
            for (i in t.e.indices) append(String.format(Locale.ROOT, "%.1f\t%.1f\t%.1f\n", t.e[i], t.n[i], t.h[i]))
            for (m in t.marks) append(String.format(Locale.ROOT, "*\t%.1f\t%.1f\t%s\n", m.e, m.n, m.name.replace('\t', ' ')))
        }
        val id = MessageDigest.getInstance("SHA-256").digest((t.name + body).toByteArray()).joinToString("") { "%02x".format(it) }.take(12)
        folder.mkdirs()
        val whole = File(folder, "new.tmp")
        whole.writeText(String.format(Locale.ROOT, "#\t%s\t%s\t%.0f\n", t.name.replace('\t', ' '), t.sport?.name?.lowercase() ?: "", t.length) + body)
        check(whole.renameTo(file(id))) { "the way cannot be saved" }
        return get(id)!!
    }

    @Synchronized
    fun get(id: String): Track? {
        last?.let { if (it.id == id) return it }
        val lines = runCatching { file(id).readLines() }.getOrNull() ?: return null
        val head = head(id, lines.firstOrNull() ?: return null) ?: return null
        val points = ArrayList<DoubleArray>()
        val marks = ArrayList<Place>()
        for (line in lines.drop(1)) {
            val f = line.split('\t')
            if (f[0] == "*" && f.size > 3) marks.add(Place(Kind.START, f[3], f[1].toDouble(), f[2].toDouble(), 0.0, null, 0.0, ""))
            else if (f.size == 3) points.add(DoubleArray(3) { f[it].toDoubleOrNull() ?: Double.NaN })
        }
        if (points.size < 2) return null
        return Track(id, head.name, head.sport, DoubleArray(points.size) { points[it][0] }, DoubleArray(points.size) { points[it][1] }, FloatArray(points.size) { points[it][2].toFloat() }, marks).also { last = it }
    }

    private fun head(id: String, line: String): Head? {
        val f = line.split('\t')
        if (f.size < 4 || f[0] != "#") return null
        return Head(id, f[1], Sport.entries.firstOrNull { it.name.lowercase() == f[2] }, f[3].toDoubleOrNull() ?: return null, file(id).lastModified())
    }

    /** The one that was opened last goes first. */
    fun all(): List<Head> = (folder.listFiles { f -> f.extension == "tsv" } ?: emptyArray()).mapNotNull { f -> f.bufferedReader().use { it.readLine() }?.let { head(f.nameWithoutExtension, it) } }.sortedByDescending { it.time }

    @Synchronized
    fun delete(id: String) {
        file(id).delete()
        last = null
    }
}

/**
 * Compares a way from a file with the map: where it leads on marked trails or cycle routes, on what else, and where
 * somebody could leave it. The file itself knows nothing but points.
 */
class Trace(private val maps: Maps, private val net: Network) {
    private val lines = maps.lines

    /** A route over the points of a track from one distance to another, against its direction with `back`. */
    fun route(t: Track, from: Double, back: Boolean, before: Double): Route {
        val order = if (back) t.e.indices.reversed() else t.e.indices
        val e = ArrayList<Double>()
        val n = ArrayList<Double>()
        val own = ArrayList<Float>()
        var s = 0.0
        var last = -1
        for (i in order) {
            if (last >= 0) {
                val d = abs(t.at[i] - t.at[last])
                val parts = max(1, ceil(d / STEP).toInt())
                for (k in 1..parts) {
                    val at = s + d * k / parts
                    if (at < from - 0.01 && !(i == order.last && k == parts)) continue
                    // It begins exactly where it should
                    if (e.isEmpty()) {
                        val f = if (d > 0) ((from - s) / d).coerceIn(0.0, 1.0) else 0.0
                        e.add(t.e[last] + (t.e[i] - t.e[last]) * f)
                        n.add(t.n[last] + (t.n[i] - t.n[last]) * f)
                        own.add(t.h[last])
                        if (at - from < 0.5 && !(i == order.last && k == parts)) continue
                    }
                    val f = k / parts.toDouble()
                    e.add(t.e[last] + (t.e[i] - t.e[last]) * f)
                    n.add(t.n[last] + (t.n[i] - t.n[last]) * f)
                    own.add(t.h[last] + (t.h[i] - t.h[last]) * f.toFloat())
                }
                s += d
            }
            last = i
        }
        return route(e.toDoubleArray(), n.toDoubleArray(), own.toFloatArray(), before)
    }

    private fun route(e: DoubleArray, n: DoubleArray, own: FloatArray, before: Double): Route {
        val size = e.size
        val spots = arrayOfNulls<Network.Spot>(size) // under the middle of the piece that leads to a point
        val kinds = IntArray(size) { Bike.NONE }
        val near = Near(e, n)
        val found = near.ways()
        for (chunk in 1 until size step CHUNK) {
            val end = min(size - 1, chunk + CHUNK - 1)
            val range = chunk - 1..end
            val west = range.minOf { e[it] } - OFF
            val east = range.maxOf { e[it] } + OFF
            val south = range.minOf { n[it] } - OFF
            val north = range.maxOf { n[it] } + OFF
            val edges = (0 until net.edges).filter { net.touches(it, west, south, east, north) }
            for (i in chunk..end) {
                val x = (e[i] + e[i - 1]) / 2
                val y = (n[i] + n[i - 1]) / 2
                val to = atan2(e[i] - e[i - 1], n[i] - n[i - 1])
                val before = spots[i - 1]?.edge
                spots[i] = edges.mapNotNull { k -> net.nearestOn(k, x, y, OFF) }.filter { along(net.azimuthAt(it), to) }.minByOrNull { it.away - if (it.edge == before) 5 else 0 }
                kinds[i] = found.kind(x, y, to)
            }
        }
        val at = near.at
        // What is under a few steps only is a crossing or an error of the satellites
        val label = Array(size) { i -> spots[i]?.let { if (net.sport == Sport.BIKE) "${net.color(it.edge)} ${net.name(it.edge)}" else "${net.color(it.edge)}" } ?: "" }
        smooth(label, at, GAP)
        for (i in 1 until size) {
            if (label[i].isEmpty()) spots[i] = null
            else if (spots[i] == null) spots[i] = (i - 1 downTo 1).firstNotNullOfOrNull { spots[it] }
        }
        val ways = Array(size) { kinds[it].toString() }
        smooth(ways, at, 2 * GAP)
        val edge = IntArray(size) { i -> spots[i]?.edge ?: (-1 - (ways[max(i, 1)].toIntOrNull() ?: Bike.NONE)) }
        val h = heights(e, n, own, spots, at)
        val mark = ByteArray(size) { i -> spots[i]?.let { net.markAt(it) } ?: 0 }
        val minutes = FloatArray(size) { i -> if (i == 0) 0f else net.minutesOver(edge[i], at[i] - at[i - 1], (h[i] - h[i - 1]).toDouble()).toFloat() }
        if (size > 1) {
            edge[0] = edge[1]
            mark[0] = 0
        }
        return Route(e, n, h, edge, mark, minutes, net, before, 0.0)
    }

    /** Takes short pieces to those around them when these agree, and forgets short ones between unknown land. */
    private fun smooth(label: Array<String>, at: DoubleArray, short: Double) {
        if (label.size < 2) return
        label[0] = label[1]
        var changed = true
        var rounds = 0
        while (changed && rounds++ < 5) {
            changed = false
            var i = 1
            while (i < label.size) {
                var j = i
                while (j + 1 < label.size && label[j + 1] == label[i]) j++
                val before = if (i > 1) label[i - 1] else null
                val after = label.getOrNull(j + 1)
                val metres = at[j] - at[i - 1]
                val other = if (before != null && before == after) before else if (label[i].isNotEmpty() && (before ?: "").isEmpty() && (after ?: "").isEmpty() && (before != null || after != null)) "" else null
                if (metres < short && other != null && other != label[i]) {
                    for (k in i..j) label[k] = other
                    changed = true
                }
                i = j + 1
            }
        }
    }

    /** Known heights of the trails, those of the land elsewhere, and those of the file beyond the maps; without steps where the track lies some metres beside the trail. */
    private fun heights(e: DoubleArray, n: DoubleArray, own: FloatArray, spots: Array<Network.Spot?>, at: DoubleArray): FloatArray {
        val raw = DoubleArray(e.size) { i ->
            val spot = spots[i]?.edge?.let { net.nearestOn(it, e[i], n[i], 2 * OFF) }
            spot?.h ?: maps.relief.height(e[i], n[i]).takeIf { !it.isNaN() } ?: maps.land.height(e[i], n[i], true).takeIf { !it.isNaN() } ?: own[i].toDouble()
        }
        var last = raw.firstOrNull { !it.isNaN() } ?: 0.0
        for (i in raw.indices) if (raw[i].isNaN()) raw[i] = last else last = raw[i]
        return FloatArray(raw.size) { i ->
            var a = i
            var b = i
            while (a > 0 && at[i] - at[a - 1] < SMOOTH) a--
            while (b + 1 < raw.size && at[b + 1] - at[i] < SMOOTH) b++
            // As far on both sides, otherwise the ends would not be as high as they are
            val half = min(i - a, b - i)
            (raw.slice(i - half..i + half).sum() / (2 * half + 1)).toFloat()
        }
    }

    /** A place where another way leaves the route, with its azimuth and its kind as in MapLines. */
    class Exit(val at: Double, val azimuth: Double, val kind: Int, /** It has marks for walking. */ val marked: Boolean)

    /** All the ways of the map that leave the route or come to it, in the order of the route. */
    fun exits(r: Route): List<Exit> = Near(r.e, r.n).exits().sortedBy { it.at }

    /** The land along a way: finds quickly which part of it is near a point. */
    private inner class Near(val e: DoubleArray, val n: DoubleArray) {
        val at = DoubleArray(e.size).also { for (i in 1 until it.size) it[i] = it[i - 1] + hypot(e[i] - e[i - 1], n[i] - n[i - 1]) }
        private val cells = HashMap<Long, IntArray>() // pieces by the number of their second point

        init {
            val found = HashMap<Long, ArrayList<Int>>()
            for (i in 1 until e.size) {
                val x = Math.floorDiv(((e[i] + e[i - 1]) / 2).toInt(), CELL)
                val y = Math.floorDiv(((n[i] + n[i - 1]) / 2).toInt(), CELL)
                for (dx in -1..1) for (dy in -1..1) found.getOrPut(key(x + dx, y + dy)) { ArrayList() }.add(i)
            }
            for ((k, v) in found) cells[k] = v.toIntArray()
        }

        private fun key(x: Int, y: Int) = x.toLong() shl 32 or (y.toLong() and 0xFFFFFFFF)
        private fun cell(x: Double, y: Double) = cells[key(Math.floorDiv(x.toInt(), CELL), Math.floorDiv(y.toInt(), CELL))]

        /** Metres from the way, or a lot. */
        private fun away(x: Double, y: Double): Double = cell(x, y)?.minOf { i -> hypotTo(i, x, y).first } ?: 1e9

        private fun hypotTo(i: Int, x: Double, y: Double): Pair<Double, Double> {
            val t = Geo.along(x, y, e[i - 1], n[i - 1], e[i], n[i])
            return hypot(x - e[i - 1] - t * (e[i] - e[i - 1]), y - n[i - 1] - t * (n[i] - n[i - 1])) to at[i - 1] + t * (at[i] - at[i - 1])
        }

        /** Every time the way passes a point: metres from its start. */
        private fun passes(x: Double, y: Double): List<Double> {
            val all = (cell(x, y) ?: return emptyList()).map { hypotTo(it, x, y) }.filter { it.first <= SHORT }.sortedBy { it.second }
            val found = ArrayList<Pair<Double, Double>>()
            for (p in all) if (found.isEmpty() || p.second - found.last().second > 60) found.add(p) else if (p.first < found.last().first) found[found.size - 1] = p
            return found.map { it.second }
        }

        private fun inside(): List<Int> = lines.inside(e.min() - OUT, n.min() - OUT, e.max() + OUT, n.max() + OUT).filter { lines.kind[it] <= MapLines.PATH }

        /** Pieces of the ways of the map near this one. */
        fun ways(): Ways = Ways().also { w ->
            for (k in inside()) for (i in lines.first[k] + 1 until lines.first[k + 1]) {
                val x = lines.e[i - 1] + Network.EAST
                val y = lines.n[i - 1] + Network.NORTH
                val dx = lines.e[i] - lines.e[i - 1]
                val dy = lines.n[i] - lines.n[i - 1]
                val parts = max(1, ceil(hypot(dx, dy) / CELL).toInt())
                for (p in 0 until parts) {
                    val a = p / parts.toDouble()
                    val b = (p + 1) / parts.toDouble()
                    if (cell(x + dx * (a + b) / 2, y + dy * (a + b) / 2) != null) w.add(x + dx * a, y + dy * a, x + dx * b, y + dy * b, lines.kind[k].toInt())
                }
            }
        }

        inner class Ways {
            private inner class Piece(val ax: Double, val ay: Double, val bx: Double, val by: Double, val kind: Int)

            private val all = HashMap<Long, ArrayList<Piece>>()

            fun add(ax: Double, ay: Double, bx: Double, by: Double, kind: Int) {
                val x = Math.floorDiv(((ax + bx) / 2).toInt(), CELL)
                val y = Math.floorDiv(((ay + by) / 2).toInt(), CELL)
                val piece = Piece(ax, ay, bx, by, kind)
                for (dx in -1..1) for (dy in -1..1) all.getOrPut(key(x + dx, y + dy)) { ArrayList() }.add(piece)
            }

            /** What kind of way leads here in this direction. */
            fun kind(x: Double, y: Double, to: Double): Int = all[key(Math.floorDiv(x.toInt(), CELL), Math.floorDiv(y.toInt(), CELL))]?.mapNotNull { p ->
                if (!along(atan2(p.bx - p.ax, p.by - p.ay), to)) return@mapNotNull null
                val t = Geo.along(x, y, p.ax, p.ay, p.bx, p.by)
                val d = hypot(x - p.ax - t * (p.bx - p.ax), y - p.ay - t * (p.by - p.ay))
                if (d < OFF) p.kind to d else null
            }?.minByOrNull { it.second }?.let { ROADS[it.first] } ?: Bike.NONE
        }

        fun exits(): List<Exit> {
            val found = ArrayList<Exit>()
            for (k in inside()) {
                // The way point after point, with its distance from this one
                val xs = ArrayList<Double>()
                val ys = ArrayList<Double>()
                val d = ArrayList<Double>()
                for (i in lines.first[k] until lines.first[k + 1]) {
                    val x = lines.e[i] + Network.EAST
                    val y = lines.n[i] + Network.NORTH
                    if (xs.isNotEmpty()) {
                        val fromX = xs.last()
                        val fromY = ys.last()
                        val parts = max(1, ceil(hypot(x - fromX, y - fromY) / FINE).toInt())
                        for (p in 1..parts) {
                            xs.add(fromX + (x - fromX) * p / parts)
                            ys.add(fromY + (y - fromY) * p / parts)
                            d.add(away(xs.last(), ys.last()))
                        }
                    } else {
                        xs.add(x)
                        ys.add(y)
                        d.add(away(x, y))
                    }
                }
                fun leaves(j: Int, step: Int) {
                    var i = j + step
                    while (i in d.indices) {
                        if (d[i] <= ON) return
                        // Ways are cut at their crossings, so the first piece may be short
                        if (d[i] >= OUT || d[i] >= SHORT && i + step !in d.indices) {
                            val marked = net.sport == Sport.FOOT && net.nearest(xs[i], ys[i], 10.0) != null
                            for (s in passes(xs[j], ys[j])) found.add(Exit(s, atan2(xs[i] - xs[j], ys[i] - ys[j]), lines.kind[k].toInt(), marked))
                            return
                        }
                        i += step
                    }
                }
                // At a small roundabout the other way may begin some metres away
                for (j in d.indices) if (d[j] <= ON || d[j] <= SHORT && (j == 0 || j == d.size - 1)) {
                    if (j + 1 < d.size && d[j + 1] > ON) leaves(j, 1)
                    if (j > 0 && d[j - 1] > ON) leaves(j, -1)
                }
            }
            return found
        }
    }

    companion object {
        private const val STEP = 20.0 // metres between points of the route
        private const val CHUNK = 40
        private const val OFF = 20.0 // a track lies that far from its trail
        private const val GAP = 45.0
        private const val SMOOTH = 50.0
        private const val CELL = 40
        private const val FINE = 8.0
        private const val ON = 14.0
        private const val OUT = 32.0
        private const val SHORT = 20.0
        /** From the kinds of MapLines to those of Bike. */
        private val ROADS = intArrayOf(Bike.ROAD, Bike.ROAD, Bike.TRACK, Bike.PATH)

        /** Two directions of the same way, which may be walked both ways. */
        private fun along(a: Double, b: Double) = abs(sin(a - b)) < sin(40 * PI / 180)
    }
}
