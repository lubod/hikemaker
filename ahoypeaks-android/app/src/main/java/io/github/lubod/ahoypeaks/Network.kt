package io.github.lubod.ahoypeaks

import java.nio.ByteBuffer
import java.util.PriorityQueue
import kotlin.math.hypot
import kotlin.math.max

/** Marked trails of all maps, cut at the places where they meet. Made by tools/build_map.py. Lifts and pistes are another such network, see Ski, and ways for the bike too. */
class Network(data: ByteArray, val sport: Sport = Sport.FOOT) {
    private val ski = sport == Sport.SKI

    class Post(val name: String, val e: Double, val n: Double)

    /** A point on a trail: between the points i and i + 1 of the arrays. */
    class Spot(val edge: Int, val i: Int, val t: Double, val e: Double, val n: Double, val h: Double, val away: Double)

    /** Days of the year a trail is closed on, both as month * 100 + day; the end may lie in the next year. */
    class Period(val from: Int, val to: Int) {
        fun holds(day: Int): Boolean = if (from <= to) day in from..to else day >= from || day <= to
    }

    val periods: List<Period>
    private val names: Array<String>
    val edges: Int
    private val name: IntArray
    private val colorOf: ByteArray
    private val mask: ByteArray
    private val oneway: BooleanArray
    private val slower: FloatArray // on lifts, pistes and for the bike metres per second
    val from: IntArray
    val to: IntArray
    /** Edge k has the points first[k] until first[k + 1]. */
    val first: IntArray
    val e: FloatArray // from EAST and NORTH, exact to centimetres
    val n: FloatArray
    val h: FloatArray
    private val mark: ByteArray
    private val box: FloatArray
    val posts: List<Post>

    private val there: FloatArray // minutes along the edge
    private val back: FloatArray
    private val links: Array<IntArray> // edges of every node
    private val part: IntArray // connected part of the network every node belongs to

    init {
        val b = ByteBuffer.wrap(data)
        fun text() = ByteArray(b.short.toInt() and 0xFFFF).also { b.get(it) }.toString(Charsets.UTF_8)
        names = Array(b.int) { text() }
        periods = List(b.int) { Period(b.short.toInt(), b.short.toInt()) }
        val nodes = b.int
        edges = b.int
        name = IntArray(edges)
        colorOf = ByteArray(edges)
        mask = ByteArray(edges)
        oneway = BooleanArray(edges)
        slower = FloatArray(edges)
        from = IntArray(edges)
        to = IntArray(edges)
        first = IntArray(edges + 1)
        box = FloatArray(edges * 4)
        there = FloatArray(edges)
        back = FloatArray(edges)
        var pe = FloatArray(1 shl 18)
        var pn = FloatArray(1 shl 18)
        var ph = FloatArray(1 shl 18)
        var pm = ByteArray(1 shl 18)
        for (k in 0 until edges) {
            name[k] = b.short.toInt() and 0xFFFF
            colorOf[k] = b.get()
            mask[k] = b.get()
            oneway[k] = b.get().toInt() != 0
            slower[k] = (b.get().toInt() and 0xFF) / (if (sport == Sport.FOOT) 100f else 10f)
            from[k] = b.int
            to[k] = b.int
            val count = b.short.toInt() and 0xFFFF
            val at = first[k]
            first[k + 1] = at + count
            if (at + count > pe.size) {
                pe = pe.copyOf(pe.size * 2)
                pn = pn.copyOf(pe.size)
                ph = ph.copyOf(pe.size)
                pm = pm.copyOf(pe.size)
            }
            var x = b.int - (EAST * 10).toInt()
            var y = b.int - (NORTH * 10).toInt()
            for (i in at until at + count) {
                if (i > at) {
                    x += b.short
                    y += b.short
                }
                pe[i] = x / 10f
                pn[i] = y / 10f
            }
            for (i in at until at + count) ph[i] = (b.short.toInt() and 0xFFFF) / 10f
            b.get(pm, at, count)
            box[k * 4] = (at until at + count).minOf { pe[it] }
            box[k * 4 + 1] = (at until at + count).minOf { pn[it] }
            box[k * 4 + 2] = (at until at + count).maxOf { pe[it] }
            box[k * 4 + 3] = (at until at + count).maxOf { pn[it] }
        }
        e = pe.copyOf(first[edges])
        n = pn.copyOf(first[edges])
        h = ph.copyOf(first[edges])
        mark = pm.copyOf(first[edges])
        posts = List(b.int) { Post(text(), b.int.toDouble(), b.int.toDouble()) }
        for (k in 0 until edges) for (i in first[k] until first[k + 1] - 1) {
            there[k] += minutes(k, i, i + 1).toFloat()
            back[k] += minutes(k, i + 1, i).toFloat()
        }
        val count = IntArray(nodes)
        for (k in 0 until edges) {
            count[from[k]]++
            count[to[k]]++
        }
        links = Array(nodes) { IntArray(count[it]) }
        for (k in 0 until edges) {
            links[from[k]][--count[from[k]]] = k
            links[to[k]][--count[to[k]]] = k
        }
        part = IntArray(nodes) { -1 }
        for (start in 0 until nodes) {
            if (part[start] >= 0) continue
            val todo = ArrayDeque(listOf(start))
            part[start] = start
            while (todo.isNotEmpty()) for (k in links[todo.removeLast()]) for (v in intArrayOf(from[k], to[k])) if (part[v] < 0) {
                part[v] = start
                todo.add(v)
            }
        }
    }

