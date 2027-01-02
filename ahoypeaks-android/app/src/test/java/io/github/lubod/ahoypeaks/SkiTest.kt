package io.github.lubod.ahoypeaks

import android.content.Context
import io.github.lubod.ahoypeaks.Guide.Signal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import kotlin.math.hypot

/** Lifts and pistes, routes over them and what the navigation says on the way. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class SkiTest {
    private val maps = Data.maps
    private val ski = maps.ski
    private val jasna = ski.resorts.single()
    private val slopes by lazy { Slopes(RuntimeEnvironment.getApplication().getSharedPreferences("ski", Context.MODE_PRIVATE)) }

    @Before
    fun words() = Words.use(RuntimeEnvironment.getApplication())

    private fun station(name: String) = jasna.stations.first { it.name == name }
    private fun run(ref: String) = jasna.runs.first { it.ref == ref }
    private fun plan(from: String, vararg to: String) = Plan.ski(maps, station(from), to.map(::station), slopes)
    private fun refs(p: Plan?) = p!!.legs!!.map { it.run.ref }

    @Test
    fun theResortIsWhole() {
        assertEquals("Biela Púť", jasna.base.name)
        assertEquals(1113.0, jasna.base.ground, 15.0)
        assertEquals(2004.0, jasna.top.ground, 15.0)
        val lifts = jasna.runs.filter { it.lift != null }.map { it.ref }
        assertTrue("$lifts", lifts.containsAll(listOf("A1", "A2", "A3", "A5", "A6", "B1", "B2", "B3", "B4", "B5", "B6", "B7", "B8", "C1", "C4", "C6", "C10")))
        assertEquals(listOf(0, 1, 2, 3), jasna.runs.filter { it.lift == null }.map { it.color }.toSet().union(setOf(0)).sorted())
        for (r in jasna.runs) assertTrue("${r.title} leads down", r.lift != null && r.lift == Lift.BELT || r.top.ground - r.bottom.ground > if (r.metres > 300) 20 else 0)
        // Nothing of it is out of reach, and nobody gets stuck anywhere
        slopes.hardest = 3
        for (r in jasna.runs) if (r.metres > 100) {
            assertNotNull("to ${r.title}", Plan.ski(maps, jasna.base, r.goals, slopes))
            assertNotNull("home from ${r.title}", Plan.ski(maps, if (r.lift == null) r.bottom else r.top, listOf(jasna.base), slopes))
        }
        for (s in jasna.stations) assertNotNull("to ${s.name}", if (s === jasna.base) 1 else Plan.ski(maps, jasna.base, listOf(s), slopes))
        assertEquals(0.0, jasna.away(jasna.base.e, jasna.base.n), 0.0)
    }

    @Test
    fun routesByTheHardestPiste() {
        slopes.hardest = 2
        assertEquals(listOf("A6", "A1", "1a", "1", "2b", "13"), refs(plan("Biela Púť", "Chopok", "Biela Púť")))
        val red = plan("Chopok", "Biela Púť")!!
        assertTrue("${red.route.minutes()}", red.route.minutes() in 8.0..14.0)
        assertTrue("${red.down}", red.down.first in 3000.0..3600.0 && red.down.second in 850.0..920.0)
        slopes.hardest = 1
        // Blue pistes do not begin at the top on the north side, so one goes down by the lift first
        val blue = plan("Chopok", "Biela Púť")!!
        assertEquals("A1", blue.legs!![0].run.ref)
        assertTrue(blue.legs.all { it.run.lift != null || it.run.color <= 1 })
        val round = plan("Biela Púť", "Chopok", "Biela Púť")!!
        assertEquals("up and down by the same lift are two things", listOf("A6", "A1", "A1", "2b", "13"), refs(round))
        assertEquals(listOf(false, false, true, false, false), round.legs!!.map { it.down })
        assertEquals("nastúp na kabínku A1 Funitel Priehyba – Chopok smerom dole", Words.turn(round.turns.first { it.goal?.name == "Chopok" }))
        for (to in listOf("Krupová", "Záhradky", "Lúčky")) for (hard in 1..3) {
            slopes.hardest = hard
            val p = plan("Chopok", to)!!
            assertTrue("$to by $hard: ${refs(p)}", p.legs!!.all { it.run.lift != null || it.run.color <= hard })
            assertEquals("the legs cover the route", p.route.length, p.legs.sumOf { it.metres }, 0.1)
        }
    }

    @Test
    fun aPisteIsGoneDownWhole() {
        slopes.hardest = 2
        for (ref in listOf("1", "5", "12", "33", "35", "8")) {
            val r = run(ref)
            val p = Plan.ski(maps, jasna.base, r.goals, slopes)!!
            val on = p.legs!!.filter { it.run === r }.sumOf { it.metres }
            assertTrue("${r.title}: $on of ${r.metres} in ${refs(p)}", on > r.metres * 0.5)
            assertTrue("${refs(p)}: ${p.legs.last().metres}", p.legs.last().run === r || p.legs[p.legs.size - 2].run === r && p.legs.last().metres < 250)
        }
        // A black one only when it is allowed
        assertNull(Plan.ski(maps, jasna.base, run("6").goals, slopes))
        assertNotNull(Plan.ski(maps, jasna.base, run("6").goals, slopes, 3))
    }

    @Test
    fun closedToday() {
        slopes.hardest = 2
        val usual = plan("Biela Púť", "Chopok")!!
        slopes.turn(run("A6"))
        val other = plan("Biela Púť", "Chopok")!!
        assertTrue("${refs(other)}", "A6" !in refs(other) && other.route.minutes() > usual.route.minutes())
        // Only chairs of the north and the top lifts lead up there
        slopes.turn(run("A1"))
        slopes.turn(run("A2"))
        assertNull(plan("Biela Púť", "Chopok"))
        assertTrue(ski.all.filter(slopes::shut).map { it.ref }.sorted() == listOf("A1", "A2", "A6"))
        slopes.turn(run("A1"))
        assertNotNull(plan("Biela Púť", "Chopok"))
        // Tomorrow everything may be open
        MapPage.day = if (MapPage.today() == 110) 111 else 110
        assertTrue(ski.all.none(slopes::shut))
        assertEquals(refs(usual), refs(plan("Biela Púť", "Chopok")))
        MapPage.day = null
    }

    @Test
    fun whoStandsOnABlackPisteGetsOffIt() {
        slopes.hardest = 2
        val k = run("11a").edges.maxBy { ski.network.first[it + 1] - ski.network.first[it] }
        val i = (ski.network.first[k] + ski.network.first[k + 1]) / 2
        val p = Plan.ski(maps, Place(Kind.START, "", ski.network.e[i] + Network.EAST, ski.network.n[i] + Network.NORTH, 0.0, null, 0.0, ""), listOf(jasna.base), slopes)
        assertNotNull(p)
        assertEquals("11a", refs(p)[0])
        assertTrue("${refs(p)}", p!!.legs!!.drop(1).all { it.run.lift != null || it.run.color <= 2 })
    }

    /** Somebody has got on another lift than the route said, and the way goes on from its top. */
    @Test
    fun fromTheMiddleOfALift() {
        slopes.hardest = 2
        for (ref in listOf("B5", "B8", "B1")) {
            val lift = run(ref)
            val p = Plan.ski(maps, Place(Kind.START, "", lift.place.e, lift.place.n, 0.0, null, 0.0, MapPage.POINT), listOf(jasna.base), slopes)!!
            assertEquals(ref, refs(p)[0])
            assertEquals(lift.metres / 2, p.legs!![0].metres, lift.metres * 0.15)
        }
    }

    /** A skier with a phone; the error of the position changes slowly. */
    private inner class Skier(val guide: Guide, seed: Int, val error: Double = 7.0) {
        private val random = java.util.Random(seed.toLong())
        private var de = 0.0
        private var dn = 0.0
        private var time = 0L
        val said = ArrayList<Pair<Double, Guide.Say>>()

        fun at(e: Double, n: Double, along: Double) {
            de = de * 0.9 + random.nextGaussian() * error * 0.44
            dn = dn * 0.9 + random.nextGaussian() * error * 0.44
            time += 2000
            guide.move(e + de, n + dn, error * 1.3, time)?.let { said.add(along to it) }
        }

        /** Waits at the lifts, and swings from side to side on the pistes. */
        fun ride(p: Plan, from: Double = 0.0, to: Double = p.route.length) {
            var s = from
            var t = 0
            var last: Run? = null
            while (s < to) {
                val leg = p.legs!!.last { it.from <= s }
                if (leg.run !== last && leg.run.lift != null) repeat(60) { p.route.spot(s).let { at(it.e, it.n, s) } }
                last = leg.run
                val side = if (leg.run.lift == null) 12 * kotlin.math.sin(t++ * 0.9) else 0.0
                val a = p.heading(s, minOf(p.route.length, s + 20))
                p.route.spot(s).let { at(it.e + side * kotlin.math.cos(a), it.n - side * kotlin.math.sin(a), s) }
                s += if (leg.run.lift != null) 10.0 else 8.0 + random.nextInt(24)
            }
            repeat(5) { p.route.spot(to).let { at(it.e, it.n, to) } }
        }

        fun words() = said.map { (s, it) -> "%6.0f m  %s".format(s, Voice.words(RuntimeEnvironment.getApplication(), it, guide.plan)) }
    }

    @Test
    fun theVoiceOnTheWay() {
        slopes.hardest = 2
        val p = plan("Biela Púť", "Chopok", "Biela Púť")!!
        val s = Skier(Guide(p), 1)
        s.ride(p)
        s.words().forEach(::println)
        val words = s.words().map { it.substringAfter("m  ") }
        assertEquals("Do cieľa je to 6,4 kilometra, asi 25 minút. Najprv nastúp na kabínku A6 Biela Púť – Priehyba.", words[0])
        assertTrue("$words", words.any { it.startsWith("O 250 metrov nastúp na kabínku A1 Funitel Priehyba – Chopok.") || it.startsWith("O 240 metrov nastúp na kabínku A1") })
        assertTrue("$words", words.any { it.startsWith("Si na mieste Chopok. Ďalej vystúp a choď") && it.contains("na červenú zjazdovku 1a Vrcholová Chopok – Luková.") })
        assertEquals("Si v cieli, Biela Púť.", words.last())
    }

    @Test
    fun noFalseAlarmOnTheSkis() {
        slopes.hardest = 2
        val all = listOf(plan("Biela Púť", "Chopok", "Biela Púť"), plan("Krupová", "Chopok", "Krupová"), plan("Chopok", "Lúčky"), plan("Lúčky", "Chopok"), plan("Záhradky", "Srdiečko"), plan("Chopok", "Záhradky"), plan("Luková", "Otupné"))
        for ((i, p) in all.withIndex()) for (seed in 1..3) {
            val s = Skier(Guide(p!!), i * 10 + seed)
            s.ride(p)
            val signals = s.said.map { it.second.signal }
            val about = "${p.from.name} - ${p.goals.map { it.name }}\n${s.words().joinToString("\n")}"
            assertTrue(about, signals.none { it == Signal.OFF || it == Signal.BACK || it == Signal.WRONG })
            assertTrue(about, s.guide.reached)
            for (t in p.turns) {
                // Each one is told in time: itself, or together with the one before it
                val first = s.said.firstOrNull { it.second.turn === t || it.second.next === t }
                assertNotNull("${Words.turn(t)} at ${t.at}\n$about", first)
                assertTrue("${Words.turn(t)} at ${t.at} was told at ${first!!.first}\n$about", first.first < t.at - 15 || t.last)
            }
        }
    }

    /** Lifts go next to pistes, but nobody gets on or off in the middle of them, however long they stand there. */
    @Test
    fun aLongRestNextToALift() {
        slopes.hardest = 2
        val p = plan("Biela Púť", "Chopok", "Biela Púť")!!
        val legs = p.legs!!
        val wrong = ArrayList<String>()
        var tried = 0
        for (s in 100 until p.route.length.toInt() - 100 step 150) {
            val at = p.route.spot(s.toDouble())
            val lift = legs.last { it.from <= s }.run.lift != null
            // The nearest place of the other kind on the same route
            val other = (0 until p.route.length.toInt() step 10).filter { o -> (legs.last { it.from <= o }.run.lift != null) != lift }
                .map { p.route.spot(it.toDouble()) }.minBy { hypot(it.e - at.e, it.n - at.n) }
            val d = hypot(other.e - at.e, other.n - at.n)
            if (d > 60 || d < 1) continue
            tried++
            // A skier stands at the side of the piste, under a lift; in a lift that has stopped the position is somewhat wrong
            val aside = minOf(d, if (lift) 12.0 else 25.0) / d
            val skier = Skier(Guide(p), s, 3.0)
            skier.ride(p, maxOf(0.0, s - 900.0), s.toDouble())
            val before = skier.guide.done!!
            repeat(120) { skier.at(at.e + (other.e - at.e) * aside, at.n + (other.n - at.n) * aside, s.toDouble()) }
            val after = skier.guide.done!!
            if (kotlin.math.abs(after - s) > 100) wrong.add("${if (lift) "lift" else "piste"} at $s, ${d.toInt()} m from the other: $before, then $after")
        }
        println("$tried places tried")
        assertTrue("only $tried places", tried >= 8)
        assertTrue("${wrong.size} of $tried:\n${wrong.joinToString("\n")}", wrong.isEmpty())
    }

    /** Somebody who starts the navigation under a lift and stands there looks as if they were on it, until they move. */
    @Test
    fun aWrongStartIsFoundOut() {
        slopes.hardest = 2
        val p = plan("Biela Púť", "Chopok", "Biela Púť")!!
        val legs = p.legs!!
        val down = legs.first { it.run.ref == "1" }
        for (seed in 1..6) {
            val s = down.from + 150 * seed
            val at = p.route.spot(s)
            val lift = (0 until legs.first { it.run.ref == "1a" }.from.toInt() step 5).map { p.route.spot(it.toDouble()) }.minBy { hypot(it.e - at.e, it.n - at.n) }
            val skier = Skier(Guide(p), seed, 3.0)
            repeat(120) { skier.at(lift.e, lift.n, s) }
            skier.ride(p, s, s + 500)
            assertEquals("from $s", s + 500, skier.guide.done!!, 100.0)
        }
    }

    @Test
    fun aMissedPisteIsFoundOutSoon() {
        slopes.hardest = 2
        // Down 1a, but by 5a to the east instead of by 1
        val p = plan("Chopok", "Biela Púť")!!
        val wrong = plan("Chopok", "Lúčky")!!
        assertEquals(listOf("1a", "5a"), refs(wrong).take(2))
        val parted = (0 until wrong.route.length.toInt() step 10).first { s -> wrong.route.spot(s.toDouble()).let { p.route.nearest(it.e, it.n).second } > 60 }
        for (seed in 1..4) {
            val s = Skier(Guide(p), seed)
            s.ride(wrong, to = 2500.0)
            val off = s.said.first { it.second.signal == Signal.OFF }
            assertTrue("parted at $parted, told at ${off.first}", off.first < parted + 200)
            val at = wrong.route.spot(off.first)
            assertEquals(listOf("Biela Púť"), s.guide.left().map { it.name })
            val new = Plan.ski(maps, Place(Kind.START, "", at.e, at.n, 0.0, null, 0.0, MapPage.POINT), s.guide.left(), slopes)!!
            assertEquals("5a", refs(new)[0])
            assertTrue(hypot(new.route.e[0] - at.e, new.route.n[0] - at.n) < 40)
        }
    }

    @Test
    fun inEnglish() {
        slopes.hardest = 2
        val p = plan("Biela Púť", "Chopok", "Biela Púť")!!
        val words = p.turns.map { English.ski(it, it.run!!) }
        println(words)
        assertEquals("take the gondola A1 Funitel Priehyba – Chopok", words[0])
        assertTrue(words[1], Regex("get off and (go straight on to|turn (left|right|back) onto) the red piste 1a .*").matches(words[1]))
    }

    @Test
    fun theRecordingKeepsUpWithASkier() {
        val fast = Recorder(Recorder.SKIING) { _, _ -> 1500.0 }
        for (i in 0..30) fast.add(Network.EAST + i * 50.0, Network.NORTH, 1500.0, 5.0, i * 2000L, 25.0)
        assertEquals(1500.0, fast.sums().metres, 60.0)
    }
}
