package io.github.lubod.ahoypeaks

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** A mountain range as people know it; it may have more maps. */
enum class Range(val title: Int, vararg val areas: String) {
    TATRY(R.string.range_tatry, "tatry"),
    NIZKE_TATRY(R.string.range_nizke_tatry, "nizke_tatry"),
    SLOVENSKY_RAJ(R.string.range_slovensky_raj, "slovensky_raj"),
    MALE_KARPATY(R.string.range_male_karpaty, "male_karpaty", "male_karpaty_sever");

    fun of(land: Land): List<Area> = land.areas.filter { it.name in areas }

    companion object {
        /** The range of a place, or the nearest one. */
        fun at(land: Land, e: Double, n: Double): Range = entries.minBy { r -> r.of(land).minOfOrNull { it.away(e, n) } ?: Double.MAX_VALUE }
    }
}

/** A hike to a place worth seeing, or a cycle route to ride whole. Without a start it begins where the phone is. */
class Tip(val from: Place?, val to: Place, val minutes: Double, val metres: Double, val way: Way? = null)

/** Knows from where places are reached and which of them are worth a hike on a day of the year (month * 100 + day), or a ride with the bike. */
class Tips(private val maps: Maps, val day: Int, private val bike: Boolean = false, private val mountain: Boolean = false) {
    private val network = if (bike) maps.bike.network else maps.network
    private val dear = if (bike) maps.bike.dear(day, mountain) else network.dear(day)
    /** Rides begin in villages and towns, car parks high in the valleys would leave nothing of them. */
    private val starts = maps.places.filter { it.kind == Kind.START && (!bike || it.note in SETTLED || it.height < 1000) }
    private val reach by lazy { network.Reach(starts, AT_TRAIL, dear) }
    private val high = if (bike) 900.0 else HIGH.toDouble()

    fun fits(day: Int, bike: Boolean, mountain: Boolean) = day == this.day && bike == this.bike && (!bike || mountain == this.mountain)

    private fun route(from: Place, to: Place) = network.route(from.e, from.n, to.e, to.n, dear)

    /** The trailhead with the shortest walk to a place. */
    fun start(to: Place): Place? {
        val spots = network.nearest(to.e, to.n, 3000.0) ?: return null
        val (first, minutes) = reach.to(spots) ?: return null
        if (minutes > if (bike) 20.0 else TOO_NEAR) return starts[first]
        // The place is a trailhead itself, so the way begins at another one
        val others = starts.filter { hypot(it.e - to.e, it.n - to.n) > if (bike) 4000 else 700 }
        return network.Reach(others, AT_TRAIL, dear).to(spots)?.let { others[it.first] }
    }

    /** Hikes in a range, each from its nearest trailhead. */
    fun around(range: Range): List<Tip> {
        val areas = range.of(maps.land)
        return whole(high) { w -> listOf(w.line.first(), w.line.last()).all { p -> areas.any { it.away(p.e, p.n) == 0.0 } } } + choose(maps.places.filter { p -> areas.any { it.away(p.e, p.n) == 0.0 } }, reach, high) { starts[it] }
    }

    /** Hikes from where the phone is. */
    fun from(here: Place): List<Tip> {
        // Who is on the bike high up in the winter has come by a road that is cleared
        val limit = if (bike) max(high, maps.land.height(here.e, here.n) + 100) else high
        return whole(limit) { w -> w.line[0].let { hypot(it.e - here.e, it.n - here.n) } < 6000 } +
            choose(maps.places.filter { hypot(it.e - here.e, it.n - here.n) < if (bike) 25_000 else 15_000 }, network.Reach(listOf(here), 3000.0, dear), limit) { here }
    }