    fun name(edge: Int): String = names[name[edge]]
    fun color(edge: Int): Int = colorOf[edge].toInt()
    /** All the marks of the trail as bits; for the bike see Bike. */
    fun colors(edge: Int): Int = mask[edge].toInt()
    /** Chains, rungs or a ladder at a point. */
    fun marked(i: Int): Boolean = mark[i].toInt() and 3 != 0
    /** When the trail is closed at a point. */
    fun closed(i: Int): Period? = periods.getOrNull((mark[i].toInt() and 0xFF shr 2) - 1)
    fun touches(edge: Int, west: Double, south: Double, east: Double, north: Double): Boolean =
        box[edge * 4] + EAST <= east && box[edge * 4 + 2] + EAST >= west && box[edge * 4 + 1] + NORTH <= north && box[edge * 4 + 3] + NORTH >= south

    private fun minutes(edge: Int, i: Int, j: Int): Double = minutes(edge, hypot(e[j] - e[i], n[j] - n[i]).toDouble(), (h[j] - h[i]).toDouble())

    private fun minutes(edge: Int, metres: Double, rise: Double): Double = when {
        sport == Sport.FOOT -> Walk.minutes(metres, rise) * slower[edge]
        sport == Sport.BIKE -> Bike.minutes(metres, rise, slower[edge].toDouble(), Bike.level(this, edge))
        color(edge) == Ski.LIFT -> metres / slower[edge] / 60
        else -> metres / slower[edge] / 60 + max(0.0, rise) / 8 // with the skis on the shoulder
    }

    /** The nearest trail within `limit` metres. */
    fun nearest(pe: Double, pn: Double, limit: Double): Spot? {
        var best = limit
        var found: Spot? = null
        for (k in 0 until edges) onEdge(k, pe, pn, best)?.let {
            best = it.away
            found = it
        }
        return found
    }

    /** The point of one trail nearest to a place. */
    fun nearestOn(edge: Int, pe: Double, pn: Double, limit: Double): Spot? = onEdge(edge, pe, pn, limit)

