package io.github.lubod.ahoypeaks

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** The person in the 3D walk and the camera behind them. The person goes along a line by themselves, freely by the stick, or where the phone is. */
class Walker(private val line: Line?, e: Double, n: Double, private val allowed: (Double, Double) -> Boolean = { _, _ -> true }) {
    var e = e
        private set
    var n = n
        private set
    /** Height of the person above the sea, NaN while the land is not known. */
    @Volatile var h = Double.NaN
        private set
    /** Metres from the start of the line; stays where the line was left. */
    var at = 0.0
        private set
    /** Walks along the line by themselves. */
    var playing = false
    /** How many times faster than a hiker. */
    var times = 10
    /** Off the line, led by the stick. */
    var free = line == null
        private set
    /** Where the phone is. */
    var live = false
        private set
    /** Direction of the person and of the camera. */
    var azimuth = 0.0
        private set
    var view = 0.0
        private set
    /** Metres between the camera and the person, 0 for the eyes of the person. */
    var back = CHASE
        private set
    var wanted = CHASE
        private set
    private var turned = 0.0 // by the finger, from the direction of the line
    private var tilt = 0.0
    private var step = 0.0
    private var lift = 0.0 // the camera rises over the land that stands in its way
    private var toE = e
    private var toN = n
    var stickX = 0.0
    var stickY = 0.0
    val finished get() = line != null && at >= line.length - 0.5

    init {
        if (line != null) jump(0.0)
    }

    fun jump(distance: Double) {
        val l = line ?: return
        at = distance.coerceIn(0.0, l.length)
        free = false
        live = false
        place()
        azimuth = heading()
        view = azimuth + turned
    }

    private fun place() = line!!.spot(at).let {
        e = it.e
        n = it.n
    }

    private fun heading(): Double {
        val l = line!!
        val a = l.spot(max(0.0, min(at, l.length - 6)))
        val b = l.spot(at + 6 + speed() * 0.4)
        return if (hypot(b.e - a.e, b.n - a.n) < 0.5) azimuth else atan2(b.e - a.e, b.n - a.n)
    }

    private fun speed() = PACE * times

    fun play(on: Boolean) {
        if (on && line != null) {
            if (free || live) jump(line.nearest(e, n, at).first)
            if (finished) jump(0.0)
        }
        playing = on && line != null
    }

    /** Puts the person to another place and shows them from above. */
    fun put(toE: Double, toN: Double) {
        e = toE
        n = toN
        free = true
        live = false
        playing = false
    }

    /** A position of the phone; `course` is where they go, if it is known. */
    fun follow(toE: Double, toN: Double, course: Double?) {
        if (!live || hypot(toE - e, toN - n) > 300) {
            e = toE
            n = toN
            if (!live && course != null) view = course
        }
        this.toE = toE
        this.toN = toN
        live = true
        free = false
        playing = false
        if (course != null) azimuth = course
        line?.nearest(toE, toN, at)?.let { (s, away) -> if (away < 60) at = s }
    }

    /** Turns the person and the view without a move. */
    fun face(direction: Double) {
        azimuth = direction
        view = direction
    }

    fun drag(dx: Double, dy: Double) {
        if (free) view += dx else turned = Heading.wrap(turned + dx)
        tilt = (tilt + dy).coerceIn(-1.2, 1.2)
    }

    fun pinch(factor: Double) {
        wanted = if (wanted < 2) (if (factor > 1.02) 3.0 else 0.0) else (wanted * factor).coerceAtMost(FARTHEST)
        if (wanted < 2.2) wanted = 0.0
    }

    /** The eyes of the person, a few metres behind them, or high above. */
    fun camera(metres: Double) {
        wanted = metres
        turned = 0.0
        tilt = 0.0
    }

