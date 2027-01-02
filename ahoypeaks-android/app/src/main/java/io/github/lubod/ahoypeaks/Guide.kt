package io.github.lubod.ahoypeaks

import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/** Leads a person along a plan: knows how far they are and when something has to be said. It is asked from one thread only. */
class Guide(val plan: Plan) {
    enum class Signal {
        /** The way to the route; `metres` and `side` lead to its nearest point. */
        TO_ROUTE,
        /** The route is reached for the first time; `side` is where it leads, with the metres and minutes that are left. */
        START,
        SOON, NOW, GOAL, OFF,
        /** On the route again. */
        BACK,
        /** The person walks the route in the opposite direction. */
        WRONG,
    }

    class Say(val signal: Signal, val turn: Turn? = null, val next: Turn? = null, val metres: Double = 0.0, val side: Double = 0.0, val minutes: Double = 0.0, val color: Int = 0)

    /** Metres walked along the route, null before it is reached. */
    var done: Double? = null
        private set
    /** Metres from the route. */
    var away = 0.0
        private set
    /** The point of the route to go to when the person is not on it. */
    var nearest: Line.Spot? = null
        private set
    /** Azimuth of that point. */
    var side = 0.0
        private set
    /** Whether the last position lies too far from the route. */
    var astray = true
        private set
    var reached = false
        private set

    /** On skis and on the bike everything comes sooner. Pistes are wide and nobody goes back up them. */
    private val skiing = plan.sport == Sport.SKI
    private val soon = when (plan.sport) { Sport.FOOT -> 120.0; Sport.BIKE -> 220.0; Sport.SKI -> 250.0 } // metres before a turn
    private val now = when (plan.sport) { Sport.FOOT -> 20.0; Sport.BIKE -> 45.0; Sport.SKI -> 60.0 }
    private val tracker = Tracker(plan.route, plan.legs)
    private var lastTime = 0L
    private val told = IntArray(plan.turns.size) { if (plan.turns[it].goal != null) SAID_SOON else 0 }
    private var outs = 0
    private var outSince = 0L
    private var off = false
    private var offAt = 0L
    private var offAway = 0.0
    private var pointed = false
    private var fresh = 0 // positions since the route was reached
    private var top = 0.0
    private var backs = 0
    private var wrong = false
    private var low = 0.0
    private var wrongAt = 0.0

    /** The goals that are still ahead. */
    fun left(): List<Place> = plan.goals.filterIndexed { i, _ -> plan.ends[i] > (done ?: 0.0) + 40 }.ifEmpty { listOf(plan.goals.last()) }

    /** The next turn or goal and the metres to it. */
    fun next(): Pair<Turn, Double>? = done?.let { s -> plan.turns.firstOrNull { it.at > s + 1 }?.let { it to it.at - s } }

