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
    private val COLORS = listOf("červená", "modrá", "zelená", "žltá")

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

    /** Colour of a mark, numbered as in network.dat. */
    fun color(number: Int): String = COLORS[number]

    fun time(minutes: Double): String {
        val all = if (minutes < 10) max(1, minutes.roundToInt()) else (minutes / 5).roundToInt() * 5
        return if (all < 60) "$all${GAP}min" else "${all / 60}${GAP}h" + (if (all % 60 == 0) "" else " ${all % 60}${GAP}min")
    }
}