    private fun onEdge(k: Int, pe: Double, pn: Double, limit: Double): Spot? {
        if (!touches(k, pe - limit, pn - limit, pe + limit, pn + limit)) return null
        var best = limit
        var at = -1
        var part = 0.0
        val x = pe - EAST
        val y = pn - NORTH
        for (i in first[k] until first[k + 1] - 1) {
            val t = Geo.along(x, y, e[i].toDouble(), n[i].toDouble(), e[i + 1].toDouble(), n[i + 1].toDouble())
            val d = hypot(x - e[i] - t * (e[i + 1] - e[i]), y - n[i] - t * (n[i + 1] - n[i]))
            if (d < best) {
                best = d
                at = i
                part = t
            }
        }
        return if (at < 0) null else spot(k, at, part, best)
    }

    private fun spot(k: Int, i: Int, t: Double, away: Double) = Spot(
        k, i, t, EAST + e[i] + (e[i + 1] - e[i]) * t, NORTH + n[i] + (n[i + 1] - n[i]) * t, h[i] + (h[i + 1] - h[i]) * t, away,
    )

    /** Azimuth of the trail at a spot. */
    fun azimuthAt(s: Spot): Double = kotlin.math.atan2((e[s.i + 1] - e[s.i]).toDouble(), (n[s.i + 1] - n[s.i]).toDouble())
    /** Chains and closures at a spot, as Route knows them. */
    fun markAt(s: Spot): Byte = mark[if (s.t < 0.5) s.i else s.i + 1]
    fun oneway(edge: Int): Boolean = oneway[edge]

    /** Minutes over an edge; a number under zero is a way that the network does not know, see Route.edgeAt. */
    fun minutesOver(edge: Int, metres: Double, rise: Double): Double =
        if (edge >= 0) minutes(edge, metres, rise) else if (sport == Sport.BIKE) Bike.minutes(metres, rise, Bike.SPEED[Bike.guess(-1 - edge)], Bike.guess(-1 - edge)) else Walk.minutes(metres, rise)

    private var dearDay = -1
    private var dear = FloatArray(0)

    /** How many times longer a trail seems on a day when it is closed; the way around may be that much longer. */
    @Synchronized
    fun dear(day: Int): FloatArray {
        if (day != dearDay) {
            val shut = periods.map { day > 0 && it.holds(day) }
            dear = FloatArray(edges) { k ->
                val points = first[k] until first[k + 1]
                1 + (CLOSED - 1) * points.count { i -> (mark[i].toInt() and 0xFF shr 2).let { it > 0 && shut[it - 1] } } / points.count()
            }
            dearDay = day
        }
        return dear
    }

    /** The point of an edge in a part of its length, 0 to 1. */
    fun middle(k: Int, part: Double): Utm.Point {
        fun metres(i: Int) = hypot(e[i + 1] - e[i], n[i + 1] - n[i]).toDouble()
        val all = first[k] until first[k + 1] - 1
        var left = all.sumOf(::metres) * part
        val i = all.firstOrNull { i -> metres(i).let { d -> (left <= d).also { if (!it) left -= d } } } ?: return Utm.Point(EAST + e[all.last + 1], NORTH + n[all.last + 1])
        val t = if (left > 0) left / metres(i) else 0.0
        return Utm.Point(EAST + e[i] + (e[i + 1] - e[i]) * t, NORTH + n[i] + (n[i + 1] - n[i]) * t)
    }

    /** The nearest trail of every connected part of the network: each of them may be the right one. */
    private fun spots(pe: Double, pn: Double, limit: Double = REACH, fits: ((Int) -> Boolean)? = null): Map<Int, Spot> {
        val best = HashMap<Int, Spot>()
        for (k in 0 until edges) {
            if (fits != null && !fits(k)) continue
            val p = part[from[k]]
            onEdge(k, pe, pn, best[p]?.away ?: limit)?.let { best[p] = it }
        }
        return best
    }

