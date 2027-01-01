package io.github.lubod.hikemaker

import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.roundToInt

/** Numbers and directions as they are written in Slovak. */
object Words {
    private const val GAP = '\u00A0'
    private val SIDES = listOf("S", "SV", "V", "JV", "J", "JZ", "Z", "SZ")
    private val WHOLE_SIDES = listOf("sever", "severovýchod", "východ", "juhovýchod", "juh", "juhozápad", "západ", "severozápad")
    private val COLORS = listOf("červená", "modrá", "zelená", "žltá")
    private val ALONG = listOf("červenej", "modrej", "zelenej", "žltej")

    fun metres(v: Int): String {
        val digits = abs(v).toString()
        val text = if (digits.length > 3) digits.dropLast(3) + GAP + digits.takeLast(3) else digits
        return (if (v < 0) "−" else "") + text + GAP + "m"
    }

    fun distance(d: Double): String = when {
        d < 1000 -> metres((d / 10).roundToInt() * 10)
        d < 20000 -> String.format(Locale.ROOT, "%.1f", d / 1000).replace('.', ',') + GAP + "km"
        else -> "${(d / 1000).roundToInt()}${GAP}km"
    }

    fun climb(up: Double, down: Double): String = "↑$GAP${metres((up / 10).roundToInt() * 10)}$GAP↓$GAP${metres((down / 10).roundToInt() * 10)}"

    fun sums(s: Recorder.Sums): String = "${distance(s.metres)} · ${time(s.seconds / 60.0)} · ${climb(s.up, s.down)}"

    fun degrees(azimuth: Double): Int = ((azimuth * 180 / PI).roundToInt() % 360 + 360) % 360

    fun side(azimuth: Double): String = SIDES[floor((azimuth * 180 / PI + 360 + 22.5) / 45).toInt() % 8]

    /** A direction in full, for the voice. */
    fun wholeSide(azimuth: Double): String = WHOLE_SIDES[SIDES.indexOf(side(azimuth))]

    /** The way behind a turn: "vľavo po modrej". */
    fun turn(t: Turn): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "vľavo" else "vpravo"
        val along = "po ${ALONG[t.color]}"
        return when {
            t.fork -> "drž sa $side, $along"
            abs(a) < 30 -> "rovno $along"
            abs(a) < 55 -> "mierne $side $along"
            abs(a) < 130 -> "$side $along"
            t.goal != null && abs(a) > 150 -> "späť $along"
            else -> "ostro $side $along"
        }
    }

    fun arrow(t: Turn): String {
        val a = Math.toDegrees(t.angle)
        return when {
            t.last -> "⚑"
            t.fork -> if (a < 0) "↖" else "↗"
            // The same limits as in the words
            abs(a) < 30 -> "↑"
            abs(a) < 55 -> if (a < 0) "↖" else "↗"
            abs(a) < 130 -> if (a < 0) "←" else "→"
            abs(a) > 150 -> "↓"
            else -> if (a < 0) "↙" else "↘"
        }
    }

    fun along(color: Int): String = ALONG[color]

    private fun count(n: Int, one: String, few: String, many: String) = "$n " + if (n == 1) one else if (n in 2..4) few else many

    /** A distance as the voice should read it, without abbreviations. */
    fun saidDistance(d: Double): String {
        val metres = max(1, (d / 10).roundToInt()) * 10
        val tenths = (d / 100).roundToInt()
        return when {
            metres < 1000 -> "$metres metrov"
            d >= 20_000 || tenths % 10 == 0 -> count((d / 1000).roundToInt(), "kilometer", "kilometre", "kilometrov")
            else -> "${tenths / 10},${tenths % 10} kilometra"
        }
    }

    fun saidTime(minutes: Double): String {
        val all = if (minutes < 10) max(1, minutes.roundToInt()) else (minutes / 5).roundToInt() * 5
        return listOfNotNull(
            if (all >= 60) count(all / 60, "hodinu", "hodiny", "hodín") else null,
            if (all % 60 > 0) count(all % 60, "minútu", "minúty", "minút") else null,
        ).joinToString(" a ")
    }

    /** Colour of a mark, numbered as in network.dat. */
    fun color(number: Int): String = COLORS[number]

    fun time(minutes: Double): String {
        val all = if (minutes < 10) max(1, minutes.roundToInt()) else (minutes / 5).roundToInt() * 5
        return if (all < 60) "$all${GAP}min" else "${all / 60}${GAP}h" + (if (all % 60 == 0) "" else " ${all % 60}${GAP}min")
    }
}
