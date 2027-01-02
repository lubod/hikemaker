package io.github.lubod.ahoypeaks

import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.hypot

/** A recorded point in the grid of the maps; time in milliseconds. */
class Step(val e: Double, val n: Double, val h: Double, val time: Long)

/** Puts a hike together from positions. They come from the service on one thread and are read from another. */
class Recorder(private val fastest: Double, private val heightAt: (e: Double, n: Double) -> Double) {
    constructor(heightAt: (e: Double, n: Double) -> Double) : this(FASTEST, heightAt)

    private val steps = ArrayList<Step>()
    private var climb = Climb()
    private var moving = 0L // milliseconds
    private var metres = 0.0

    // The smoothed position, how sure it is (in square metres) and when it was
    private var nowE = 0.0
    private var nowN = 0.0
    private var doubt = 0.0
    private var nowTime = 0L

    // The last refused position and how many before it agreed with each other
    private var refused: Step? = null
    private var agreed = 0

    class Sums(val metres: Double, val up: Double, val down: Double, val start: Long, val seconds: Long, val moving: Long, val points: Int)

    @Synchronized
    fun sums() = Sums(metres, climb.up, climb.down, steps.firstOrNull()?.time ?: 0, if (steps.isEmpty()) 0 else (steps.last().time - steps[0].time) / 1000, moving / 1000, steps.size)

    @Synchronized
    fun steps(): List<Step> = steps.toList()

    /**
     * Takes a position with its accuracy in metres and the speed in metres per second; returns the point when it was kept.
     * The errors of the satellites would walk kilometres during a rest, so the slower the phone moves, the more the position is
     * averaged with the earlier ones (a simple Kalman filter). Impossible jumps are left out, but when the first position was
     * the wrong one, the recording starts again from the right ones.
     */
    @Synchronized
    fun add(e: Double, n: Double, altitude: Double, accuracy: Double, time: Long, speed: Double = WALK): Step? {
        if (accuracy > WORST) return null
        if (steps.size == 1) startAgain(e, n, time)
        val last = steps.lastOrNull()
        val error = maxOf(accuracy, 3.0).let { it * it }
        if (last == null) {
            nowE = e
            nowN = n
            doubt = error
            nowTime = time
        } else {
            val seconds = (time - nowTime) / 1000.0
            val off = hypot(e - nowE, n - nowN)
            if (jump(off, time - nowTime)) return null
            doubt += (speed * seconds).let { it * it } + seconds / 2
            // So far away is no error: the phone moves although it tells no speed
            doubt += maxOf(0.0, off * off - 9 * error)
            val trust = doubt / (doubt + error)
            nowE += (e - nowE) * trust
            nowN += (n - nowN) * trust
            doubt *= 1 - trust
            nowTime = time
            if (hypot(nowE - last.e, nowN - last.n) < maxOf(5.0, accuracy * 0.7)) return null
        }
        return Step(nowE, nowN, heightAt(nowE, nowN).takeIf { !it.isNaN() } ?: altitude, time).also(::put)
    }

    private fun jump(metres: Double, milliseconds: Long) = milliseconds <= 0 || metres / milliseconds * 1000 > fastest

    /** Forgets the only point when several positions refused because of it agree with each other. */
    private fun startAgain(e: Double, n: Double, time: Long) {
        val before = refused
        refused = if (jump(hypot(e - nowE, n - nowN), time - nowTime)) Step(e, n, 0.0, time) else null
        agreed = if (refused != null && before != null && !jump(hypot(e - before.e, n - before.n), time - before.time)) agreed + 1 else 0
        if (agreed < AGREED) return
        steps.clear()
        climb = Climb()
        refused = null
        agreed = 0
    }

    /** A point that was recorded earlier. */
    @Synchronized
    fun keep(s: Step) {
        nowE = s.e
        nowN = s.n
        doubt = 100.0
        nowTime = s.time
        put(s)
    }

    private fun put(s: Step) {
        steps.lastOrNull()?.let {
            val d = hypot(s.e - it.e, s.n - it.n)
            val time = s.time - it.time
            metres += d
            if (time < 30_000 || d / time * 1000 > 0.4) moving += time
        }
        climb.add(s.h)
        steps.add(s)
    }

    companion object {
        private const val WORST = 35.0 // metres of accuracy
        private const val FASTEST = 15.0 // metres per second
        const val RIDING = 25.0
        const val SKIING = 40.0
        private const val WALK = 1.2
        private const val AGREED = 4
    }
}

/** Recorded hikes as files in the app: a line of sums, then one point on each line. */
class Hikes(private val folder: File) {
    class Saved(val file: File, val name: String, val start: Long, val seconds: Long, val moving: Long, val metres: Double, val up: Double, val down: Double, val sport: Sport) {
        /** Most of the climb was on lifts. */
        val ski get() = sport == Sport.SKI
    }