    /** Walking times from several places at once: to every other one it knows which of them is the quickest. Trails closed on the day seem longer. */
    inner class Reach(starts: List<Place>, near: Double, private val dear: FloatArray) {
        constructor(starts: List<Place>, near: Double, day: Int) : this(starts, near, dear(day))

        private val best = FloatArray(links.size) { Float.MAX_VALUE }
        private val who = IntArray(links.size) { -1 }
        private val onEdges = HashMap<Int, ArrayList<Pair<Int, Spot>>>()

        init {
            val queue = PriorityQueue<Pair<Float, Int>>(compareBy { it.first })
            fun reach(node: Int, time: Float, start: Int) {
                if (time < best[node]) {
                    best[node] = time
                    who[node] = start
                    queue.add(time to node)
                }
            }
            for ((i, p) in starts.withIndex()) for (s in spots(p.e, p.n, near).values) {
                onEdges.getOrPut(s.edge) { ArrayList() }.add(i to s)
                reach(to[s.edge], minutesFrom(s, true) * dear[s.edge], i)
                if (!oneway[s.edge]) reach(from[s.edge], minutesFrom(s, false) * dear[s.edge], i)
            }
            while (queue.isNotEmpty()) {
                val (time, node) = queue.poll()!!
                if (time > best[node]) continue
                for (k in links[node]) {
                    if (from[k] == node) reach(to[k], time + there[k] * dear[k], who[node])
                    if (to[k] == node && !oneway[k]) reach(from[k], time + back[k] * dear[k], who[node])
                }
            }
        }

        /** Number of the quickest start and the minutes from it; null when no trail leads there. */
        fun to(s: Spot): Pair<Int, Double>? {
            val k = s.edge
            val along = minutesFrom(s, true) * dear[k]
            val against = minutesFrom(s, false) * dear[k]
            val ways = arrayListOf(best[from[k]] + there[k] * dear[k] - along to who[from[k]])
            if (!oneway[k]) ways.add(best[to[k]] + back[k] * dear[k] - against to who[to[k]])
            for ((i, a) in onEdges[k] ?: emptyList()) {
                if (s.i + s.t >= a.i + a.t) ways.add(minutesFrom(a, true) * dear[k] - along to i)
                else if (!oneway[k]) ways.add(minutesFrom(a, false) * dear[k] - against to i)
            }
            return ways.minBy { it.first }.takeIf { it.first < 1e6f && it.second >= 0 }?.let { it.second to it.first.toDouble() }
        }
    }

    /**
     * The quickest way over marked trails; null when they do not lead there. One-way trails are respected.
     * With a day of the year (month * 100 + day) it goes around the trails that are closed then, if there is a way not much longer.
     */
    fun route(fromE: Double, fromN: Double, toE: Double, toN: Double, day: Int = 0): Route? = route(fromE, fromN, toE, toN, dear(day))

    /** The same when `dear` says how many times longer an edge seems. The ends may be only on edges that fit. */
    fun route(fromE: Double, fromN: Double, toE: Double, toN: Double, dear: FloatArray, start: ((Int) -> Boolean)? = null, goal: ((Int) -> Boolean)? = null): Route? {
        val starts = spots(fromE, fromN, fits = start)
        val ends = spots(toE, toN, fits = goal)
        return starts.keys.filter { it in ends }.sortedBy { starts.getValue(it).away + ends.getValue(it).away }
            .firstNotNullOfOrNull { way(listOf(starts.getValue(it)), listOf(ends.getValue(it)), dear) }
    }

    /**
     * The quickest way over lifts and pistes from anything that is near the start to anything near the goal.
     * `dear` says how many times longer an edge seems; those with CLOSED_TODAY are not used at all, but who is `there` already may go down them.
     */
    fun skiRoute(fromE: Double, fromN: Double, toE: Double, toN: Double, dear: FloatArray, there: Boolean): Route? {
        val starts = around(fromE, fromN, dear)
        // Who stands on a piste that is too hard has to go down it at least to the next one
        val least = (starts.minOfOrNull { it.away } ?: REACH) - 20
        val here = if (!there) emptyList() else (0 until edges).filter { dear[it] >= CLOSED_TODAY && color(it) < Ski.LIFT }.mapNotNull { onEdge(it, fromE, fromN, AT_STATION) }.filter { it.away < least }
        return way(starts + here, around(toE, toN, dear), dear, 1 / 60f)
    }

