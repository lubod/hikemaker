package io.github.lubod.hikemaker

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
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
)

/** A route with the places it joins and with its turns. */
class Plan private constructor(
    val from: Place, val goals: List<Place>, val route: Route, /** Distances at which the goals are reached. */ val ends: List<Double>,
    /** Minutes that the way around closed trails takes longer. */ val around: Double, maps: Maps,
) {
    private val network = maps.network

    /** Named places on the way with both ends. */
    val stops: List<Route.Stop>
    val turns: List<Turn>

    init {
        val to = goals.last()
        val inside = route.stops(maps.places, maps.network.posts).filter { it.at > 150 && it.at < route.length - 150 && it.name != from.name && it.name != to.name }
        stops = listOf(Route.Stop(from.name, 0.0, route.h[0].toInt(), 0.0)) + inside + Route.Stop(to.name, route.length, route.h.last().toInt(), route.minutes())
        turns = turns()
    }

    private fun turns(): List<Turn> {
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
            val before = network.color(route.edgeAt(group.first().i))
            val edge = route.edgeAt(group.last().i + 1)
            val same = network.colors(edge) shr before and 1 != 0
            val others = group.flatMap { it.others }.map { Heading.wrap(it - coming) }
            val near = others.filter { abs(it) < FORK && abs(Heading.wrap(it - angle)) < 2 * FORK }
            val fork = abs(angle) < BEND && near.isNotEmpty()
            if (abs(angle) < BEND && same && !fork) continue
            // At a fork it matters on which side of the other trail the way leads
            val side = if (fork) angle - near.minBy { abs(Heading.wrap(it - angle)) } else angle
            val post = network.posts.minByOrNull { p -> route.spot(a).let { kotlin.math.hypot(p.e - it.e, p.n - it.n) } }?.takeIf { p -> route.spot(a).let { kotlin.math.hypot(p.e - it.e, p.n - it.n) } < 60 }?.name
            found.add(Turn(a, side, if (same) before else network.color(edge), fork, post))
        }
        for ((i, end) in ends.withIndex()) {
            val last = i == ends.lastIndex
            val angle = if (last) 0.0 else Heading.wrap(heading(end, min(route.length, end + LOOK)) - heading(end - min(LOOK, end), end))
            found.add(Turn(end, angle, colorAfter(end), goal = goals[i], last = last))
        }
        return found.sortedBy { it.at }
    }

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
        private const val ONE = 15.0
        private const val BEND = 30 * PI / 180
        private const val FORK = 45 * PI / 180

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

        fun write(from: Place, goals: List<Place>): String = (listOf(from) + goals).joinToString("\n") { "${it.kind.key}\t${it.name}\t${it.e}\t${it.n}\t${it.ground}\t${if (it.note == MapPage.POINT) MapPage.POINT else ""}" }

        /** The start and the goals, null when there is no route in the text. */
        fun read(text: String): List<Place>? = text.lines().mapNotNull { line ->
            val f = line.split('\t')
            val kind = Kind.entries.firstOrNull { it.key == f[0] }
            if (f.size < 6 || kind == null) null else Place(kind, f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), null, 0.0, f[5])
        }.takeIf { it.size > 1 }
    }
}
