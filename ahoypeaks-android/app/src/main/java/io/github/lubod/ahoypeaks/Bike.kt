package io.github.lubod.ahoypeaks

import android.content.SharedPreferences
import androidx.core.content.edit
import java.nio.ByteBuffer
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

enum class Sport {
    FOOT, BIKE, SKI;

    companion object {
        /** What the map has been left for. */
        fun of(prefs: SharedPreferences): Sport = if (Slopes(prefs).resort != null) SKI else if (Rides(prefs).on) BIKE else FOOT
    }
}

/** A marked cycle route. `color` is one of the four colours of marks, or Bike.OTHER. */
class Way(
    val ref: String, val color: Int, val name: String, /** The places it joins, as the map describes them; often empty. */ val about: String, val metres: Double,
    val edges: IntArray, /** Points from one end to the other every kilometre and a half; empty when there is no way through. */ val line: List<Utm.Point>, signs: List<Utm.Point>,
) {
    /** "5571 Okolo Hrubého vrchu" */
    val title = "$ref $name".trim()
    /** What is written on its boards. */
    val board = ref.ifEmpty { if (name.length > 16) name.take(15).trim() + "…" else name }
    val key get() = "$ref $name"
    /** The boards along it on the map. */
    val places: List<WayPlace> = signs.map { WayPlace(this, it.e, it.n) }
    /** It ends where it began. */
    val round get() = line.size > 2 && hypot(line[0].e - line.last().e, line[0].n - line.last().n) < 30

    fun nearest(e: Double, n: Double): WayPlace = places.minBy { hypot(it.e - e, it.n - n) }
    fun away(e: Double, n: Double): Double = places.minOf { hypot(it.e - e, it.n - n) }
}

/** A board of a cycle route on the map. */
class WayPlace(val way: Way, e: Double, n: Double) : Place(Kind.START, way.title, e, n, 0.0, null, 0.0, "") {
    override val sign get() = "⇄"
}

/** A part of a ride on one cycle route, or on one kind of way without a route, in metres from the start. */
class Stretch(val way: Way?, val kind: Int, val from: Double, val to: Double, /** Marks for walking, -1 without them. */ val color: Int = -1) {
    val metres get() = to - from
    /** Whether the next one is the same for somebody who rides there. */
    fun goesOn(next: Stretch) = way === next.way && color == next.color && (way != null || color >= 0 || kind == next.kind)
    private fun until(to: Double) = Stretch(way, kind, from, to, color)
    private fun since(from: Double) = Stretch(way, kind, from, to, color)

    companion object {
        private const val SHORT = 90.0

        fun add(s: Stretch, to: ArrayList<Stretch>) {
            val last = to.lastOrNull()
            if (last != null && last.goesOn(s)) to[to.size - 1] = last.until(s.to) else to.add(s)
        }

        /** A few metres over a crossing belong to what was before them. */
        fun join(found: ArrayList<Stretch>): List<Stretch> {
            while (found.size > 1) {
                val short = found.indices.filter { found[it].metres < SHORT }.minByOrNull { found[it].metres } ?: break
                val s = found.removeAt(short)
                if (short > 0) found[short - 1] = found[short - 1].until(s.to) else found[0] = found[0].since(s.from)
                val all = found.toList()
                found.clear()
                all.forEach { add(it, found) }
            }
            return found
        }
    }
}

/** Roads, tracks and marked cycle routes. Made by tools/build_bike.py. */
class Bike(data: ByteArray) {
    val network: Network
    val ways: List<Way>
    private val of = HashMap<String, List<Way>>()

