package io.github.lubod.hikemaker

import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** A way over the land: points in the grid of the maps with heights, a planned route or a recorded hike. */
open class Line(val e: DoubleArray, val n: DoubleArray, val h: FloatArray) {
    val size: Int get() = e.size

    /** Metres walked at every point. */
    val at = DoubleArray(e.size).also { for (i in 1 until it.size) it[i] = it[i - 1] + hypot(e[i] - e[i - 1], n[i] - n[i - 1]) }
    val length: Double get() = at.last()
    val low: Float = h.min()
    val high: Float = h.max()

    class Spot(val e: Double, val n: Double, val h: Double, val at: Double)

    /** The point after `distance` metres. */
    fun spot(distance: Double): Spot {
        if (size == 1) return Spot(e[0], n[0], h[0].toDouble(), 0.0)
        val d = distance.coerceIn(0.0, length)
        val i = at.binarySearch(d).let { if (it >= 0) it else -it - 2 }.coerceIn(0, size - 2)
        val t = if (at[i + 1] > at[i]) (d - at[i]) / (at[i + 1] - at[i]) else 0.0
        return Spot(e[i] + (e[i + 1] - e[i]) * t, n[i] + (n[i + 1] - n[i]) * t, h[i] + (h[i + 1] - h[i]) * t, d)
    }

    /** Climb and descent in metres between two distances. */
    fun climb(from: Double = 0.0, to: Double = length): Pair<Double, Double> {
        val climb = Climb()
        climb.add(spot(from).h)
        for (i in 0 until size) if (at[i] > from && at[i] < to) climb.add(h[i].toDouble())
        climb.add(spot(to).h)
        return climb.up to climb.down
    }

    /** Distance along the line of its point nearest to a place, and how far the place is from it. Parts around `near`, and rather after it, are preferred. */
    fun nearest(pe: Double, pn: Double, near: Double? = null): Pair<Double, Double> {
        var best = Double.MAX_VALUE
        var found = 0.0
        var away = 0.0
        for (i in 0 until max(1, size - 1)) {
            val j = min(i + 1, size - 1)
            val t = Geo.along(pe, pn, e[i], n[i], e[j], n[j])
            val d = hypot(pe - e[i] - t * (e[j] - e[i]), pn - n[i] - t * (n[j] - n[i]))
            val s = at[i] + t * (at[j] - at[i])
            // A way there and back lies twice in the same place
            val cost = d + if (near == null) 0.0 else min(60.0, if (s < near) (near - s) * 0.15 else (s - near) * 0.05)
            if (cost < best) {
                best = cost
                found = s
                away = d
            }
        }
        return found to away
    }
}

/** Sums climbs and descents; changes smaller than SLACK metres are only errors of the heights. */
class Climb {
    var up = 0.0
        private set
    var down = 0.0
        private set
    private var last = Double.NaN

    fun add(height: Double) {
        if (last.isNaN()) last = height
        val d = height - last
        if (d > SLACK) up += d else if (d < -SLACK) down -= d else return
        last = height
    }

    private companion object {
        const val SLACK = 4.0
    }
}

object Geo {
    /** Where on the line a-b the point nearest to p lies, 0 to 1. */
    fun along(pe: Double, pn: Double, ae: Double, an: Double, be: Double, bn: Double): Double {
        val de = be - ae
        val dn = bn - an
        val size = de * de + dn * dn
        return if (size == 0.0) 0.0 else (((pe - ae) * de + (pn - an) * dn) / size).coerceIn(0.0, 1.0)
    }
}