    /** Takes a position with its accuracy in metres and the time in milliseconds; returns what the person should be told. */
    fun move(e: Double, n: Double, accuracy: Double, time: Long): Say? {
        val route = plan.route
        val (nearestAt, d) = route.nearest(e, n)
        val p = route.spot(nearestAt)
        tracker.move(e, n, accuracy, if (lastTime == 0L) 0.0 else ((time - lastTime) / 1000.0).coerceIn(0.0, 300.0))
        lastTime = time
        away = d
        nearest = p
        side = atan2(p.e - e, p.n - n)
        val before = done
        // Near a goal people walk around as they like
        val home = before != null && plan.goals.any { hypot(it.e - e, it.n - n) < AROUND }
        // To be on the route again a person has to come nearer than where they left it
        astray = d > (if (skiing) (45 + accuracy * 1.5).coerceIn(60.0, 110.0) else (25 + accuracy * 1.5).coerceIn(35.0, 75.0)) * (if (before == null || off) 0.6 else 1.0) && !(home && d < AROUND)
        if (reached) return null
        if (astray) {
            if (before == null) {
                // Somebody skis elsewhere than the way to the route leads
                val elsewhere = skiing && pointed && d > offAway + 150 && d < 1500 && time - offAt > 15_000
                if (pointed && !elsewhere) return null
                offAt = time
                offAway = d
                if (elsewhere) return Say(Signal.OFF, metres = d, side = side)
                pointed = true
                return Say(Signal.TO_ROUTE, metres = d, side = side)
            }
            if (outs++ == 0) outSince = time
            if (outs < 3 || time - outSince < 5000) return null
            if (off && (d < offAway + 100 || time - offAt < 60_000)) return null
            off = true
            offAt = time
            offAway = d
            return Say(Signal.OFF, metres = d, side = side)
        }
        outs = 0
        val s = tracker.at()
        done = s
        val returned = off
        off = false
        if (before == null || returned) {
            fresh = 0
            forget(s)
        }
        // At first it is not sure which part of the route it is
        if (fresh++ < 15) top = s
        if (before == null && route.length - s > 50) {
            return Say(Signal.START, metres = route.length - s, side = plan.heading(s, min(route.length, s + 30)), minutes = route.minutes(s), color = plan.colorAfter(s + 15))
        }
        if (returned) return Say(Signal.BACK)

        // The other way along the route
        if (wrong) {
            low = min(low, s)
            if (s > low + 30) {
                wrong = false
                top = s
                forget(s)
                return Say(Signal.BACK)
            }
            if (s > wrongAt - 300) return null
            wrongAt = s
            return Say(Signal.WRONG)
        }
        top = max(top, s)
        backs = if (!skiing && s < top - (if (plan.sport == Sport.BIKE) 90 else 50) && tracker.backwards() > 0.9) backs + 1 else 0
        if (backs >= 3) {
            backs = 0
            wrong = true
            low = s
            wrongAt = s
            return Say(Signal.WRONG)
        }

        for ((i, t) in plan.turns.withIndex()) {
            val far = t.at - s
            if (told[i] == SAID_NOW || far < -40 || far < 0 && t.goal == null) continue
            if (far > soon) break
            val following = plan.turns.getOrNull(i + 1)?.takeIf { it.at - t.at < soon }
            if (far <= if (t.goal != null) max(25.0, now) else now) {
                told[i] = SAID_NOW
                if (following != null && told[i + 1] == 0) told[i + 1] = SAID_SOON
                if (t.last) reached = true
                return Say(if (t.goal != null) Signal.GOAL else Signal.NOW, t, following)
            }
            if (told[i] == 0) {
                told[i] = SAID_SOON
                if (far > now + 20) return Say(Signal.SOON, t, metres = far)
            }
            break // what comes later has to wait
        }
        return null
    }

    /** The turns ahead have to be told again. */
    private fun forget(s: Double) {
        for ((i, t) in plan.turns.withIndex()) if (t.at > s) told[i] = if (t.goal != null) SAID_SOON else 0
    }

    private companion object {
        const val AROUND = 100.0
        const val SAID_SOON = 1
        const val SAID_NOW = 2
    }
}

/**
 * Finds out where on the route a person is. In serpentines and on a way there and back the nearest point jumps from one part of
 * the route to another, so this keeps the chances of all its pieces, separately for walking on and for walking back, and moves
 * them as fast as people walk (a hidden Markov model). Nobody skis back up, but skiers stand in queues at the lifts: for them the
 * second chance is that of standing. Lifts go close to pistes, but nobody gets on or off in the middle of them.
 */
private class Tracker(route: Route, legs: List<Leg>?) {
    private val skiing = legs != null
    private val fastest = when (route.net.sport) { Sport.FOOT -> 4.0; Sport.BIKE -> 18.0; Sport.SKI -> 24.0 } // metres per second
    private val usual = when (route.net.sport) { Sport.FOOT -> 2.0; Sport.BIKE -> 8.0; Sport.SKI -> 14.0 }
    private val count = (route.length / CELL).toInt() + 1
    private val e = DoubleArray(count) { route.spot(it * CELL).e }
    private val n = DoubleArray(count) { route.spot(it * CELL).n }
    private var on = FloatArray(count)
    private var back = FloatArray(count)
    private val end = route.length
    private val lift = BooleanArray(count) { i -> legs != null && legs.any { it.run.lift != null && i * CELL > it.from && i * CELL < it.to } }
    private var lost = 0.0 // seconds for which the positions have not fitted what is believed

    init {
        // People mostly begin at the start, and rather on the way there than on the way back
        for (i in 0 until count) {
            on[i] = (2f - i.toFloat() / count) / count
            if (i * CELL < 100) on[i] += 1f / minOf(count, (100 / CELL).toInt())
            back[i] = on[i] * if (skiing) 1f else 0.05f
        }
    }