    init {
        val b = ByteBuffer.wrap(data)
        network = Network(ByteArray(b.int).also { b.get(it) }, Sport.BIKE)
        val rows = ByteArray(b.int).also { b.get(it) }.toString(Charsets.UTF_8).lines().map { it.split('\t') }
        val edges = Array(rows.size) { ArrayList<Int>() }
        val numbers = HashMap<String, List<Int>>()
        for (k in 0 until network.edges) numbers.getOrPut(network.name(k)) { network.name(k).split(',').filter { it.isNotEmpty() }.map { it.toInt() } }.forEach { edges[it].add(k) }
        ways = rows.mapIndexed { i, f ->
            val line = f[5].split(';').filter { it.isNotEmpty() }.map { p -> p.split(',').let { Utm.Point(it[0].toDouble(), it[1].toDouble()) } }
            val signs = ArrayList<Utm.Point>()
            for (k in edges[i]) {
                // Boards of routes on the same road stand side by side
                val all = numbers.getValue(network.name(k))
                val p = network.middle(k, (all.indexOf(i) + 1.0) / (all.size + 1))
                if (signs.none { hypot(it.e - p.e, it.n - p.n) < BOARDS }) signs.add(p)
            }
            Way(f[0], f[1].toInt(), f[2], f[3], f[4].toDouble(), edges[i].toIntArray(), line, signs)
        }
        for ((name, all) in numbers) of[name] = all.map { ways[it] }
    }

    /** The cycle routes that lead over an edge. */
    fun ways(edge: Int): List<Way> = if (edge < 0) emptyList() else of[network.name(edge)] ?: emptyList()
    fun kind(edge: Int): Int = if (edge < 0) -1 - edge else ROAD + (network.colors(edge) shr 4 and 3)

    /** The cycle routes at a place of the map, the nearest first. */
    fun at(e: Double, n: Double, near: Double): List<Way> = (0 until network.edges).filter { network.color(it) <= OTHER && network.touches(it, e - near, n - near, e + near, n + near) }
        .mapNotNull { k -> network.nearestOn(k, e, n, near)?.let { k to it.away } }.sortedBy { it.second }.flatMap { ways(it.first) }.distinct()

    /** The nearest cycle route and the metres to it. */
    fun near(e: Double, n: Double, limit: Double): Pair<Way, Double>? {
        var best: Pair<Way, Double>? = null
        for (k in 0 until network.edges) if (network.color(k) <= OTHER) network.nearestOn(k, e, n, best?.second ?: limit)?.let { best = ways(k)[0] to it.away }
        return best
    }

    private var dearFor = -1
    private var dear = FloatArray(0)

    /** How many times longer every edge seems on a day of the year: people like to ride along the marks and without cars, and each bike has its ways. */
    @Synchronized
    fun dear(day: Int, mountain: Boolean): FloatArray {
        val key = day * 2 + if (mountain) 1 else 0
        if (key != dearFor) {
            val closed = network.dear(day)
            dear = FloatArray(network.edges) { k ->
                closed[k] * (if (network.color(k) <= OTHER) 0.8f else 1f) * CARS[traffic(network, k)] * (if (mountain) MOUNTAIN else TREKKING)[level(network, k)]
            }
            dearFor = key
        }
        return dear
    }

    /** The quickest way between two places that a cyclist would take; null when a bike may not go there. */
    fun route(from: Place, to: Place, day: Int, mountain: Boolean): Route? = network.route(from.e, from.n, to.e, to.n, dear(day, mountain))

    /** Along a cycle route from the place of it that is nearest to `from`, until its end or back to its beginning. */
    fun along(way: Way, back: Boolean, from: Place, day: Int, mountain: Boolean): Route? {
        val line = (if (back) way.line.asReversed() else way.line).filter { p -> way.edges.any { network.nearestOn(it, p.e, p.n, 30.0) != null } }
        if (line.size < 2) return null
        val own = way.edges.toHashSet()
        val dear = dear(day, mountain).let { all -> FloatArray(all.size) { if (it in own) min(all[it], 1f) * 0.3f else all[it] } }
        // Whoever is at the other end of a way around is at its beginning
        val begin = line.minOf { hypot(it.e - from.e, it.n - from.n) }.let { least -> line.indexOfFirst { hypot(it.e - from.e, it.n - from.n) <= least + 1 } }
        var whole: Route? = null
        if (hypot(line[begin].e - from.e, line[begin].n - from.n) > 30) whole = network.route(from.e, from.n, line[begin].e, line[begin].n, dear(day, mountain)) { it in own } ?: return null
        for (i in begin until line.size - 1) {
            val leg = network.route(line[i].e, line[i].n, line[i + 1].e, line[i + 1].n, dear, { it in own }) { it in own } ?: return null
            whole = whole?.plus(leg) ?: leg
        }
        return whole
    }