    private fun around(pe: Double, pn: Double, dear: FloatArray): List<Spot> {
        val all = (0 until edges).filter { dear[it] < CLOSED_TODAY }.mapNotNull { onEdge(it, pe, pn, REACH) }
        // Nobody gets on or off a lift on its way
        val (lifts, pistes) = all.partition { color(it.edge) == Ski.LIFT }
        val stations = lifts.filter { s -> s.away < AT_STATION && intArrayOf(first[s.edge], first[s.edge + 1] - 1).any { hypot(EAST + e[it] - s.e, NORTH + n[it] - s.n) < AT_STATION } }
        // High over the land there is only the lift itself
        val riding = lifts.filter { it.away < ON_LIFT }
        if (riding.isNotEmpty() && pistes.none { it.away < 2 * ON_LIFT }) return riding
        // At a station people walk around, elsewhere there may be a wood between two pistes
        val some = (stations + pistes).ifEmpty { lifts }
        val least = some.minOfOrNull { it.away } ?: return some
        return some.filter { it.away <= if (stations.isEmpty()) least + 20 else max(AT_STATION, least + 20) }
    }

    /** From the best of the starts to the best of the ends; a metre to them on foot takes `walk` minutes. */
    private fun way(starts: List<Spot>, ends: List<Spot>, dear: FloatArray, walk: Float = 0f): Route? {
        fun there(k: Int) = there[k] * dear[k]
        fun back(k: Int) = back[k] * dear[k]
        fun partly(s: Spot, along: Boolean) = minutesFrom(s, along) * dear[s.edge]
        fun far(s: Spot) = (s.away * walk).toFloat()
        val best = FloatArray(links.size) { Float.MAX_VALUE }
        val by = IntArray(links.size) { -1 } // the edge that leads to a node
        val queue = PriorityQueue<Pair<Float, Int>>(compareBy { it.first })
        fun reach(node: Int, time: Float, edge: Int) {
            if (time < best[node]) {
                best[node] = time
                by[node] = edge
                queue.add(time to node)
            }
        }
        // Under START there are two numbers for every start: along its edge and back
        for ((i, a) in starts.withIndex()) {
            val seems = if (dear[a.edge] >= CLOSED_TODAY) 1f else dear[a.edge]
            reach(to[a.edge], far(a) + minutesFrom(a, true) * seems, START - 2 * i)
            if (!oneway[a.edge]) reach(from[a.edge], far(a) + minutesFrom(a, false) * seems, START - 2 * i - 1)
        }
        // What is left from the ends of the last edges; farther than the best way found there is no need to look
        val rest = HashMap<Int, Float>()
        for (b in ends) {
            rest.merge(from[b.edge], there(b.edge) - partly(b, true) + far(b), ::minOf)
            if (!oneway[b.edge]) rest.merge(to[b.edge], back(b.edge) - partly(b, false) + far(b), ::minOf)
        }
        var least = Float.MAX_VALUE
        while (queue.isNotEmpty()) {
            val (time, node) = queue.poll()!!
            if (time > least) break
            if (time > best[node]) continue
            rest[node]?.let { least = minOf(least, time + it) }
            for (k in links[node]) {
                if (from[k] == node) reach(to[k], time + there(k), k)
                if (to[k] == node && !oneway[k]) reach(from[k], time + back(k), k)
            }
        }
        // The last edge is entered at one of its ends, or it is the first one too
        class Found(val time: Float, val start: Spot?, val goal: Spot, val viaFrom: Boolean)
        val last = ends.flatMap { b ->
            listOfNotNull(
                Found(best[from[b.edge]] + there(b.edge) - partly(b, true) + far(b), null, b, true),
                if (oneway[b.edge]) null else Found(best[to[b.edge]] + back(b.edge) - partly(b, false) + far(b), null, b, false),
            ) + starts.filter { it.edge == b.edge }.mapNotNull { a ->
                if (b.i + b.t >= a.i + a.t) Found(partly(a, true) - partly(b, true) + far(a) + far(b), a, b, true)
                else if (oneway[a.edge]) null else Found(partly(a, false) - partly(b, false) + far(a) + far(b), a, b, false)
            }
        }.sortedBy { if (it.start == null) 1 else 0 }.minByOrNull { it.time }?.takeIf { it.time < 1e6f } ?: return null
        val b = last.goal
        val made = Maker()
        val a: Spot
        if (last.start != null) {
            a = last.start
            made.add(a.edge, a)
            made.between(a.edge, a.i + a.t, b.i + b.t)
        } else {
            val edgesBack = ArrayList<Pair<Int, Boolean>>() // and whether along the edge
            var node = if (last.viaFrom) from[b.edge] else to[b.edge]
            while (by[node] >= 0) {
                val k = by[node]
                // A loop has the same node at both ends; then the quicker way round was taken
                val along = if (from[k] == to[k]) there[k] <= back[k] || oneway[k] else to[k] == node
                edgesBack.add(k to along)
                node = if (along) from[k] else to[k]
            }
            val begun = START - by[node]
            a = starts[begun / 2]
            made.add(a.edge, a)
            made.between(a.edge, a.i + a.t, if (begun % 2 == 0) first[a.edge + 1] - 1.0 else first[a.edge].toDouble())
            for ((k, along) in edgesBack.asReversed()) {
                val end = first[k + 1] - 1.0
                if (along) made.between(k, first[k].toDouble(), end) else made.between(k, end, first[k].toDouble())
            }
            made.between(b.edge, if (last.viaFrom) first[b.edge].toDouble() else first[b.edge + 1] - 1.0, b.i + b.t)
        }
        made.add(b.edge, b)
        return made.route(a.away, b.away)
    }

