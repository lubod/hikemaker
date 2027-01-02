package io.github.lubod.ahoypeaks

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.min

/** A place of the route where the hiker has to choose the way, or one of the goals. The angle is in radians, positive to the right. */
class Turn(
    val at: Double, val angle: Double,
    /** Colour of the marks behind it. */
    val color: Int,
    /** Another trail leads on almost in the same direction, so it is not enough to say "straight on". */
    val fork: Boolean = false,
    /** The guidepost that stands there. */
    val post: String? = null,
    val goal: Place? = null, val last: Boolean = false,
    /** The lift or piste behind it, and whether the skier gets off a lift before it. */
    val run: Run? = null, val off: Boolean = false,
    /** The lift is taken to its lower station. */
    val down: Boolean = false,
    /** What the bike rides on behind it. */
    val stretch: Stretch? = null,
    /** The bike stays on what it has come on. */
    val stays: Boolean = false,
)

/** A route with the places it joins and with its turns. */
class Plan private constructor(
    val from: Place, val goals: List<Place>, val route: Route, /** Distances at which the goals are reached. */ val ends: List<Double>,
    /** Minutes that the way around closed trails takes longer. */ val around: Double, maps: Maps,
) {
    private val network = route.net
    val sport get() = network.sport
    /** Lifts and pistes one after another; null without skis. */
    val legs: List<Leg>? = if (sport == Sport.SKI) maps.ski.legs(route) else null
    /** Cycle routes and roads one after another; null without the bike. */
    val stretches: List<Stretch>?
    /** The cycle route that is ridden whole. */
    val whole: Way? = if (sport == Sport.BIKE) goals.firstNotNullOfOrNull { wayOf(maps, it)?.first } else null

    /** Named places on the way with both ends. */
    val stops: List<Route.Stop>
    val turns: List<Turn>

    init {
        stretches = if (sport == Sport.BIKE) maps.bike.stretches(route, whole) else null
        val to = goals.last()
        val inside = legs?.map { Route.Stop(it.run.title, it.from, route.spot(it.from).h.toInt(), route.timeAt(it.from)) }
            ?: route.stops(maps.places, if (sport == Sport.FOOT) maps.network.posts else emptyList()).filter { it.at > 150 && it.at < route.length - 150 && it.name != from.name && it.name != to.name }
        stops = listOf(Route.Stop(from.name, 0.0, route.h[0].toInt(), 0.0)) + inside + Route.Stop(to.name, route.length, route.h.last().toInt(), route.minutes())
        turns = legs?.let { skiTurns(it, maps.ski) } ?: turns(maps)
    }

    private fun turns(maps: Maps): List<Turn> {
        val found = ArrayList<Turn>()
        // Junctions a few steps apart are one
        val groups = ArrayList<ArrayList<Network.Junction>>()
        for (j in network.junctions(route)) {
            if (groups.isNotEmpty() && route.at[j.i] - route.at[groups.last().last().i] < ONE) groups.last().add(j) else groups.add(arrayListOf(j))
        }
        for ((g, group) in groups.withIndex()) {
            val a = route.at[group.first().i]
            val b = route.at[group.last().i]
            // The goals have turns of their own
            if (route.length - b < ONE || a < 3 || ends.any { it > a - 3 && it < b + 3 }) continue
            val coming = heading(a - min(LOOK, a - (groups.getOrNull(g - 1)?.let { route.at[it.last().i] } ?: 0.0)), a)
            val leaving = heading(b, b + min(LOOK, (groups.getOrNull(g + 1)?.let { route.at[it.first().i] } ?: route.length) - b))
            val angle = Heading.wrap(leaving - coming)
            if (stretches != null) {
                rideTurn(maps.bike, group, a, b, coming, angle)?.let(found::add)
                continue
            }
            val before = network.color(route.edgeAt(group.first().i))
            val edge = route.edgeAt(group.last().i + 1)
            val same = network.colors(edge) shr before and 1 != 0
            val others = group.flatMap { it.others }.map { Heading.wrap(it - coming) }
            val near = others.filter { abs(it) < FORK && abs(Heading.wrap(it - angle)) < 2 * FORK }
            val fork = abs(angle) < BEND && near.isNotEmpty()
            if (abs(angle) < BEND && same && !fork) continue
            // At a fork it matters on which side of the other trail the way leads
            val side = if (fork) angle - near.minBy { abs(Heading.wrap(it - angle)) } else angle
            val post = network.posts.minByOrNull { p -> route.spot(a).let { hypot(p.e - it.e, p.n - it.n) } }?.takeIf { p -> route.spot(a).let { hypot(p.e - it.e, p.n - it.n) } < 60 }?.name
            found.add(Turn(a, side, if (same) before else network.color(edge), fork, post))
        }
        for ((i, end) in ends.withIndex()) {
            val last = i == ends.lastIndex
            val angle = if (last) 0.0 else Heading.wrap(heading(end, min(route.length, end + LOOK)) - heading(end - min(LOOK, end), end))
            found.add(Turn(end, angle, colorAfter(end), goal = goals[i], last = last, stretch = stretches?.let { stretch(end) }, stays = stretches != null && stretch(end) === stretch((end - 5).coerceAtLeast(0.0))))
        }
        return found.sortedBy { it.at }
    }

    /** What the bike rides on behind a distance. */
    fun stretch(at: Double): Stretch = stretches!!.let { all -> all.firstOrNull { it.to > at + 1 } ?: all.last() }

    /** Roads meet often, so only what a cyclist could miss is told: bends where others lead on, forks with a road that is as good, and the ends of cycle routes. */
    private fun rideTurn(bike: Bike, group: List<Network.Junction>, a: Double, b: Double, coming: Double, angle: Double): Turn? {
        val edge = route.edgeAt(group.last().i + 1)
        val next = stretch(b)
        val before = stretch((a - 5).coerceAtLeast(0.0))
        val changed = next !== before
        val others = group.flatMap { j -> j.edges.map { rank(bike, it) to Heading.wrap(network.azimuth(it, j.node) - coming) } }
        // Nobody thinks of another way when theirs goes on the straightest of all
        if (!changed && abs(angle) < WIND - 10 * PI / 180 && others.none { (rank, way) -> rank >= rank(bike, edge) - 1 && abs(way) < abs(angle) + BEND }) return null
        // On a better way than all the others people stay by themselves, also where it bends
        val equal = others.filter { it.first >= rank(bike, edge) }.map { it.second }
        val near = equal.filter { abs(it) < FORK && abs(Heading.wrap(it - angle)) < 2 * FORK }
        if (abs(angle) < BEND) {
            val better = near.filter { abs(it) < abs(angle) + 10 * PI / 180 }
            if (better.isNotEmpty()) return Turn(a, angle - better.minBy { abs(Heading.wrap(it - angle)) }, 0, fork = true, stretch = next, stays = !changed)
            return if (changed && (next.way != null || before.way != null)) Turn(a, angle, 0, stretch = next) else null
        }
        return if (!changed && equal.isEmpty() && abs(angle) < WIND) null else Turn(a, angle, 0, stretch = next, stays = !changed)
    }

    /** How much a way draws people on. */
    private fun rank(bike: Bike, edge: Int): Int = when (bike.kind(edge)) {
        Bike.ROAD -> 4 + Bike.traffic(network, edge)
        Bike.CYCLEWAY -> 4
        Bike.TRACK -> 3 - Bike.level(network, edge).coerceAtMost(2)
        else -> 0
    }

    /** On skis everything that changes has to be told: where to get on a lift, where off and which piste is the next one. */
    private fun skiTurns(legs: List<Leg>, ski: Ski): List<Turn> {
        val found = ArrayList<Turn>()
        fun angle(at: Double) = Heading.wrap(heading(at + 5, min(route.length, at + WIDE)) - heading(at - min(WIDE, at), at - 1))
        for ((i, leg) in legs.withIndex()) {
            if (leg.from > 3) found.add(Turn(leg.from, angle(leg.from), leg.run.color, run = leg.run, off = i > 0 && legs[i - 1].run.lift != null, down = leg.down))
        }
        // Where another piste leaves at a small angle, the skier has to know that theirs goes on
        for (j in network.junctions(route)) {
            val at = route.at[j.i]
            val run = legs.lastOrNull { it.from <= at }?.run ?: continue
            if (run.lift != null || at < WIDE || found.any { abs(it.at - at) < 2 * WIDE } || ends.any { abs(it - at) < 2 * WIDE }) continue
            val way = heading(at, at + WIDE)
            val near = j.edges.filter { k -> ski.runs[k]?.let { it !== run && it.lift == null && it.name.isNotEmpty() } == true }.map { k -> Heading.wrap(way - network.azimuth(k, j.node)) }.filter { abs(it) in 0.15..FORK }
            if (near.isNotEmpty()) found.add(Turn(at, near.minBy { abs(it) }, run.color, fork = true, run = run))
        }
        for ((i, end) in ends.withIndex()) {
            val last = i == ends.lastIndex
            val leg = legs.firstOrNull { it.from > end - WIDE } ?: legs.lastOrNull()
            found.removeAll { abs(it.at - end) < WIDE }
            found.add(Turn(end, if (last) 0.0 else angle(end), leg?.run?.color ?: Ski.WALK, goal = goals[i], last = last, run = leg?.run, off = legs.lastOrNull { it.from < end - WIDE }?.run?.lift != null, down = leg?.down == true))
        }
        return found.sortedBy { it.at }
    }

    /** Metres on pistes and how much lower they lead. */
    val down: Pair<Double, Double> get() = (legs ?: emptyList()).filter { it.run.lift == null }.let { all -> all.sumOf { it.to - it.from } to all.sumOf { route.climb(it.from, it.to).second } }

    /** Colour of the marks behind a distance. */
    fun colorAfter(distance: Double): Int = network.color(route.edgeAt(route.after(distance)))

    /** Azimuth of the way between two distances. */
    fun heading(a: Double, b: Double): Double {
        val p = route.spot(a)
        val q = route.spot(b)
        return atan2(q.e - p.e, q.n - p.n)
    }

    companion object {
        private const val LOOK = 25.0 // metres on which a direction is measured
        private const val WIDE = 40.0 // the same on a piste
        private const val ONE = 15.0
        private const val BEND = 30 * PI / 180
        private const val FORK = 45 * PI / 180
        private const val WIND = 60 * PI / 180
        private const val ALONG = "along "
        private const val BACK = "back along "

        /** The quickest way over all the goals on a day of the year; null when marked trails do not lead there. */
        fun make(maps: Maps, from: Place, goals: List<Place>, day: Int): Plan? {
            var whole: Route? = null
            val ends = ArrayList<Double>()
            var around = 0.0
            var last = from
            for (goal in goals) {
                val leg = maps.network.route(last.e, last.n, goal.e, goal.n, day) ?: return null
                maps.network.route(last.e, last.n, goal.e, goal.n)?.let { around += leg.minutes() - it.minutes() }
                whole = whole?.plus(leg) ?: leg
                ends.add(whole.length)
                last = goal
            }
            return Plan(from, goals, whole ?: return null, ends, around, maps)
        }

        /** Over lifts and pistes that the skier wants and that are not closed today; null when they do not lead there. */
        fun ski(maps: Maps, from: Place, goals: List<Place>, slopes: Slopes, hardest: Int = slopes.hardest): Plan? {
            val ski = maps.ski
            val dear = slopes.dear(ski, hardest)
            var whole: Route? = null
            val ends = ArrayList<Double>()
            var last = from
            for (goal in goals) {
                // From the upper end of a piste to its lower one the way is that piste
                val run = ski.all.firstOrNull { r -> r.lift == null && r.top.let { hypot(it.e - last.e, it.n - last.n) } < 5 && r.bottom.let { hypot(it.e - goal.e, it.n - goal.n) } < 5 }
                if (run != null && run.edges.all { dear[it] >= Network.CLOSED_TODAY }) return null // another way there would not be that piste
                val leg = ski.network.skiRoute(last.e, last.n, goal.e, goal.n, if (run == null) dear else FloatArray(dear.size) { if (ski.runs[it] === run) dear[it] else dear[it] * 10 }, last === from) ?: return null
                whole = whole?.plus(leg) ?: leg
                ends.add(whole.length)
                last = goal
            }
            return Plan(from, goals, whole ?: return null, ends, 0.0, maps)
        }

        /** With the bike on a day of the year; null when it may not go there. */
        fun bike(maps: Maps, from: Place, goals: List<Place>, day: Int, mountain: Boolean): Plan? {
            var whole: Route? = null
            val ends = ArrayList<Double>()
            var last = from
            for (goal in goals) {
                val leg = wayOf(maps, goal)?.let { (way, back) -> maps.bike.along(way, back, last, day, mountain) } ?: maps.bike.route(last, goal, day, mountain) ?: return null
                whole = whole?.plus(leg) ?: leg
                ends.add(whole.length)
                last = goal
            }
            return Plan(from, goals, whole ?: return null, ends, 0.0, maps)
        }

        /** An end of a cycle route: as a goal it means to ride along the route and not the shortest way. */
        fun end(maps: Maps, way: Way, back: Boolean): Place {
            val p = if (back) way.line.first() else way.line.last()
            val name = maps.places.filter { it.kind == Kind.START && hypot(it.e - p.e, it.n - p.n) < 2500 }.minByOrNull { hypot(it.e - p.e, it.n - p.n) }?.name ?: maps.near(p.e, p.n, 3000.0)?.first?.name ?: way.title
            return Place(Kind.START, name, p.e, p.n, 0.0, null, 0.0, (if (back) BACK else ALONG) + way.key)
        }

        /** The cycle route that a goal stands for, and whether it is ridden back. */
        fun wayOf(maps: Maps, goal: Place): Pair<Way, Boolean>? {
            val back = goal.note.startsWith(BACK)
            if (!back && !goal.note.startsWith(ALONG)) return null
            val key = goal.note.removePrefix(if (back) BACK else ALONG)
            return maps.bike.ways.firstOrNull { it.key == key && it.line.isNotEmpty() }?.let { it to back }
        }

        fun write(from: Place, goals: List<Place>): String = (listOf(from) + goals).joinToString("\n") { "${it.kind.key}\t${it.name}\t${it.e}\t${it.n}\t${it.ground}\t${if (it.note == MapPage.POINT || it.note.startsWith(ALONG) || it.note.startsWith(BACK)) it.note else ""}" }

        /** The start and the goals, null when there is no route in the text. */
        fun read(text: String): List<Place>? = text.lines().mapNotNull { line ->
            val f = line.split('\t')
            val kind = Kind.entries.firstOrNull { it.key == f[0] }
            if (f.size < 6 || kind == null) null else Place(kind, f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), null, 0.0, f[5])
        }.takeIf { it.size > 1 }
    }
}
