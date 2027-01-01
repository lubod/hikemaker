package io.github.lubod.hikemaker

import org.json.JSONArray
import java.text.Normalizer
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

enum class Kind(val key: String, val symbol: String, val reach: Double, val weight: Double) {
    PEAK("peak", "▲", 75000.0, 1.0),
    HUT("hut", "⌂", 12000.0, 0.75),
    PASS("pass", "◡", 9000.0, 0.45),
    WATER("water", "≈", 9000.0, 0.45),
    SIGHT("sight", "◆", 8000.0, 0.4),
    START("start", "★", 8000.0, 0.35),
}

/** `ground` is the height of the terrain, `written` the one from the map, `alone` the metres to the nearest higher summit. */
class Place(val kind: Kind, val name: String, val e: Double, val n: Double, val ground: Double, val written: Int?, val alone: Double, val note: String) {
    val height: Int get() = written ?: ground.toInt()
    val plain: String by lazy { plain(name) }

    companion object {
        /** Reads places.tsv made by tools/build_places.py. */
        fun read(text: String): List<Place> {
            val kinds = Kind.entries.associateBy { it.key }
            return text.lineSequence().filter { it.isNotEmpty() }.map { line ->
                val f = line.split('\t')
                Place(
                    kinds.getValue(f[0]), f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), f[5].toIntOrNull(),
                    (f[6].toDoubleOrNull() ?: 0.0) * 1000, f[7],
                )
            }.toList()
        }

        private val MARKS = Regex("\\p{Mn}+")

        /** Lower case without accents, for searching. */
        fun plain(text: String): String = MARKS.replace(Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD), "").replace('ł', 'l')
    }
}

class Trail(val name: String, val color: String, private val e: FloatArray, private val n: FloatArray) {
    private val west = e.min()
    private val east = e.max()
    private val south = n.min()
    private val north = n.max()

    /** Distance from a point in metres, or `limit` when it is farther. */
    fun distance(pe: Double, pn: Double, limit: Double): Double {
        if (pe < west - limit || pe > east + limit || pn < south - limit || pn > north + limit) return limit
        var best = limit
        for (i in 1 until e.size) {
            val de = (e[i] - e[i - 1]).toDouble()
            val dn = (n[i] - n[i - 1]).toDouble()
            val len2 = de * de + dn * dn
            val t = if (len2 == 0.0) 0.0 else min(1.0, max(0.0, ((pe - e[i - 1]) * de + (pn - n[i - 1]) * dn) / len2))
            best = min(best, hypot(pe - e[i - 1] - t * de, pn - n[i - 1] - t * dn))
        }
        return best
    }

    companion object {
        fun read(all: JSONArray, e0: Double, n0: Double): List<Trail> =
            (0 until all.length()).map { all.getJSONObject(it) }.filter { it.getJSONArray("points").length() > 1 }.map { t ->
                val points: JSONArray = t.getJSONArray("points")
                val size = points.length()
                Trail(
                    t.getString("name"), t.getString("color"),
                    FloatArray(size) { (e0 + points.getJSONArray(it).getDouble(0)).toFloat() },
                    FloatArray(size) { (n0 - points.getJSONArray(it).getDouble(1)).toFloat() },
                )
            }

        fun nearest(trails: List<Trail>, e: Double, n: Double, limit: Double): Pair<Trail, Double>? {
            var found: Trail? = null
            var best = limit
            for (t in trails) {
                val d = t.distance(e, n, best)
                if (d < best) {
                    best = d
                    found = t
                }
            }
            return found?.let { it to best }
        }
    }
}