    /** A place where a route comes to other trails: its point and the azimuths of those it does not take, which are `edges`. */
    class Junction(val i: Int, val others: List<Double>, val node: Int, val edges: List<Int>)

    fun junctions(r: Route): List<Junction> {
        val found = ArrayList<Junction>()
        for (i in 0 until r.size - 1) {
            val come = r.edgeAt(i)
            val go = r.edgeAt(i + 1)
            if (come == go) continue
            fun here(point: Int) = hypot(EAST + e[point] - r.e[i], NORTH + n[point] - r.n[i]) < 0.5
            val node = if (here(first[come])) from[come] else if (here(first[come + 1] - 1)) to[come] else continue
            val others = ArrayList<Double>()
            val taken = ArrayList<Int>()
            for (k in links[node].distinct()) {
                if (k == come || k == go) continue
                // Pistes that only end here do not lead anywhere
                if (!ski || from[k] == node || !oneway[k]) taken.add(k)
                if (from[k] == node) others.add(azimuth(k, true))
                if (to[k] == node) others.add(azimuth(k, false))
            }
            if (others.isNotEmpty()) found.add(Junction(i, others, node, taken))
        }
        return found
    }

    /** Where an edge leads from one of its ends. */
    fun azimuth(k: Int, node: Int): Double = azimuth(k, from[k] == node)

    /** Where an edge leads from its start, or from its end back. */
    private fun azimuth(k: Int, along: Boolean): Double {
        val a = if (along) first[k] else first[k + 1] - 1
        val step = if (along) 1 else -1
        var i = a
        do i += step while (i + step in first[k] until first[k + 1] && hypot(e[i] - e[a], n[i] - n[a]) < 25)
        return kotlin.math.atan2((e[i] - e[a]).toDouble(), (n[i] - n[a]).toDouble())
    }

