package io.github.lubod.ahoypeaks

import android.content.Context
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.roundToInt

/** Numbers, directions and marks as they are written in the language of the app. */
object Words {
    const val GAP = '\u00A0'

    @Volatile var tongue: Tongue = English
        private set

    /** Takes the language of the texts that Android has chosen, so that they never mix. */
    fun use(context: Context) {
        tongue = if (context.getString(R.string.language) == Slovak.code) Slovak else English
    }

    fun metres(v: Int): String {
        val digits = abs(v).toString()
        val text = if (digits.length > 3) digits.dropLast(3) + tongue.thousands + digits.takeLast(3) else digits
        return (if (v < 0) "−" else "") + text + GAP + "m"
    }

    fun distance(d: Double): String = when {
        d < 1000 -> metres((d / 10).roundToInt() * 10)
        d < 20000 -> decimal("%.1f", d / 1000) + GAP + "km"
        else -> "${(d / 1000).roundToInt()}${GAP}km"
    }

    fun decimal(format: String, v: Double): String = String.format(Locale.ROOT, format, v).replace('.', tongue.comma)

    fun up(up: Double): String = "↑$GAP${metres((up / 10).roundToInt() * 10)}"

    fun down(down: Double): String = "↓$GAP${metres((down / 10).roundToInt() * 10)}"

    fun climb(up: Double, down: Double): String = "${up(up)}$GAP${down(down)}"

    /** "8:30" from minutes of the day. */
    fun clock(minutes: Int): String = String.format(Locale.ROOT, "%d:%02d", minutes / 60, minutes % 60)

    fun sums(s: Recorder.Sums): String = "${distance(s.metres)} · ${time(s.seconds / 60.0)} · ${climb(s.up, s.down)}"

    /** "−6 °C" */
    fun warmth(v: Double): String = v.roundToInt().let { (if (it < 0) "−" else "") + abs(it) + GAP + "°C" }

    /** A speed of the wind in steps of five, it is not known better. */
    fun tens(v: Double): Int = (v / 5).roundToInt() * 5

    fun degrees(azimuth: Double): Int = ((azimuth * 180 / PI).roundToInt() % 360 + 360) % 360

    fun side(azimuth: Double): String = tongue.sides[number(azimuth)]

    private fun number(azimuth: Double) = floor((azimuth * 180 / PI + 360 + 22.5) / 45).toInt() % 8

    /** A direction in full, for the voice. */
    fun wholeSide(azimuth: Double): String = tongue.wholeSides[number(azimuth)]

    /** The way behind a turn: "left on the blue trail". */
    fun turn(t: Turn): String = t.run?.let { tongue.ski(t, it) } ?: t.stretch?.let { tongue.ride(t, it) } ?: tongue.turn(t)

    fun arrow(t: Turn): String {
        val a = Math.toDegrees(t.angle)
        return when {
            t.last -> "⚑"
            t.run?.lift != null -> if (t.down) "⇣" else "⇡"
            t.fork -> if (a < 0) "↖" else "↗"
            // The same limits as in the words
            abs(a) < 30 -> "↑"
            abs(a) < 55 -> if (a < 0) "↖" else "↗"
            abs(a) < 130 -> if (a < 0) "←" else "→"
            abs(a) > 150 -> "↓"
            else -> if (a < 0) "↙" else "↘"
        }
    }

    fun along(color: Int): String = tongue.along[color]

    /** What a cycle route is called aloud; some have only a name, and a long one would take the whole way to the turn. */
    fun said(way: Way): String = way.ref.ifEmpty { way.name.takeIf { it.length < 32 && !it.contains("cyklo", true) } ?: "" }

    /** A distance as the voice should read it, without abbreviations. */
    fun saidDistance(d: Double): String {
        val metres = max(1, (d / 10).roundToInt()) * 10
        val tenths = (d / 100).roundToInt()
        return when {
            metres < 1000 -> tongue.metres(metres)
            d >= 20_000 || tenths % 10 == 0 -> tongue.kilometres((d / 1000).roundToInt())
            else -> tongue.kilometres(tenths / 10, tenths % 10)
        }
    }

    fun saidTime(minutes: Double): String {
        val all = if (minutes < 10) max(1, minutes.roundToInt()) else (minutes / 5).roundToInt() * 5
        return tongue.time(all / 60, all % 60)
    }

    /** Colour of a mark, numbered as in network.dat. */
    fun color(number: Int): String = tongue.colors[number]

    fun time(minutes: Double): String {
        val all = if (minutes < 10) max(1, minutes.roundToInt()) else (minutes / 5).roundToInt() * 5
        return if (all < 60) "$all${GAP}min" else "${all / 60}${GAP}h" + (if (all % 60 == 0) "" else " ${all % 60}${GAP}min")
    }
}