    /** Cycle routes that make a ride of their own. */
    private fun whole(high: Double, fits: (Way) -> Boolean): List<Tip> {
        if (!bike) return emptyList()
        val found = ArrayList<Tip>()
        val all = maps.bike.ways.filter { it.line.isNotEmpty() && it.metres in 9000.0..45_000.0 && fits(it) }
            .sortedByDescending { w -> (if (w.name.isEmpty()) 0.0 else 1.0) + (if (w.about.isEmpty()) 0.0 else 0.5) + (if (w.color == Bike.OTHER) 0.0 else 0.5) + abs((w.key.hashCode() * 31 + day * 7919) % 1000) / 500.0 }
        for (w in all.take(12)) {
            if (found.size == COUNT / 2) break
            if (found.any { it.way!!.away(w.line[0].e, w.line[0].n) < 2500 }) continue
            val from = Plan.end(maps, w, true)
            val way = maps.bike.along(w, false, from, day, mountain) ?: continue
            val bad = maps.bike.surfaces(way).let { it[Bike.ROUGH] * 0.5 + it[3] } / way.length
            if (way.minutes() > LONGEST || way.closed.keys.any { it.holds(day) } || !mountain && bad > 0.15 || winter(day) && way.high > high) continue
            found.add(Tip(from, Plan.end(maps, w, false), way.minutes(), way.length, w))
        }
        return found.sortedBy { it.minutes }
    }

    private fun worth(p: Place): Double = when (p.kind) {
        Kind.HUT -> 3.0
        Kind.WATER -> 2.0
        Kind.SIGHT -> if (p.note.isEmpty()) 0.0 else 2.0 // without a note it may also be a cave that nobody can enter
        Kind.PEAK -> min(p.alone / 1000, 2.5)
        Kind.PASS -> 1.0
        Kind.START -> 0.0
    } + (if (p.note in PLAIN) 0.0 else 2.0) + (if (maps.facts.has(p)) 1 + min(2.0, (maps.facts[p]?.parts?.sumOf { it.second.length } ?: 0) / 800.0) else 0.0) +
        // A little of chance, so that every day offers something else
        abs((p.name.hashCode() * 31 + day * 7919) % 1000) / 600.0

    /** The maps have the beginning of a river too, which is nothing to walk to. */
    private fun river(p: Place) = p.kind == Kind.WATER && maps.facts[p]?.title?.let { it.endsWith("(rieka)") || it.endsWith("(river)") } == true

    private fun choose(places: List<Place>, reach: Network.Reach, high: Double, start: (Int) -> Place): List<Tip> {
        val winter = winter(day)
        val sorted = places.filter { it.kind != Kind.START && !river(it) && (it.kind != Kind.PEAK || it.alone > 400 || maps.facts.has(it)) && !(winter && it.height > high) }
            .map { it to worth(it) }.filter { it.second > 2.5 }.sortedByDescending { it.second }
        val found = ArrayList<Tip>()
        val count = if (bike) COUNT / 2 + 1 else COUNT
        for ((p, _) in sorted) {
            if (found.size == count) break
            if (found.count { it.to.kind == p.kind } >= count / 2 || found.any { hypot(it.to.e - p.e, it.to.n - p.n) < 1500 || it.to.name == p.name }) continue
            val spot = network.nearest(p.e, p.n, AT_GOAL) ?: continue
            val (i, minutes) = reach.to(spot) ?: continue
            if (minutes !in SHORTEST..LONGEST) continue
            val from = start(i)
            val way = route(from, p) ?: continue
            if (way.closed.any { (period, metres) -> metres > 30 && period.holds(day) } || winter && (way.high > high || way.aids.isNotEmpty())) continue
            found.add(Tip(from.takeIf { it.note != MapPage.POINT }, p, way.minutes(), way.length))
        }
        return found.sortedBy { it.minutes }
    }

    companion object {
        private const val COUNT = 6
        private const val AT_TRAIL = 300.0 // metres from a village or a car park to its trail
        private const val AT_GOAL = 120.0
        private const val TOO_NEAR = 8.0 // minutes
        private const val SHORTEST = 30.0
        private const val LONGEST = 240.0
        /** Metres above sea level; higher in winter there may be avalanches. */
        const val HIGH = 1500
        private val SETTLED = setOf("Obec", "Mesto", "Časť mesta")
        private val PLAIN = setOf("", "Útulňa", "Vodná plocha", "Vyhliadka", "Zaujímavosť")

        fun winter(day: Int) = day >= 1101 || day <= 531
    }
}
