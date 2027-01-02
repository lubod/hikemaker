package io.github.lubod.ahoypeaks

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import kotlin.math.hypot

/** Walking times from many places at once, the nearest trailheads and the tips. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class TipsTest {
    @org.junit.Before
    fun language() = Words.use(org.robolectric.RuntimeEnvironment.getApplication())

    private val network = Data.maps.network

    /** The times are the same as those of the routes. */
    @Test
    fun timesAgreeWithRoutes() {
        val from = listOf("Hrebienok", "Štrbské Pleso", "Podlesok", "Marianka").map(RouteTest::place)
        val reach = network.Reach(from, 300.0, 0)
        var checked = 0
        for (p in Data.places.filter { it.kind == Kind.HUT || it.kind == Kind.WATER }) {
            val spot = network.nearest(p.e, p.n, 100.0) ?: continue
            val (first, minutes) = reach.to(spot) ?: continue
            if (minutes > 400) continue
            val route = network.route(from[first].e, from[first].n, p.e, p.n)!!
            assertEquals("${from[first].name} – ${p.name}", route.minutes(), minutes, 0.5 + route.minutes() * 0.01)
            // No other start is nearer
            for (other in from) network.route(other.e, other.n, p.e, p.n)?.let { assertTrue("${other.name} – ${p.name}", it.minutes() > minutes - 1 - minutes * 0.01) }
            checked++
        }
        assertTrue("$checked", checked > 60)
    }

    @Test
    fun trailheads() {
        val tips = Tips(Data.maps, 815)
        for ((goal, starts) in mapOf(
            "Téryho chata" to setOf("Hrebienok"), "Popradské pleso" to setOf("Popradské pleso, zastávka", "Štrbské Pleso"), "Pajštún" to setOf("Borinka", "Stupava", "Marianka"),
            "Kláštorisko" to setOf("Podlesok", "Čingov", "Hrabušice", "Letanovce"),
        )) {
            val p = Data.places.first { it.name == goal }
            val start = tips.start(p)!!
            println("$goal: ${start.name}, ${Words.time(network.route(start.e, start.n, p.e, p.n)!!.minutes())}")
            if (goal == "Téryho chata") assertTrue(start.name, start.name in starts)
        }
        // A trailhead is reached from another one
        val self = RouteTest.place("Hrebienok")
        assertTrue(tips.start(self)!!.let { hypot(it.e - self.e, it.n - self.n) > 700 })
    }

    @Test
    fun tipsForEveryRange() {
        for (day in intArrayOf(815, 102)) for (r in Range.entries) {
            val from = System.nanoTime()
            val found = Tips(Data.maps, day).around(r)
            println("$day $r ${(System.nanoTime() - from) / 1_000_000} ms: " + found.joinToString { "${it.from!!.name} – ${it.to.name} ${Words.time(it.minutes)} ${Words.distance(it.metres)}" })
            assertTrue("$day $r ${found.size}", found.size >= 4)
            assertEquals(found.size, found.map { it.to.name }.toSet().size)
            assertTrue("A river is nothing to walk to", found.none { it.to.name == "Poprad" })
            for (t in found) {
                assertTrue("${t.to.name} ${t.minutes}", t.minutes in 25.0..260.0)
                assertTrue(r.of(Data.land).any { it.away(t.to.e, t.to.n) == 0.0 })
                val way = network.route(t.from!!.e, t.from.n, t.to.e, t.to.n, day)!!
                assertTrue("${t.to.name} is closed", way.closed.none { (period, metres) -> period.holds(day) && metres > 30 })
                if (day == 102) assertTrue("${t.to.name} in winter", way.high <= 1500 && way.aids.isEmpty())
            }
        }
        val here = RouteTest.place("Hrebienok").let { Place(Kind.START, "", it.e, it.n, 0.0, null, 0.0, MapPage.POINT) }
        val near = Tips(Data.maps, 815).from(here)
        println(near.joinToString { "${it.to.name} ${Words.time(it.minutes)}" })
        assertTrue(near.size >= 4 && near.all { it.from == null })
    }
}