    fun update(seconds: Double, ground: (Double, Double) -> Double, out: Look) {
        val dt = seconds.coerceIn(0.0, 0.1)
        var pace = 0.0
        if (abs(stickX) + abs(stickY) > 0.05) {
            playing = false
            live = false
            if (!free) {
                free = true
                turned = 0.0
            }
            view += stickX * abs(stickX) * 1.5 * dt
            pace = stickY * abs(stickY) * (if (wanted > 40) 30.0 else 6.0)
            val toE = e + sin(view) * pace * dt
            val toN = n + cos(view) * pace * dt
            if (allowed(toE, toN)) {
                e = toE
                n = toN
            }
            if (abs(pace) > 0.1) azimuth = turn(azimuth, if (pace > 0) view else view + PI, dt * 8)
        } else if (live) {
            val d = hypot(toE - e, toN - n)
            pace = d / 1.5
            val f = 1 - exp(-dt / 1.0)
            e += (toE - e) * f
            n += (toN - n) * f
            view = turn(view, azimuth + turned, dt * 1.5)
        } else if (!free) {
            if (playing) {
                pace = speed()
                at = min(at + pace * dt, line!!.length)
                if (finished) playing = false
                place()
            }
            azimuth = turn(azimuth, heading(), dt * (3 + times * 0.1))
            view = turn(view, azimuth + turned, dt * (if (wanted > 40) 0.7 + times * 0.01 else 1.4 + times * 0.05))
        }
        step += min(abs(pace) / 1.75, 1.35) * dt
        back += (wanted - back) * (1 - exp(-dt * 4))
        if (abs(back - wanted) < 0.05) back = wanted

        val known = !ground(e, n).isNaN()
        val high = ground(e, n).let { if (it.isNaN()) line?.takeIf { !free }?.spot(at)?.h ?: out.personH else it }
        // The farther, the more from above
        val far = back.coerceAtLeast(0.0)
        val slope = ((0.20 + 0.25 * (far / 150).coerceAtMost(1.0).pow(0.5)) + tilt).coerceIn(-0.25, 1.45)
        val eyes = (1 - far / 2.5).coerceIn(0.0, 1.0)
        h = if (known) high else Double.NaN
        val focus = high + 1.68 + 0.1 * (1 - eyes)
        val ce = e - sin(view) * cos(slope) * far
        val cn = n - cos(view) * cos(slope) * far
        var ch = focus + sin(slope) * far
        var need = ch
        for (i in 1..6) {
            val t = i / 6.0
            val g = ground(e + (ce - e) * t, n + (cn - n) * t)
            if (!g.isNaN()) need = max(need, focus + (g + 1.2 - focus) / t)
        }
        if (far < 1) need = ch
        lift = if (need - ch > lift) lift + (need - ch - lift) * min(1.0, dt * 12) else lift + (need - ch - lift) * min(1.0, dt * (2 + times * 0.1))
        ch = max(ch + lift, if (far < 1) ch else ground(ce, cn).let { if (it.isNaN()) ch else it + 1.0 })
        out.e = ce
        out.n = cn
        out.h = ch
        out.azimuth = view
        val down = if (far < 0.5) -tilt - 0.02 else -asin(((ch - focus) / max(far, 0.5)).coerceIn(-1.0, 1.0)) * (1 - eyes) - (tilt + 0.02) * eyes
        // The person is under the middle of the picture, from the drone more, so that the horizon is there too
        out.pitch = (down + (0.10 + 0.12 * (far / 150).coerceAtMost(1.0)) * (1 - eyes)).coerceIn(-1.5, 1.4)
        out.personE = e
        out.personN = n
        out.personH = high
        out.personAzimuth = azimuth
        out.step = step
        out.person = back > 1.5
    }

    private fun turn(from: Double, to: Double, part: Double) = Heading.wrap(from + Heading.wrap(to - from) * min(1.0, part))

    companion object {
        const val PACE = 1.35 // metres in a second
        const val CHASE = 7.0
        const val DRONE = 170.0
        private const val FARTHEST = 900.0
        val SPEEDS = listOf(1, 4, 10, 30, 80)
    }
}