    /** Minutes from a spot to the end of its edge, or back to its start. */
    private fun minutesFrom(s: Spot, along: Boolean): Float {
        var sum = 0.0
        val d = hypot(e[s.i + 1] - e[s.i], n[s.i + 1] - n[s.i]).toDouble()
        if (along) {
            sum += minutes(s.edge, d * (1 - s.t), h[s.i + 1] - s.h)
            for (i in s.i + 1 until first[s.edge + 1] - 1) sum += minutes(s.edge, i, i + 1)
        } else {
            sum += minutes(s.edge, d * s.t, h[s.i] - s.h)
            for (i in s.i downTo first[s.edge] + 1) sum += minutes(s.edge, i, i - 1)
        }
        return sum.toFloat()
    }

    private inner class Maker {
        private val pe = ArrayList<Double>()
        private val pn = ArrayList<Double>()
        private val ph = ArrayList<Float>()
        private val edge = ArrayList<Int>() // that leads to the point
        private val aid = ArrayList<Byte>()
        private val time = ArrayList<Float>() // minutes from the last point

        fun add(k: Int, s: Spot) = put(k, s.e, s.n, s.h.toFloat(), 0)

        private fun put(k: Int, x: Double, y: Double, height: Float, m: Byte) {
            if (pe.isNotEmpty() && hypot(pe.last() - x, pn.last() - y) < 0.05) return
            time.add(if (pe.isEmpty()) 0f else minutes(k, hypot(pe.last() - x, pn.last() - y), (height - ph.last()).toDouble()).toFloat())
            pe.add(x)
            pn.add(y)
            ph.add(height)
            edge.add(k)
            aid.add(m)
        }

        /** Points of an edge between two places given as index + part, without the places themselves unless they are points. */
        fun between(k: Int, a: Double, b: Double) {
            val range = if (b >= a) kotlin.math.ceil(a).toInt()..kotlin.math.floor(b).toInt() else kotlin.math.floor(a).toInt() downTo kotlin.math.ceil(b).toInt()
            for (i in range) put(k, EAST + e[i], NORTH + n[i], h[i], mark[i])
        }

        fun route(before: Double, after: Double): Route {
            if (pe.size == 1) { // the start is the end
                pe.add(pe[0])
                pn.add(pn[0])
                ph.add(ph[0])
                edge.add(edge[0])
                aid.add(0)
                time.add(0f)
            }
            return Route(pe.toDoubleArray(), pn.toDoubleArray(), ph.toFloatArray(), edge.toIntArray(), aid.toByteArray(), time.toFloatArray(), this@Network, before, after)
        }
    }

    companion object {
        const val EAST = 300000.0 // the middle of the maps, so that floats are exact enough
        const val NORTH = 5400000.0
        private const val REACH = 3000.0
        private const val CLOSED = 4f
        private const val START = -2
        /** An edge that seems so long is not used. */
        const val CLOSED_TODAY = 1e12f
        private const val AT_STATION = 60.0
        private const val ON_LIFT = 25.0
    }
}

object Walk {
    /** Walking time as on the yellow signs; the game counts it in the same way. */
    fun minutes(length: Double, rise: Double): Double = length / 78.0 + max(0.0, rise) / 10.5 + max(0.0, -rise) / 28.0
}