    /** What a ride leads on, with as few changes as possible. A cycle route that is ridden whole goes first. */
    fun stretches(r: Route, wanted: Way? = null): List<Stretch> {
        val found = ArrayList<Stretch>()
        var i = 1
        while (i < r.size) {
            val all = ways(r.edgeAt(i))
            val kind = kind(r.edgeAt(i))
            fun until(fits: (Int) -> Boolean): Int {
                var j = i
                while (j + 1 < r.size && fits(r.edgeAt(j + 1))) j++
                return j
            }
            val (way, end) = if (all.isEmpty()) null to until { ways(it).isEmpty() && kind(it) == kind }
            else if (wanted in all) wanted to until { wanted in ways(it) }
            else all.map { w -> w to until { edge -> ways(edge).let { w in it && wanted !in it } } }.maxBy { it.second }
            Stretch.add(Stretch(way, kind, r.at[i - 1], r.at[end]), found)
            i = end + 1
        }
        return Stretch.join(found)
    }

    /** Metres of a ride on every level of the surface, and then those on ways it knows nothing about. */
    fun surfaces(r: Route): DoubleArray = DoubleArray(5).also { for (i in 1 until r.size) it[r.edgeAt(i).let { k -> if (k < 0) 4 else level(network, k) }] += r.at[i] - r.at[i - 1] }

    /** Metres among many cars. */
    fun busy(r: Route): Double = (1 until r.size).sumOf { if (r.edgeAt(it) >= 0 && traffic(network, r.edgeAt(it)) >= 2) r.at[it] - r.at[it - 1] else 0.0 }

    companion object {
        /** What an edge shows: a cycle route without one of the four colours, or the kind of the way. */
        const val OTHER = 4
        const val ROAD = 5
        const val TRACK = 6
        const val PATH = 7
        const val CYCLEWAY = 8
        /** There is no way on the map. */
        const val NONE = 9
        /** Levels of the surface: asphalt, good tracks, stones and roots, paths for mountain bikes. */
        const val FIRM = 1
        const val ROUGH = 2
        private const val BOARDS = 1200.0
        /** Metres per second on the level for the levels of the surface. */
        val SPEED = doubleArrayOf(5.0, 4.0, 2.8, 2.0)
        /** What the surface may be like where nobody has said it. */
        fun guess(kind: Int): Int = when (kind) { ROAD, CYCLEWAY -> 0; TRACK -> ROUGH; else -> 3 }
        private val CARS = floatArrayOf(1f, 1.15f, 1.8f, 3f)
        private val TREKKING = floatArrayOf(1f, 1f, 2.2f, 6f)
        private val MOUNTAIN = floatArrayOf(1.25f, 1f, 1f, 1.3f)
        private val FASTEST = doubleArrayOf(10.0, 6.5, 4.0, 2.5) // metres per second downhill

        fun level(net: Network, edge: Int): Int = net.colors(edge) and 3
        /** Cars: none or a few, a road of the third, the second and the first class. */
        fun traffic(net: Network, edge: Int): Int = net.colors(edge) shr 2 and 3

        /** Minutes of a ride; `speed` is that on the level in metres per second. */
        fun minutes(length: Double, rise: Double, speed: Double, level: Int): Double = if (rise >= 0 || length <= 0) length / speed / 60 + max(0.0, rise) / CLIMB else
            length / min(speed * (1 + 10 * -rise / length), max(speed, FASTEST[level])) / 60
        private const val CLIMB = 11.0 // metres of height in a minute, besides the way itself
    }
}

/** What the cyclist has chosen. */
class Rides(private val prefs: SharedPreferences) {
    /** Whether the map is that for the bike. */
    var on: Boolean
        get() = prefs.getBoolean("bike", false)
        set(value) = prefs.edit { putBoolean("bike", value) }

    /** A mountain bike goes everywhere, a trekking one rather on good surfaces. */
    var mountain: Boolean
        get() = prefs.getBoolean("bike_mountain", false)
        set(value) = prefs.edit { putBoolean("bike_mountain", value) }
}
