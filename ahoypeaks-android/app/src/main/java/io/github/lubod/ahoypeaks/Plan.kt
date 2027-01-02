package io.github.lubod.ahoypeaks

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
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
    /** The way from a file that is followed. */
    val track: Track? = goals.firstNotNullOfOrNull { fileOf(maps, it)?.track }
    val backwards: Boolean = goals.firstNotNullOfOrNull { fileOf(maps, it)?.back } ?: false
    /** Cycle routes and roads one after another, or marked trails and other ways of a track; null on a hike over marked trails only. */
    val stretches: List<Stretch>?
    /** The cycle route that is ridden whole. */
    val whole: Way? = if (sport == Sport.BIKE) goals.firstNotNullOfOrNull { wayOf(maps, it)?.first } else null

    /** Named places on the way with both ends. */
    val stops: List<Route.Stop>
    val turns: List<Turn>

    init {
        stretches = if (sport == Sport.BIKE) maps.bike.stretches(route, whole) else if (track != null) walks() else null
        val to = goals.last()
        val inside = legs?.map { Route.Stop(it.run.title, it.from, route.spot(it.from).h.toInt(), route.timeAt(it.from)) }
            ?: route.stops(maps.places + (track?.marks ?: emptyList()), if (sport == Sport.FOOT) maps.network.posts else emptyList()).filter { it.at > 150 && it.at < route.length - 150 && it.name != from.name && it.name != to.name }
        stops = listOf(Route.Stop(from.name, 0.0, route.h[0].toInt(), 0.0)) + inside + Route.Stop(to.name, route.length, route.h.last().toInt(), route.minutes())
        turns = legs?.let { skiTurns(it, maps.ski) } ?: if (track != null) trackTurns(Trace(maps, network)) else turns(maps)
    }

    /** What a hike along a track leads on: trails by the colour of their marks, other ways by their kind. */
    private fun walks(): List<Stretch> {
        // Some trails have more colours; the one to follow is the one that stays the longest
        fun marks(i: Int) = route.edgeAt(i).let { if (it < 0) 0 else network.colors(it) or (1 shl network.color(it)) }
        val lasts = Array(4) { IntArray(route.size + 1) }
        for (c in lasts.indices) for (i in route.size - 1 downTo 1) lasts[c][i] = if (marks(i) shr c and 1 != 0) lasts[c][i + 1] + 1 else 0
        val found = ArrayList<Stretch>()
        var color = -1
        for (i in 1 until route.size) {
            val k = route.edgeAt(i)
            if (color < 0 || lasts[color][i] == 0) color = lasts.indices.maxBy { lasts[it][i] }.let { if (lasts[it][i] > 0) it else -1 }
            Stretch.add(Stretch(null, if (k < 0) -1 - k else Bike.PATH, route.at[i - 1], route.at[i], color), found)
        }
        return Stretch.join(found)
    }

    /**
     * A track knows no junctions, so they are looked for in the map: where another way leaves it, a person could go wrong.
     * Ways that are worth less than the one they are on do not lead anybody away.
     */
    private fun trackTurns(trace: Trace): List<Turn> {
        val found = ArrayList<Turn>()
        val groups = ArrayList<ArrayList<Trace.Exit>>()
        for (x in trace.exits(route)) {
            if (groups.isNotEmpty() && x.at - groups.last().last().at < ONE && x.at - groups.last().first().at < 2 * ONE) groups.last().add(x) else groups.add(arrayListOf(x))
        }
        for (group in groups) {
            val a = group.first().at
            val b = group.last().at
            if (a < ONE || route.length - b < ONE || ends.any { it > a - ONE && it < b + ONE }) continue
            // A track cuts corners, so the directions are those a little before the junction and behind it
            val coming = heading(max(0.0, a - CUT - LOOK), max(1.0, a - CUT))
            val angle = Heading.wrap(heading(min(route.length - 1, b + CUT), min(route.length, b + CUT + LOOK)) - coming)
            val before = stretch((a - 2 * CUT).coerceAtLeast(0.0))
            val after = stretch((b + 2 * CUT).coerceAtMost(route.length - 2))
            val changed = !before.goesOn(after)
            val ours = worth(after)
            // What leads in the same direction is the same way, drawn by somebody else
            val others = group.map { Heading.wrap(it.azimuth - coming) to worth(it) }.filter { (o, worth) -> abs(o) < BEHIND && abs(Heading.wrap(o - angle)) > SAME && worth >= ours - 1 }
            if (others.isEmpty()) continue
            if (abs(angle) < BEND) {
                val near = others.filter { (o, worth) -> worth >= ours && abs(o) < FORK }.minByOrNull { abs(Heading.wrap(it.first - angle)) }
                if (near != null) found.add(turn(a, angle - near.first, after, true, !changed)) else if (changed) found.add(turn(a, angle, after, false, false))
            } else if (abs(angle) > FORK || others.any { abs(it.first) < abs(angle) + BEND }) found.add(turn(a, angle, after, false, !changed))
        }
        // Two junctions next to each other with the same turn between them
        for (i in found.size - 1 downTo 1) if (found[i].at - found[i - 1].at < 2 * ONE && found[i].angle * found[i - 1].angle > 0 && abs(found[i].angle) > BEND && abs(found[i - 1].angle) > BEND) found.removeAt(i)
        return (found + goals()).sortedBy { it.at }
    }

    private fun turn(at: Double, angle: Double, next: Stretch, fork: Boolean, stays: Boolean): Turn {
        val post = if (sport != Sport.FOOT) null else route.spot(at).let { p -> network.posts.minByOrNull { hypot(it.e - p.e, it.n - p.n) }?.takeIf { hypot(it.e - p.e, it.n - p.n) < 60 }?.name }
        return if (next.color >= 0) Turn(at, angle, next.color, fork, post) else Turn(at, angle, 0, fork, post, stretch = next, stays = stays)
    }

    /** How much a way draws people on: a road more than a path, and on foot marks more than none. */
    private fun worth(s: Stretch): Int = (if (s.color >= 0) 2 else 0) + when (s.kind) { Bike.ROAD, Bike.CYCLEWAY -> 3; Bike.TRACK -> 2; Bike.PATH -> 1; else -> 0 }
    private fun worth(x: Trace.Exit): Int = (if (x.marked) 2 else 0) + when (x.kind) { MapLines.ROAD, MapLines.MINOR -> 3; MapLines.TRACK -> 2; else -> 1 }

    /** The goals have turns of their own. */
    private fun goals(): List<Turn> = ends.mapIndexed { i, end ->
        val last = i == ends.lastIndex
        val angle = if (last) 0.0 else Heading.wrap(heading(end, min(route.length, end + LOOK)) - heading(end - min(LOOK, end), end))
        val next = stretches?.let { stretch(end) }?.takeIf { it.color < 0 }
        Turn(end, angle, max(0, colorAfter(end)), goal = goals[i], last = last, stretch = next, stays = next != null && stretch(end) === stretch((end - 5).coerceAtLeast(0.0)))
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
        return (found + goals()).sortedBy { it.at }
    }

    /** The goals that are still ahead after `done` metres. */
    fun left(done: Double): List<Place> = goals.indices.filter { ends[it] > done + 40 }.ifEmpty { listOf(goals.lastIndex) }.map { i ->
        if (track == null || !isFile(goals[i])) goals[i] else since(goals[i], (track.length - (ends[i] - done)).coerceIn(goals[i].note.substringAfterLast(' ').toDoubleOrNull() ?: 0.0, track.length))
    }

    /** Metres of a track on marked trails or on ways where a bike may ride. */
    val known: Double get() = route.metres { route.edgeAt(it) >= 0 }

    /** What the way leads on behind a distance. */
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

    /** Colour of the marks behind a distance, -1 where a track has none. */
    fun colorAfter(distance: Double): Int = route.edgeAt(route.after(distance)).let { if (it < 0) -1 else network.color(it) }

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
        private const val NEAR = 150.0 // metres from a track, farther the map looks for a way to it
        private const val CUT = 10.0
        private const val TWICE = 25.0 // metres between the way there and the way back
        private const val SAME = 25 * PI / 180
        private const val BEHIND = 140 * PI / 180
        private const val ALONG = "along "
        private const val BACK = "back along "
        private const val FILE = "file "
        private const val FILE_BACK = "back file "

        /** The quickest way over all the goals on a day of the year; null when marked trails do not lead there. */
        fun make(maps: Maps, from: Place, goals: List<Place>, day: Int): Plan? {
            var whole: Route? = null
            val ends = ArrayList<Double>()
            var around = 0.0
            var last = from
            for (goal in goals) {
                val file = fileOf(maps, goal)
                if (file == null && isFile(goal)) return null
                val leg = (if (file != null) file.route(maps, maps.network, last) { e, n -> maps.network.route(last.e, last.n, e, n, day) } else maps.network.route(last.e, last.n, goal.e, goal.n, day)) ?: return null
                if (file == null) maps.network.route(last.e, last.n, goal.e, goal.n)?.let { around += leg.minutes() - it.minutes() }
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
                val file = fileOf(maps, goal)
                if (file == null && isFile(goal)) return null
                val net = maps.bike.network
                val leg = (if (file != null) file.route(maps, net, last) { e, n -> net.route(last.e, last.n, e, n, maps.bike.dear(day, mountain)) }
                else wayOf(maps, goal)?.let { (way, back) -> maps.bike.along(way, back, last, day, mountain) } ?: maps.bike.route(last, goal, day, mountain)) ?: return null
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

        /** An end of a way from a file: as a goal it means to go along that way, from a distance on it. */
        fun end(maps: Maps, track: Track, back: Boolean, from: Double = 0.0): Place {
            val i = if (back) 0 else track.e.size - 1
            val name = maps.near(track.e[i], track.n[i], 1500.0)?.first?.name ?: track.name
            return Place(Kind.START, name, track.e[i], track.n[i], 0.0, null, 0.0, "${if (back) FILE_BACK else FILE}${track.id} ${from.toInt()}")
        }

        private fun isFile(p: Place) = p.note.startsWith(FILE) || p.note.startsWith(FILE_BACK)

        /** What a goal made of a file means. */
        class Along(val track: Track, val back: Boolean, private val from: Double) {
            /** From the place of the track that is the nearest to `last`, and a way there when it is not near. */
            fun route(maps: Maps, net: Network, last: Place, there: (Double, Double) -> Route?): Route? {
                val order = if (back) track.e.indices.reversed() else track.e.indices
                val line = Line(order.map { track.e[it] }.toDoubleArray(), order.map { track.n[it] }.toDoubleArray(), FloatArray(track.e.size))
                // From the end there would be nothing left
                val at = first(line, last.e, last.n).let { if (line.length - it < 30) min(from, line.length - 30).coerceAtLeast(0.0) else it }
                val away = line.spot(at).let { hypot(it.e - last.e, it.n - last.n) }
                val rest = Trace(maps, net).route(track, at, back, away)
                if (away < NEAR) return rest
                return there(rest.e[0], rest.n[0])?.takeIf { it.after < NEAR }?.plus(rest) ?: rest
            }

            /** Where the track passes the nearest to a point. When it comes back by the same way, it is the first time. */
            private fun first(line: Line, e: Double, n: Double): Double {
                var best = Double.MAX_VALUE
                var found = from
                for (round in 0..1) for (i in 0 until line.size - 1) {
                    val t = Geo.along(e, n, line.e[i], line.n[i], line.e[i + 1], line.n[i + 1])
                    val s = (line.at[i] + t * (line.at[i + 1] - line.at[i])).coerceAtLeast(from)
                    if (line.at[i + 1] < from) continue
                    val d = line.spot(s).let { hypot(it.e - e, it.n - n) }
                    if (round == 0) best = min(best, d) else if (d <= best + 1) return s else if (d <= best + TWICE) {
                        // The best place of this pass, not where it begins to be near
                        var last = d
                        found = s
                        for (k in i + 1 until line.size) {
                            val next = hypot(line.e[k] - e, line.n[k] - n)
                            if (next > best + TWICE) break
                            if (next < last) {
                                last = next
                                found = line.at[k]
                            }
                        }
                        return found
                    }
                }
                return found
            }
        }

        /** The same goal when a part of the track is behind: `at` metres from its beginning. */
        private fun since(goal: Place, at: Double) = Place(goal.kind, goal.name, goal.e, goal.n, goal.ground, null, 0.0, "${goal.note.substringBeforeLast(' ')} ${at.toInt()}")

        /** The way from a file that a goal stands for; null also when somebody has deleted it. */
        fun fileOf(maps: Maps, goal: Place): Along? {
            val back = goal.note.startsWith(FILE_BACK)
            if (!back && !goal.note.startsWith(FILE)) return null
            val (id, from) = goal.note.removePrefix(if (back) FILE_BACK else FILE).split(' ').takeIf { it.size == 2 } ?: return null
            return maps.tracks?.get(id)?.let { Along(it, back, from.toDoubleOrNull() ?: 0.0) }
        }

        /** Whether the goal is more than its place. */
        fun special(p: Place) = p.note == MapPage.POINT || listOf(ALONG, BACK).any { p.note.startsWith(it) } || isFile(p)

        fun write(from: Place, goals: List<Place>): String = (listOf(from) + goals).joinToString("\n") { "${it.kind.key}\t${it.name}\t${it.e}\t${it.n}\t${it.ground}\t${if (special(it)) it.note else ""}" }

        /** The start and the goals, null when there is no route in the text. */
        fun read(text: String): List<Place>? = text.lines().mapNotNull { line ->
            val f = line.split('\t')
            val kind = Kind.entries.firstOrNull { it.key == f[0] }
            if (f.size < 6 || kind == null) null else Place(kind, f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), null, 0.0, f[5])
        }.takeIf { it.size > 1 }
    }
}
