package io.github.lubod.ahoypeaks

import kotlin.math.abs
import kotlin.math.hypot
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

/** A hike to a place worth seeing. Without a start it begins where the phone is. */
class Tip(val from: Place?, val to: Place, val minutes: Double, val metres: Double)

/** Knows from where places are reached and which of them are worth a hike on a day of the year (month * 100 + day). */
class Tips(private val maps: Maps, val day: Int) {
    private val starts = maps.places.filter { it.kind == Kind.START }
    private val reach by lazy { maps.network.Reach(starts, AT_TRAIL, day) }

    /** The trailhead with the shortest walk to a place. */
    fun start(to: Place): Place? {
        val spots = maps.network.nearest(to.e, to.n, 3000.0) ?: return null
        val (first, minutes) = reach.to(spots) ?: return null
        if (minutes > TOO_NEAR) return starts[first]
        // The place is a trailhead itself, so the way begins at another one
        val others = starts.filter { hypot(it.e - to.e, it.n - to.n) > 700 }
        return maps.network.Reach(others, AT_TRAIL, day).to(spots)?.let { others[it.first] }
    }

    /** Hikes in a range, each from its nearest trailhead. */
    fun around(range: Range): List<Tip> {
        val areas = range.of(maps.land)
        return choose(maps.places.filter { p -> areas.any { it.away(p.e, p.n) == 0.0 } }, reach) { starts[it] }
    }

    /** Hikes from where the phone is. */
    fun from(here: Place): List<Tip> =
        choose(maps.places.filter { hypot(it.e - here.e, it.n - here.n) < 15_000 }, maps.network.Reach(listOf(here), 3000.0, day)) { here }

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

    private fun choose(places: List<Place>, reach: Network.Reach, start: (Int) -> Place): List<Tip> {
        val winter = winter(day)
        val sorted = places.filter { it.kind != Kind.START && !river(it) && (it.kind != Kind.PEAK || it.alone > 400 || maps.facts.has(it)) && !(winter && it.height > HIGH) }
            .map { it to worth(it) }.filter { it.second > 2.5 }.sortedByDescending { it.second }
        val found = ArrayList<Tip>()
        for ((p, _) in sorted) {
            if (found.size == COUNT) break
            if (found.count { it.to.kind == p.kind } >= COUNT / 2 || found.any { hypot(it.to.e - p.e, it.to.n - p.n) < 1500 || it.to.name == p.name }) continue
            val spot = maps.network.nearest(p.e, p.n, AT_GOAL) ?: continue
            val (i, minutes) = reach.to(spot) ?: continue
            if (minutes !in SHORTEST..LONGEST) continue
            val from = start(i)
            val way = maps.network.route(from.e, from.n, p.e, p.n, day) ?: continue
            if (way.closed.any { (period, metres) -> metres > 30 && period.holds(day) } || winter && (way.high > HIGH || way.aids.isNotEmpty())) continue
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
        private val PLAIN = setOf("", "Útulňa", "Vodná plocha", "Vyhliadka", "Zaujímavosť")

        fun winter(day: Int) = day >= 1101 || day <= 531
    }
}
