package io.github.lubod.hikeahead

import java.util.stream.IntStream
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/** A place that can be seen: the direction to it (unit vector to the east and north), the tangent of its angle over the horizon. */
class Seen(
    val place: Place, val distance: Double, val east: Double, val north: Double, val slope: Double, val score: Double,
    /** Only the sky is behind it. */
    val onSkyline: Boolean,
)

/**
 * What a person standing at a point sees around: the outlines of the ridges and the places no terrain hides.
 * All angles over the horizon are kept as tangents, so a point of an outline is the vector (sin azimuth, cos azimuth, tangent).
 */
class Panorama(
    val e: Double, val n: Double, val ground: Double,
    /** The pieces of the outlines between the columns c and c + 1 are first[c] until first[c + 1]. */
    val first: IntArray, val left: FloatArray, val right: FloatArray, val distance: FloatArray,
    val skyline: FloatArray, val seen: List<Seen>,
    /** Colours of the land, SHOT_COLUMNS x SHOT_ROWS, only when asked for; 0 is the sky. */
    val picture: IntArray?,
) {
    companion object {
        const val COLUMNS = 7200
        const val EYE = 1.7
        const val NEAR = 50.0 // closer terrain is ignored, the position is not that exact
        const val SHOT_COLUMNS = 4320
        const val SHOT_ROWS = 1020
        const val SHOT_BOTTOM = -45.0 // degrees of the lowest row; the picture ends 40 degrees over the horizon
        const val SHOT_TOP = 40.0
        private const val RIDGES = 14
        private const val BEND = (1 - 0.13) / (2 * 6371000.0) // curvature of the Earth less the refraction of the air

        val sine = DoubleArray(COLUMNS + 1) { sin(it * 2 * PI / COLUMNS) }
        val cosine = DoubleArray(COLUMNS + 1) { cos(it * 2 * PI / COLUMNS) }

        /** Distances at which the terrain is looked at: every 5 m, later every 0.4 % of the distance. */
        private val steps: DoubleArray = ArrayList<Double>().apply {
            var d = NEAR
            while (d < Land.REACH) {
                add(d)
                d += max(5.0, d * 0.004)
            }
        }.toDoubleArray()

        private fun slope(height: Double, eye: Double, d: Double) = (height - eye - BEND * d * d) / d

        fun look(land: Land, places: List<Place>, e: Double, n: Double, picture: Boolean): Panorama? {
            land.prepare(e, n)
            val ground = land.height(e, n)
            if (ground.isNaN()) return null
            val eye = ground + EYE
            val tops = FloatArray(COLUMNS * RIDGES)
            val away = FloatArray(COLUMNS * RIDGES)
            val count = IntArray(COLUMNS)
            IntStream.range(0, COLUMNS).parallel().forEach { c ->
                count[c] = ridges(land, e, n, eye, sine[c], cosine[c], tops, away, c * RIDGES)
            }
            val lines = join(tops, away, count)
            val sky = FloatArray(COLUMNS) { tops[it * RIDGES + count[it] - 1] }
            // A hill of 500 m means nothing below the Tatras and a lot where nothing is higher
            val high = places.maxOf { if (it.kind == Kind.PEAK && hypot(it.e - e, it.n - n) < 40000) it.ground else 500.0 }.coerceAtMost(2500.0)
            val seen = places.parallelStream().map { see(land, e, n, eye, sky, high, it) }.toArray().filterIsInstance<Seen>().sortedByDescending { it.score }
            return Panorama(e, n, ground, lines.first, lines.left, lines.right, lines.distance, sky, seen, if (picture) shot(land, e, n, eye) else null)
        }

        /** Finds where the visible terrain ends behind an edge, from the nearest edge to the skyline; returns their number. */
        private fun ridges(land: Land, e: Double, n: Double, eye: Double, se: Double, cn: Double, tops: FloatArray, away: FloatArray, at: Int): Int {
            var top = -1e9
            var last = 0.0
            var found = 0
            for (d in steps) {
                val h = land.height(e + se * d, n + cn * d, d > Land.FINE)
                if (h.isNaN()) continue
                val s = slope(h, eye, d)
                if (s <= top) continue
                if (last > 250 && d - last > max(60.0, last * 0.07) && found < RIDGES - 1) {
                    tops[at + found] = top.toFloat()
                    away[at + found++] = last.toFloat()
                }
                top = s
                last = d
            }
            tops[at + found] = top.toFloat()
            away[at + found++] = last.toFloat()
            return found
        }

        private class Lines(val first: IntArray, val left: FloatArray, val right: FloatArray, val distance: FloatArray)

        /** Joins the edges of neighbouring columns that belong to the same ridge. */
        private fun join(tops: FloatArray, away: FloatArray, count: IntArray): Lines {
            val first = IntArray(COLUMNS + 1)
            val left = FloatArray(COLUMNS * RIDGES)
            val right = FloatArray(COLUMNS * RIDGES)
            val distance = FloatArray(COLUMNS * RIDGES)
            var size = 0
            for (c in 0 until COLUMNS) {
                first[c] = size
                val next = (c + 1) % COLUMNS
                for (i in 0 until count[c]) {
                    val a = tops[c * RIDGES + i]
                    val d = away[c * RIDGES + i]
                    var best = -1
                    var error = 1f
                    for (j in 0 until count[next]) {
                        val turn = abs(tops[next * RIDGES + j] - a) / (if (d < 2500) 0.012f else 0.0045f)
                        val jump = abs(away[next * RIDGES + j] - d) / (d * 0.18f + 60f)
                        if (turn < 1 && jump < 1 && turn + jump < error * 2) {
                            best = j
                            error = (turn + jump) / 2
                        }
                    }
                    if (best < 0) continue
                    left[size] = a
                    right[size] = tops[next * RIDGES + best]
                    distance[size++] = d
                }
            }
            first[COLUMNS] = size
            return Lines(first, left.copyOf(size), right.copyOf(size), distance.copyOf(size))
        }

        private fun see(land: Land, e: Double, n: Double, eye: Double, sky: FloatArray, high: Double, p: Place): Seen? {
            val de = p.e - e
            val dn = p.n - n
            val d = hypot(de, dn)
            if (d < 60 || d > p.kind.reach) return null
            if (p.kind == Kind.PEAK && p.alone / d < 0.010) return null // lost in the slope of a higher one
            val lift = if (p.kind == Kind.PEAK) 1.0 else 5.0
            val s = slope(p.ground + lift, eye, d)
            val end = d - max(40.0, d * 0.01)
            for (q in steps) {
                if (q > end) break
                val h = land.height(e + de / d * q, n + dn / d * q, q > Land.FINE)
                if (slope(h, eye, q) > s) return null
            }
            val c = Math.floorMod((atan2(de, dn) / (2 * PI) * COLUMNS).roundToInt(), COLUMNS)
            val onSkyline = (-1..1).all { sky[Math.floorMod(c + it, COLUMNS)] < s + 0.004 }
            val score = if (p.kind == Kind.PEAK) {
                sqrt(min(0.6, max(p.alone / d, if (onSkyline) 0.8 * free(sky, c, s) else 0.0))) * (0.25 + (p.ground / high).pow(2)) * exp(-d / 50000) * (if (p.note.isEmpty()) 1.0 else 1.5)
            } else {
                p.kind.weight * (1 - d / p.kind.reach) * 0.9
            }
            return Seen(p, d, de / d, dn / d, s, score, onSkyline)
        }

        /** The angle in radians over which a summit on the skyline is the highest to both sides. */
        private fun free(sky: FloatArray, c: Int, slope: Double): Double {
            val around = 6 // the columns of the summit itself
            for (i in around..COLUMNS / 8) {
                if (max(sky[(c + i) % COLUMNS], sky[Math.floorMod(c - i, COLUMNS)]) > slope) return i * 2 * PI / COLUMNS
            }
            return PI / 4
        }

        private val rowSlope = DoubleArray(SHOT_ROWS) { tan(Math.toRadians(SHOT_TOP - (it + 0.5) * (SHOT_TOP - SHOT_BOTTOM) / SHOT_ROWS)) }

        private fun shot(land: Land, e: Double, n: Double, eye: Double): IntArray {
            val out = IntArray(SHOT_COLUMNS * SHOT_ROWS)
            IntStream.range(0, SHOT_COLUMNS).parallel().forEach { c ->
                val se = sin((c + 0.5) * 2 * PI / SHOT_COLUMNS)
                val cn = cos((c + 0.5) * 2 * PI / SHOT_COLUMNS)
                var row = SHOT_ROWS - 1
                for (d in steps) {
                    val pe = e + se * d
                    val pn = n + cn * d
                    val h = land.height(pe, pn, d > Land.FINE)
                    if (h.isNaN()) continue
                    val s = slope(h, eye, d)
                    if (row < 0 || rowSlope[row] > s) continue
                    val color = color(land, pe, pn, h, d)
                    while (row >= 0 && rowSlope[row] <= s) out[row-- * SHOT_COLUMNS + c] = color
                }
            }
            return out
        }

        /** The land in the light of an afternoon sun, paler with the distance. */
        private fun color(land: Land, e: Double, n: Double, h: Double, d: Double): Int {
            val far = d > Land.FINE
            val r = if (far) max(15.0, d * 0.004) else 8.0
            val de = (land.height(e + r, n, far) - land.height(e - r, n, far)) / (2 * r)
            val dn = (land.height(e, n + r, far) - land.height(e, n - r, far)) / (2 * r)
            if (de.isNaN() || dn.isNaN()) return rgb(0.60, 0.70, 0.80)
            val up = 1 / sqrt(1 + de * de + dn * dn)
            val light = 0.42 + 0.75 * max(0.0, (de * 0.55 + dn * 0.50 + 0.67) * up)
            val rock = smooth(0.62, 0.95, hypot(de, dn)) * smooth(1250.0, 1750.0, h)
            val bare = smooth(1480.0, 1750.0, h)
            val high = smooth(2050.0, 2450.0, h)
            var cr = mix(mix(0.20, 0.47, bare), 0.56, max(rock, high))
            var cg = mix(mix(0.33, 0.50, bare), 0.55, max(rock, high))
            var cb = mix(mix(0.19, 0.27, bare), 0.53, max(rock, high))
            val haze = 1 - exp(-d / 32000)
            cr = mix(cr * light, 0.70, haze)
            cg = mix(cg * light, 0.79, haze)
            cb = mix(cb * light, 0.88, haze)
            return rgb(cr, cg, cb)
        }

        private fun mix(a: Double, b: Double, t: Double) = a + (b - a) * t

        private fun smooth(from: Double, to: Double, v: Double): Double {
            val t = min(1.0, max(0.0, (v - from) / (to - from)))
            return t * t * (3 - 2 * t)
        }

        private fun rgb(r: Double, g: Double, b: Double): Int =
            (0xFF shl 24) or (byte(r) shl 16) or (byte(g) shl 8) or byte(b)

        private fun byte(v: Double) = (min(1.0, max(0.0, v)) * 255).toInt()
    }
}