    fun move(pe: Double, pn: Double, accuracy: Double, seconds: Double) {
        if (seconds > 0) walk(seconds)
        // Errors of positions shortly after each other are alike, so together they say little more than one
        val trust = (seconds / 10).coerceIn(0.2, 1.0)
        val sigma = maxOf(accuracy, 5.0) * 1.2
        var sum = 0.0
        for (i in 0 until count) {
            val de = (pe - e[i]) / sigma
            val dn = (pn - n[i]) / sigma
            val d = de * de + dn * dn
            val fits = (exp(-minOf(d / 2, 50.0) * trust) + LOST).toFloat()
            on[i] *= fits
            back[i] *= fits
            sum += on[i] + back[i]
        }
        lost = if (sum < 3 * LOST) lost + seconds else 0.0
        for (i in 0 until count) {
            on[i] = (on[i] / sum).toFloat()
            back[i] = (back[i] / sum).toFloat()
        }
    }

    private fun walk(seconds: Double) {
        // Every usual speed is as likely, a faster one less
        val steps = FloatArray((fastest * seconds / CELL).toInt() + 2)
        var all = 0f
        for (j in 0 until SPEEDS) {
            val speed = j * fastest / SPEEDS
            val chance = if (speed <= usual) 1f else 0.15f
            val far = speed * seconds / CELL
            val k = far.toInt()
            steps[k] += chance * (1 - (far - k).toFloat())
            steps[k + 1] += chance * (far - k).toFloat()
            all += chance
        }
        val newOn = FloatArray(count)
        val newBack = FloatArray(count)
        for (i in 0 until count) {
            // Who goes on from the end is no longer there. Otherwise all the chances would gather at the end while somebody waits at the start of a round trip
            if (on[i] > NOTHING) for ((k, w) in steps.withIndex()) if (i + k < count) newOn[i + k] += on[i] * w / all
            if (!skiing && back[i] > NOTHING) for ((k, w) in steps.withIndex()) newBack[maxOf(i - k, 0)] += back[i] * w / all
        }
        if (skiing) {
            val change = minOf(0.3, 0.015 * seconds).toFloat()
            // Only from a piste to a piste, unless it is clear that the person is somewhere else
            val jump = lost > 10
            val skis = if (jump) 1.0 else (0 until count).sumOf { if (lift[it]) 0.0 else (on[it] + back[it]).toDouble() }
            val anywhere = (1e-5 * seconds / count * skis).toFloat()
            for (i in 0 until count) {
                val stood = back[i]
                back[i] = stood * (1 - change) + on[i] * change
                on[i] = newOn[i] * (1 - change) + stood * change + if (jump || !lift[i]) anywhere else 0f
            }
            return
        }
        val turning = minOf(0.3, 0.002 * seconds).toFloat()
        val returning = minOf(0.5, 0.01 * seconds).toFloat()
        val anywhere = (1e-5 * seconds / count).toFloat() // after a short cut
        for (i in 0 until count) {
            on[i] = newOn[i] * (1 - turning) + newBack[i] * returning + anywhere
            back[i] = newBack[i] * (1 - returning) + newOn[i] * turning + anywhere / 10
        }
    }

    /** Metres from the start of the route. */
    fun at(): Double {
        var best = 0
        for (i in 1 until count) if (on[i] + back[i] > on[best] + back[best]) best = i
        var sum = 0.0
        var all = 0.0
        for (i in maxOf(0, best - 5)..minOf(count - 1, best + 5)) {
            val w = (on[i] + back[i]).toDouble()
            sum += w * i * CELL
            all += w
        }
        return minOf(end, sum / all)
    }

    /** The chance that the person walks the other way. */
    fun backwards(): Double = back.sumOf { it.toDouble() }

    private companion object {
        const val CELL = 4.0 // metres
        const val LOST = 1e-4
        const val NOTHING = 1e-9f
        const val SPEEDS = 40
    }
}

/** The direction of walking from the last positions. */
class Steps {
    private class Step(val e: Double, val n: Double, val time: Long)

    private val last = ArrayDeque<Step>()

    /** Returns the azimuth in radians, or null when the person has not gone far enough to know it. */
    fun move(e: Double, n: Double, accuracy: Double, time: Long): Double? {
        while (last.isNotEmpty() && (time - last.first().time > 20_000 || time < last.last().time)) last.removeFirst()
        val from = last.lastOrNull { hypot(e - it.e, n - it.n) > max(12.0, 1.5 * accuracy) }
        last.addLast(Step(e, n, time))
        return from?.let { atan2(e - it.e, n - it.n) }
    }
}