/** A planned way. `before` and `after` are the metres from its ends to the places it joins, away from marked trails. */
class Route(
    e: DoubleArray, n: DoubleArray, h: FloatArray, private val edge: IntArray, private val mark: ByteArray, /** Minutes from the last point. */ private val minutes: FloatArray,
    /** Where its edges belong. */ val net: Network, val before: Double, val after: Double,
) : Line(e, n, h) {
    private val time = DoubleArray(size).also { for (i in 1 until size) it[i] = it[i - 1] + minutes[i] }

    /** Minutes of walking from a distance to the end. */
    fun minutes(from: Double = 0.0): Double = time.last() - timeAt(from)

    fun timeAt(distance: Double): Double {
        val i = at.binarySearch(distance).let { if (it >= 0) return time[it] else -it - 1 }
        if (i <= 0) return 0.0
        if (i >= size) return time.last()
        return time[i - 1] + (time[i] - time[i - 1]) * (distance - at[i - 1]) / (at[i] - at[i - 1])
    }

    /** The edge that leads to a point. Under zero there is none: a way from a file leads over something else, whose kind is Bike.kind. */
    fun edgeAt(i: Int): Int = edge[i]

    /** Metres of the pieces for which something holds; a piece has the number of the point to which it leads. */
    fun metres(holds: (Int) -> Boolean): Double = (1 until size).sumOf { if (holds(it)) at[it] - at[it - 1] else 0.0 }

    /** Metres against the direction in which a trail may be walked. */
    val against: Double get() = metres { i ->
        val k = edge[i]
        val s = if (k < 0 || !net.oneway(k)) null else net.nearestOn(k, (e[i] + e[i - 1]) / 2, (n[i] + n[i - 1]) / 2, 60.0)
        s != null && kotlin.math.cos(net.azimuthAt(s) - kotlin.math.atan2(e[i] - e[i - 1], n[i] - n[i - 1])) < -0.5
    }

    /** The first point behind a distance. */
    fun after(distance: Double): Int = at.binarySearch(minOf(distance + 0.1, length)).let { if (it >= 0) it else -it - 1 }.coerceIn(1, size - 1)

    /** Kinds of chains (1), rungs (2) and ladders (3) on the way. */
    val aids: Set<Int> get() = mark.map { it.toInt() and 3 }.toSet() - 0
    fun aided(i: Int): Boolean = mark[i].toInt() and 3 != 0

    /** Metres that are closed for a part of the year. */
    val closed: Map<Network.Period, Double> get() {
        val all = LinkedHashMap<Network.Period, Double>()
        for (i in 1 until size) {
            val k = mark[i].toInt() and 0xFF shr 2
            if (k > 0 && k == mark[i - 1].toInt() and 0xFF shr 2) all.merge(net.periods[k - 1], at[i] - at[i - 1], Double::plus)
        }
        return all
    }

    /** This way and then the next one. */
    operator fun plus(next: Route): Route = Route(
        e + next.e, n + next.n, h + next.h, edge + next.edge, mark + next.mark,
        minutes + next.minutes.copyOf().also { it[0] = Walk.minutes(hypot(next.e[0] - e.last(), next.n[0] - n.last()), (next.h[0] - h.last()).toDouble()).toFloat() }, net, before, next.after,
    )

    class Stop(val name: String, val at: Double, val height: Int, val minutes: Double)

    /** Named places the way leads over, with the time from the start. */
    fun stops(places: List<Place>, posts: List<Network.Post>): List<Stop> {
        val west = e.min() - NEAR
        val east = e.max() + NEAR
        val south = n.min() - NEAR
        val north = n.max() + NEAR
        class Found(val name: String, val at: Double, val rank: Int)
        val found = ArrayList<Found>()
        fun tryOut(name: String, pe: Double, pn: Double, near: Double, rank: Int) {
            if (pe < west || pe > east || pn < south || pn > north) return
            val (s, away) = nearest(pe, pn)
            if (away <= near) found.add(Found(name, s, rank))
        }
        for (p in places) tryOut(p.name, p.e, p.n, NEAR, if (p.kind == Kind.PEAK || p.kind == Kind.HUT) 0 else if (p.kind == Kind.PASS) 1 else 3)
        for (p in posts) tryOut(p.name, p.e, p.n, 40.0, 2)
        val kept = ArrayList<Found>()
        for (f in found.sortedBy { it.rank }) if (kept.none { kotlin.math.abs(it.at - f.at) < 150 || it.name == f.name }) kept.add(f)
        return kept.sortedBy { it.at }.map { Stop(it.name, it.at, spot(it.at).h.toInt(), timeAt(it.at)) }
    }

    private companion object {
        const val NEAR = 60.0
    }
}