    /** The hike that is being recorded; it is written point by point, so that nothing is lost when the phone goes off. */
    val current = File(folder, "current.tsv")

    init {
        folder.mkdirs()
    }

    /** The first point starts the file again: the one before it was wrong. */
    fun append(s: Step, first: Boolean = false) = if (first) current.writeText(line(s)) else current.appendText(line(s))

    private fun line(s: Step) = String.format(Locale.ROOT, "%.2f\t%.2f\t%.1f\t%d\n", s.e, s.n, s.h, s.time)

    /** Fills in the points that were recorded before the app was stopped. */
    fun resume(recorder: Recorder) {
        if (current.exists()) steps(current).forEach(recorder::keep)
    }

    fun steps(file: File): List<Step> = file.readLines().filter { !it.startsWith("#") }.mapNotNull { text ->
        val f = text.split('\t')
        // The last line may be cut short
        if (f.size != 4) null else Step(f[0].toDoubleOrNull() ?: return@mapNotNull null, f[1].toDoubleOrNull() ?: return@mapNotNull null, f[2].toDoubleOrNull() ?: return@mapNotNull null, f[3].toLongOrNull() ?: return@mapNotNull null)
    }

    /** Ends the recording; null when there was nothing to keep. */
    fun finish(sport: Sport = Sport.FOOT, name: (Line) -> String): Saved? {
        val recorder = Recorder { _, _ -> Double.NaN }
        resume(recorder)
        val steps = recorder.steps()
        if (steps.size < 2) {
            current.delete()
            return null
        }
        val s = recorder.sums()
        val title = name(line(steps)).replace('\t', ' ')
        val file = File(folder, SimpleDateFormat("yyyy-MM-dd_HHmmss", Locale.ROOT).format(Date(s.start)) + ".tsv")
        val head = String.format(Locale.ROOT, "#\t%s\t%d\t%d\t%d\t%.0f\t%.0f\t%.0f%s\n", title, s.start, s.seconds, s.moving, s.metres, s.up, s.down, if (sport == Sport.FOOT) "" else "\t${sport.name.lowercase()}")
        val whole = File(folder, "new.tmp")
        whole.writeText(head + steps.joinToString("", transform = ::line))
        check(whole.renameTo(file)) { "the hike cannot be saved" }
        current.delete()
        return read(file)
    }

    private fun read(file: File): Saved? {
        val f = file.bufferedReader().use { it.readLine() }?.split('\t') ?: return null
        if (f.size < 8 || f[0] != "#") return null
        return Saved(file, f[1], f[2].toLong(), f[3].toLong(), f[4].toLong(), f[5].toDouble(), f[6].toDouble(), f[7].toDouble(), Sport.entries.firstOrNull { it.name.lowercase() == f.getOrNull(8) } ?: Sport.FOOT)
    }

    /** The newest first. */
    fun all(): List<Saved> = (folder.listFiles { f -> f.extension == "tsv" && f != current } ?: emptyArray()).mapNotNull(::read).sortedByDescending { it.start }

    companion object {
        fun line(steps: List<Step>) = Line(DoubleArray(steps.size) { steps[it].e }, DoubleArray(steps.size) { steps[it].n }, FloatArray(steps.size) { steps[it].h.toFloat() })

        /** For other programs and devices. */
        fun gpx(name: String, steps: List<Step>): String = buildString {
            val time = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("UTC") }
            val safe = name.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"AhoyPeaks\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>$safe</name><trkseg>\n")
            for (s in steps) {
                val (lat, lon) = Utm.toDegrees(s.e, s.n)
                append(String.format(Locale.ROOT, "<trkpt lat=\"%.6f\" lon=\"%.6f\"><ele>%.1f</ele><time>%s</time></trkpt>\n", lat, lon, s.h, time.format(Date(s.time))))
            }
            append("</trkseg></trk>\n</gpx>\n")
        }

        /** From where to where a hike led: its start and the most distant known place on it. */
        fun title(maps: Maps, line: Line): String? {
            val from = maps.near(line.e[0], line.n[0], 1500.0)?.first
            val goal = maps.places.filter { p ->
                p.kind != Kind.START && p.e > line.e.min() - 80 && p.e < line.e.max() + 80 && p.n > line.n.min() - 80 && p.n < line.n.max() + 80 && line.nearest(p.e, p.n).second < 80
            }.maxByOrNull { hypot(it.e - line.e[0], it.n - line.n[0]) }?.takeIf { hypot(it.e - line.e[0], it.n - line.n[0]) > 300 }
            return listOfNotNull(from?.name, goal?.name).distinct().joinToString(" – ").ifEmpty { null }
        }
    }
}
