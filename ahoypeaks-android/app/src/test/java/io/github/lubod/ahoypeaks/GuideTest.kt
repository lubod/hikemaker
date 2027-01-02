package io.github.lubod.ahoypeaks

import io.github.lubod.ahoypeaks.Guide.Signal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.random.Random

/** Walks along real trails with the errors of the satellites and listens to what the navigation says. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class GuideTest {
    @org.junit.Before
    fun language() = Words.use(org.robolectric.RuntimeEnvironment.getApplication())

    private val hrebienok = RouteTest.place("Hrebienok")
    private val teryho = RouteTest.place("Téryho chata")

    private fun plan(vararg p: Place) = Plan.make(Data.maps, p[0], p.drop(1), 0)!!

    /** A person with a phone; the error of the position changes slowly, as it does in a valley. */
    private inner class Walker(val guide: Guide, seed: Int = 1, val error: Double = 6.0) {
        private val random = java.util.Random(seed.toLong())
        private var de = 0.0
        private var dn = 0.0
        private var time = 0L
        val said = ArrayList<Pair<Double, Guide.Say>>()

        fun at(e: Double, n: Double, along: Double = 0.0): Guide.Say? {
            de = de * 0.9 + random.nextGaussian() * error * 0.44
            dn = dn * 0.9 + random.nextGaussian() * error * 0.44
            time += 2000
            return guide.move(e + de, n + dn, error * 1.3, time)?.also { said.add(along to it) }
        }

        fun walk(line: Line, from: Double, to: Double) {
            val step = if (to > from) 2.2 else -2.2
            var s = from
            while (if (step > 0) s < to else s > to) {
                line.spot(s).let { at(it.e, it.n, s) }
                s += step
            }
        }

        fun words() = said.map { (s, it) -> "%6.0f m  %s".format(s, Voice.words(RuntimeEnvironment.getApplication(), it, guide.plan)) }
        fun signals() = said.map { it.second.signal }
    }

    @Test
    fun thereAndBack() {
        val guide = Guide(plan(hrebienok, teryho, hrebienok))
        val w = Walker(guide)
        w.walk(guide.plan.route, 0.0, guide.plan.route.length)
        w.words().forEach(::println)
        assertEquals(listOf(Signal.START, Signal.SOON, Signal.NOW, Signal.GOAL, Signal.SOON, Signal.NOW, Signal.GOAL), w.signals())
        val words = w.words().map { it.substringAfter("m  ") }
        assertTrue(words[0], Regex("Do cieľa je to 12,[45] kilometra, asi 4 hodiny a \\d+ minút\\. Choď smerom na \\S+, po červenej\\.").matches(words[0]))
        assertTrue(words[1], Regex("O 1[012]0 metrov, Rázcestie pri Zamkovského chate, rovno po zelenej\\.").matches(words[1]))
        assertEquals("Teraz rovno po zelenej.", words[2])
        assertEquals("Si na mieste Téryho chata. Ďalej späť po zelenej.", words[3])
        assertEquals("Si v cieli, Hrebienok.", words.last())
        assertTrue(guide.reached)
    }

    /** A way there and back ends where it begins; who waits there for the others has not finished it. */
    @Test
    fun waitingAtTheStart() {
        for (seed in 1..3) {
            val guide = Guide(plan(hrebienok, teryho, hrebienok))
            val w = Walker(guide, seed)
            val at = guide.plan.route.spot(0.0)
            repeat(450) { w.at(at.e, at.n) } // a quarter of an hour
            assertEquals(listOf(Signal.START), w.signals())
            assertTrue("${guide.done}", guide.done!! < 60)
        }
    }

    @Test
    fun everyTurnIsToldInTime() {
        for ((i, p) in listOf(
            plan(RouteTest.place("Podlesok"), RouteTest.place("Kláštorisko")),
            plan(RouteTest.place("Štrbské Pleso"), RouteTest.place("Chata pri Popradskom plese"), RouteTest.peak("Rysy")),
            plan(RouteTest.place("Marianka"), RouteTest.place("Pajštún")),
            plan(RouteTest.peak("Chopok"), RouteTest.peak("Ďumbier")),
        ).withIndex()) {
            val w = Walker(Guide(p), i)
            w.walk(p.route, 0.0, p.route.length)
            println("${p.from.name} - ${p.goals.last().name}")
            w.words().forEach(::println)
            val now = w.said.filter { it.second.signal in listOf(Signal.NOW, Signal.GOAL) }
            assertEquals(p.turns.size, now.size)
            for ((s, say) in now) assertTrue("${say.turn!!.at} told at $s", say.turn.at - s in -15.0..45.0)
            assertTrue(w.signals().none { it in listOf(Signal.OFF, Signal.WRONG, Signal.BACK) })
        }
    }

    @Test
    fun noFalseAlarms() {
        val random = Random(5)
        val goals = Data.places.filter { it.kind == Kind.HUT || it.kind == Kind.PASS }
        val plans = generateSequence { goals.random(random) }.mapNotNull { a ->
            val b = goals.filter { it !== a && hypot(it.e - a.e, it.n - a.n) < 12000 }.randomOrNull(random)
            b?.let { Plan.make(Data.maps, a, listOf(it), 0) }?.takeIf { it.route.length > 500 }
        }.take(60).toList()
        val walks = plans.indices.toList().parallelStream().map { i ->
            Walker(Guide(plans[i]), i, if (i % 3 == 0) 11.0 else 6.0).also { it.walk(plans[i].route, 0.0, plans[i].route.length) }
        }.toList()
        val metres = plans.sumOf { it.route.length }
        val turns = plans.sumOf { it.turns.size }
        var alarms = 0
        var missed = 0
        for ((p, w) in plans.zip(walks)) {
            val bad = w.said.filter { it.second.signal in listOf(Signal.OFF, Signal.WRONG) }
            val told = w.said.filter { it.second.signal in listOf(Signal.NOW, Signal.GOAL) }.map { it.second.turn }.toSet()
            val lost = p.turns.filter { it !in told }
            alarms += bad.size
            missed += lost.size
            if (bad.isNotEmpty() || lost.isNotEmpty()) println("${p.from.name} - ${p.goals[0].name} %.0f m: ${bad.joinToString { "${it.second.signal} %.0f".format(it.first) }}; not told ${lost.joinToString { "%.0f ${Words.turn(it)}".format(it.at) }}".format(p.route.length))
        }
        println("${walks.size} walks, %.0f km, $turns turns, $alarms false alarms, $missed turns not told".format(metres / 1000))
        assertTrue("$alarms", alarms <= metres / 50_000)
        assertTrue("$missed of $turns", missed <= turns / 50)
    }

    @Test
    fun wrongTurnAndReturn() {
        val p = plan(hrebienok, teryho)
        val guide = Guide(p)
        val w = Walker(guide)
        val turn = p.turns.first { it.goal == null }.at
        w.walk(p.route, 0.0, turn)
        // The person keeps to the red marks instead of the green ones
        val other = RouteTest.route(RouteTest.place("Zamkovského chata"), RouteTest.place("Skalnatá chata"))!!
        val from = p.route.spot(turn).let { other.nearest(it.e, it.n).first }
        w.said.clear()
        w.walk(other, from, from + 400)
        w.words().forEach(::println)
        assertEquals(Signal.OFF, w.signals().last { it != Signal.NOW })
        assertTrue("told after ${w.said.first { it.second.signal == Signal.OFF }.first - from} m", w.said.first { it.second.signal == Signal.OFF }.first - from < 150)
        assertTrue(guide.astray && guide.away > 50)
        w.said.clear()
        w.walk(other, from + 400, from)
        assertTrue("${w.signals()}", Signal.BACK in w.signals() && !guide.astray)
        w.said.clear()
        w.walk(p.route, turn, p.route.length)
        assertEquals(listOf(Signal.GOAL), w.signals().filter { it != Signal.NOW && it != Signal.SOON })
    }

    @Test
    fun oppositeDirectionAndTheWayToTheRoute() {
        val p = plan(hrebienok, teryho)
        val guide = Guide(p)
        val w = Walker(guide)
        // From the side to the middle of the route
        val middle = p.route.spot(2000.0)
        val side = p.heading(1950.0, 2050.0) + Math.PI / 2
        for (i in 150 downTo 0) w.at(middle.e + i * 2 * sin(side), middle.n + i * 2 * cos(side))
        w.words().forEach(::println)
        assertEquals(listOf(Signal.TO_ROUTE, Signal.START), w.signals())
        val first = w.said[0].second
        val from = Utm.Point(middle.e + 300 * sin(side), middle.n + 300 * cos(side))
        val target = p.route.spot(p.route.nearest(from.e, from.n).first)
        assertEquals(hypot(target.e - from.e, target.n - from.n), first.metres, 20.0)
        assertEquals(0.0, Heading.wrap(kotlin.math.atan2(target.e - from.e, target.n - from.n) - first.side), 0.5)
        assertTrue(w.words()[0], w.words()[0].endsWith("odtiaľto, smer ${Words.wholeSide(first.side)}."))
        w.said.clear()
        w.walk(p.route, 2000.0, 1700.0)
        assertEquals(listOf(Signal.WRONG), w.signals())
        assertTrue("${w.said[0].first}", w.said[0].first > 1880)
        w.said.clear()
        w.walk(p.route, 1700.0, 2000.0)
        assertEquals(listOf(Signal.BACK), w.signals())
    }

    @Test
    fun planIsKept() {
        val p = plan(hrebienok, teryho, hrebienok)
        val places = Plan.read(Plan.write(p.from, p.goals))!!
        assertEquals(listOf("Hrebienok", "Téryho chata", "Hrebienok"), places.map { it.name })
        assertEquals(p.route.length, Plan.make(Data.maps, places[0], places.drop(1), 0)!!.route.length, 0.1)
        assertEquals(null, Plan.read(""))
    }

    @Test
    fun saidNumbers() {
        assertEquals(listOf("10 metrov", "120 metrov", "1 kilometer", "1,2 kilometra", "3 kilometre", "12 kilometrov", "25 kilometrov"), listOf(3.0, 118.0, 996.0, 1234.0, 2980.0, 12010.0, 25300.0).map(Words::saidDistance))
        assertEquals(listOf("1 minútu", "4 minúty", "25 minút", "1 hodinu", "2 hodiny a 35 minút", "5 hodín"), listOf(0.2, 4.0, 26.0, 61.0, 154.0, 300.0).map(Words::saidTime))
    }

    /** The direction without the help of the phone: to the east, then to the north, and none for a person who stands. */
    @Test
    fun directionFromSteps() {
        val steps = Steps()
        val random = java.util.Random(3)
        var time = 0L
        fun go(e: Double, n: Double): Double? {
            time += 1000
            return steps.move(e + random.nextGaussian(), n + random.nextGaussian(), 5.0, time)
        }
        for (i in 0..60) go(i * 1.2, 0.0).let { if (i > 15) assertEquals(Math.PI / 2, it!!, 0.45) }
        for (i in 0..60) go(72.0, i * 1.2).let { if (i > 22) assertEquals(0.0, it!!, 0.45) }
        for (i in 0..60) go(72.0, 72.0).let { if (i > 22) assertEquals(null, it) }
    }
}
