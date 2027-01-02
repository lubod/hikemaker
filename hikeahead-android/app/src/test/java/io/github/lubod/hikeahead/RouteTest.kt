package io.github.lubod.hikeahead

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.hypot

/** Ways over the real network of marked trails. */
class RouteTest {
    companion object {
        private val assets = File("src/main/assets")
        val network by lazy { Network(assets.resolve("map/network.dat").readBytes()) }
        private val places by lazy { Place.read(assets.resolve("places.tsv").readText()) }

        fun place(name: String, note: String = "") = places.first { it.name == name && it.kind != Kind.PEAK && note in it.note }
        fun peak(name: String) = places.first { it.name == name && it.kind == Kind.PEAK }
        fun route(a: Place, b: Place) = network.route(a.e, a.n, b.e, b.n)
    }

    private fun tell(what: String, r: Route): String {
        val (up, down) = r.climb()
        return "$what: %.1f km, %d:%02d h, up %.0f, down %.0f, aids %s, %d points, %s".format(r.length / 1000, r.minutes().toInt() / 60, r.minutes().toInt() % 60, up, down, r.aids, r.size,
            r.stops(places, network.posts).joinToString { "${it.name} ${it.minutes.toInt()}" })
    }

    @Test
    fun knownHikes() {
        // From the signs: kilometres, minutes, climb
        class Known(val a: Place, val b: Place, val km: ClosedFloatingPointRange<Double>, val minutes: ClosedFloatingPointRange<Double>, val up: ClosedFloatingPointRange<Double>)
        for (k in listOf(
            Known(place("Štrbské Pleso"), place("Chata pri Popradskom plese"), 3.0..6.0, 60.0..110.0, 150.0..330.0),
            Known(place("Chata pri Popradskom plese"), peak("Rysy"), 5.0..8.5, 150.0..260.0, 980.0..1120.0),
            Known(place("Hrebienok"), place("Téryho chata"), 4.0..7.0, 110.0..180.0, 700.0..850.0),
            Known(peak("Chopok"), peak("Ďumbier"), 3.5..6.0, 60.0..130.0, 150.0..320.0),
            Known(place("Marianka"), place("Pajštún"), 3.0..9.0, 60.0..170.0, 200.0..480.0),
            Known(place("Podlesok"), place("Kláštorisko"), 4.0..10.0, 70.0..220.0, 250.0..620.0),
        )) {
            val r = route(k.a, k.b)
            assertNotNull("${k.a.name} - ${k.b.name}", r)
            val said = tell("${k.a.name} - ${k.b.name}", r!!)
            println(said)
            assertTrue(said, r.length / 1000 in k.km && r.minutes() in k.minutes && r.climb().first in k.up)
            val back = route(k.b, k.a)!!
            println("   " + tell("back", back))
            // The line is whole and joins both places
            for (i in 1 until r.size) assertTrue("$said: a gap of ${r.at[i] - r.at[i - 1]} m", r.at[i] - r.at[i - 1] < 400)
            assertTrue(said, hypot(r.e[0] - k.a.e, r.n[0] - k.a.n) <= r.before + 1 && hypot(r.e.last() - k.b.e, r.n.last() - k.b.n) <= r.after + 1)
        }
    }

    @Test
    fun gorgesAreWalkedOnlyUp() {
        val low = place("Suchá Belá, dolný koniec")
        val top = place("Suchá Belá, horný koniec")
        val up = route(low, top)!!
        val down = route(top, low)!!
        println(tell("up", up))
        println(tell("down", down))
        assertTrue("${up.length}", up.length < 5000 && 3 in up.aids)
        assertTrue("${down.length}", down.length > up.length + 500 && 3 !in down.aids)
        // Priečne sedlo may be crossed both ways
        assertEquals(route(place("Téryho chata"), place("Zbojnícka chata"))!!.length, route(place("Zbojnícka chata"), place("Téryho chata"))!!.length, 50.0)
    }

    @Test
    fun trailsClosedInWinter() {
        val rysy = route(place("Chata pri Popradskom plese"), peak("Rysy"))!!.closed
        println(rysy.map { (p, d) -> "${p.from} ${p.to} $d" })
        val (period, metres) = rysy.entries.maxBy { it.value }.toPair()
        assertEquals(1101, period.from)
        assertEquals(531, period.to)
        assertTrue("$metres", metres > 3000)
        for ((day, holds) in listOf(101 to true, 531 to true, 601 to false, 1031 to false, 1101 to true, 1231 to true)) assertEquals("$day", holds, period.holds(day))
        assertTrue(!Network.Period(401, 615).holds(1101) && Network.Period(401, 615).holds(415))
        for (r in listOf(route(place("Hrebienok"), place("Zamkovského chata")), route(peak("Chopok"), peak("Ďumbier")), route(place("Marianka"), place("Pajštún")))) {
            assertTrue("${r!!.closed.values}", r.closed.values.sum() < 30)
        }
        // The red trail from Štrbské Pleso is closed in winter and the road is not
        val a = place("Štrbské Pleso")
        val b = place("Chata pri Popradskom plese")
        val summer = network.route(a.e, a.n, b.e, b.n, 801)!!
        val winter = network.route(a.e, a.n, b.e, b.n, 115)!!
        println(tell("summer", summer))
        println(tell("winter", winter))
        assertEquals(route(a, b)!!.length, summer.length, 0.1)
        assertTrue("${summer.closed.values}", summer.closed.values.sum() > 1000)
        assertTrue("${winter.closed.values}", winter.closed.values.sum() < 100)
        assertTrue(winter.minutes() > summer.minutes() && winter.minutes() < 2 * summer.minutes())
        // No other way leads to Rysy
        assertEquals(5400.0, network.route(b.e, b.n, peak("Rysy").e, peak("Rysy").n, 115)!!.length, 300.0)
    }

    @Test
    fun partsOfOneTrailAndNoWay() {
        val r = route(place("Hrebienok"), place("Téryho chata"))!!
        val a = r.spot(1000.0)
        val b = r.spot(1300.0)
        assertEquals(300.0, network.route(a.e, a.n, b.e, b.n)!!.length, 15.0)
        assertEquals(300.0, network.route(b.e, b.n, a.e, a.n)!!.length, 15.0)
        assertEquals(0.0, network.route(a.e, a.n, a.e, a.n)!!.length, 1.0)
        val far = place("Marianka")
        assertNull(network.route(a.e, a.n, far.e, far.n))
        // What is left of the way, also when its end lies near the start
        val whole = route(place("Hrebienok"), place("Téryho chata"))!! + route(place("Téryho chata"), place("Hrebienok"))!!
        val half = whole.length / 2
        val s = whole.spot(half + 1500)
        assertEquals(half - 1500, whole.nearest(s.e, s.n, half - 1500).first, 60.0)
        assertEquals(half + 1500, whole.nearest(s.e, s.n, half + 1400).first, 60.0)
        assertEquals(whole.minutes(), whole.timeAt(half) + whole.minutes(half), 1e-6)
    }

    @Test
    fun smallErrorsAreNoClimb() {
        val climb = Climb()
        for (i in 0 until 1000) climb.add(500.0 + i % 3)
        assertEquals(0.0, climb.up, 0.1)
        for (i in 0..100) climb.add(500.0 + i)
        for (i in 100 downTo 50) climb.add(500.0 + i)
        assertEquals(100.0, climb.up, 5.0)
        assertEquals(50.0, climb.down, 5.0)
    }
}
