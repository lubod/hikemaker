package io.github.lubod.ahoypeaks

import io.github.lubod.ahoypeaks.Guide.Signal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import kotlin.math.abs
import kotlin.math.hypot

/** Ways for the bike and rides on them. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class BikeTest {
    @Before
    fun language() = Words.use(RuntimeEnvironment.getApplication())

    private val maps = Data.maps
    private val bike = maps.bike
    private fun place(name: String) = maps.places.filter { it.name == name }.let { all -> all.firstOrNull { it.kind == Kind.START } ?: all.first() }
    private fun way(ref: String) = bike.ways.first { it.ref == ref }
    private fun ride(from: String, to: String, mountain: Boolean = false) = Plan.bike(maps, place(from), listOf(place(to)), 801, mountain)!!
    private fun whole(w: Way, back: Boolean = false) = Plan.bike(maps, Plan.end(maps, w, !back), listOf(Plan.end(maps, w, back)), 801, true)!!
    private fun clean(s: String) = s.replace(Words.GAP, ' ')
    private fun tell(p: Plan) = clean(
        "${p.from.name} – ${p.goals.last().name}: ${Words.distance(p.route.length)}, ${Words.time(p.route.minutes())}, ${p.route.climb().let { Words.climb(it.first, it.second) }}, surfaces ${bike.surfaces(p.route).map { it.toInt() }}, cars ${bike.busy(p.route).toInt()}\n" +
            "  ${p.stretches!!.joinToString(" | ") { "${it.way?.board ?: it.kind} ${Words.distance(it.metres)}" }}\n  ${p.turns.joinToString(" | ") { "${Words.distance(it.at)} ${Words.arrow(it)} ${Words.turn(it)}" }}",
    )

    @Test
    fun cycleRoutes() {
        assertTrue("${bike.ways.size}", bike.ways.size in 450..600)
        for (w in bike.ways) {
            assertTrue(w.title, w.title.isNotEmpty() && w.places.isNotEmpty() && w.edges.isNotEmpty() && w.color in 0..Bike.OTHER)
            for (k in w.edges) assertTrue(w.title, w in bike.ways(k))
            // The boards stand on their route
            for (p in w.places) assertTrue(w.title, w.edges.any { bike.network.nearestOn(it, p.e, p.n, 2.0) != null })
        }
        val magistrala = way("047")
        assertEquals("Štefánikova cyklomagistrála", magistrala.name)
        assertEquals(0, magistrala.color)
        assertEquals(100.0, magistrala.metres / 1000, 10.0)
        val board = magistrala.places[3]
        assertSame(magistrala, bike.at(board.e, board.n, 30.0).first { it.ref == "047" })
        assertTrue(bike.at(place("Téryho chata").e, place("Téryho chata").n, 50.0).isEmpty())
    }

    @Test
    fun timesOfRides() {
        // On the level, uphill and downhill, as an ordinary cyclist rides
        fun speed(slope: Double, level: Int, speed: Double) = 0.06 * 1000 / Bike.minutes(1000.0, slope * 1000, speed, level)
        assertEquals(18.0, speed(0.0, 0, 5.0), 0.1)
        assertTrue("${speed(0.06, 0, 5.0)}", speed(0.06, 0, 5.0) in 6.0..8.5)
        assertTrue("${speed(0.12, 2, 2.8)}", speed(0.12, 2, 2.8) in 3.0..4.5) // somebody will push
        assertTrue("${speed(-0.06, 0, 5.0)}", speed(-0.06, 0, 5.0) in 26.0..36.0)
        assertTrue("${speed(-0.1, 2, 2.8)}", speed(-0.1, 2, 2.8) in 10.0..15.0)
        assertTrue(speed(-0.1, 3, 1.0) < 9) // steps and places where the bike is led
    }

    @Test
    fun rides() {
        val up = ride("Starý Smokovec", "Hrebienok")
        println(tell(up))
        assertEquals(3000.0, up.route.length, 300.0)
        assertTrue(up.route.minutes() in 25.0..45.0)
        assertEquals("2864", up.stretches!!.last().way!!.ref)
        assertEquals("vľavo na modrú cyklotrasu 2864", clean(Words.turn(up.turns[0])))
        assertEquals("left onto the blue cycle route 2864", English.ride(up.turns[0], up.turns[0].stretch!!))
        // No way leads a bike to a hut among the rocks
        val hut = ride("Starý Smokovec", "Zbojnícka chata", true)
        println(tell(hut))
        assertTrue("${hut.route.after}", hut.route.after > 1500)
        assertNull("across the whole country", Plan.bike(maps, place("Marianka"), listOf(place("Starý Smokovec")), 801, true))
        val long = ride("Pezinok", "Buková")
        println(tell(long))
        assertTrue(bike.surfaces(long.route)[3] < 300)
        assertEquals(long.route.length, long.stretches!!.sumOf { it.metres }, 1.0)
        for ((a, b) in long.stretches.zipWithNext()) assertTrue(a.to == b.from && !a.goesOn(b))
    }

    /** Somebody with panniers does not want stones, and a mountain bike may have them. */
    @Test
    fun twoKindsOfBikes() {
        var trekking = 0.0
        var mountain = 0.0
        val far = ArrayList<String>()
        val villages = maps.places.filter { it.note == "Obec" }
        for (i in 0 until 40) {
            val a = villages[i * 3 % villages.size]
            val b = villages.filter { hypot(it.e - a.e, it.n - a.n) in 6000.0..16_000.0 }.let { it.getOrNull(i % maxOf(1, it.size)) } ?: continue
            val road = Plan.bike(maps, a, listOf(b), 801, false) ?: continue
            val wood = Plan.bike(maps, a, listOf(b), 801, true)!!
            trekking += bike.surfaces(road.route).drop(2).sum() / road.route.length
            mountain += bike.surfaces(wood.route).drop(2).sum() / wood.route.length
            if (road.route.length > 2.2 * hypot(a.e - b.e, a.n - b.n) + 4000) far.add("${a.name} – ${b.name} ${road.route.length.toInt()}")
        }
        println("rough: trekking $trekking, mountain $mountain, far $far")
        assertTrue("$far", far.size < 4) // over a river or over the mountains
        assertTrue(trekking * 1.5 < mountain)
    }

    /** In national parks and reserves only public roads and marked cycle routes are allowed. */
    @Test
    fun nationalParks() {
        val net = bike.network
        // Forest tracks without marks in the heart of the High Tatras and of the Slovak Paradise
        for (name in listOf("Téryho chata", "Zbojnícka chata", "Chata pri Zelenom plese", "Kláštorisko")) {
            val p = place(name)
            for (k in 0 until net.edges) if (net.nearestOn(k, p.e, p.n, 900.0) != null) assertTrue("$name: ${bike.kind(k)}", net.color(k) <= Bike.OTHER || bike.kind(k) == Bike.ROAD)
        }
    }

    @Test
    fun wholeCycleRoutes() {
        val all = bike.ways.filter { it.line.isNotEmpty() }
        assertTrue("${all.size}", all.size > 330)
        val odd = ArrayList<String>()
        for (w in all) {
            val p = whole(w)
            assertSame(w, Plan.wayOf(maps, p.goals[0])!!.first)
            val on = p.stretches!!.filter { it.way === w }.sumOf { it.metres } / p.route.length
            if (on < 0.72 || p.route.length > w.metres * 1.3 + 800 || p.route.before > 30 || p.route.after > 30) odd.add("${w.title}: ${p.route.length.toInt()} of ${w.metres.toInt()} m, on it ${(on * 100).toInt()} %")
        }
        odd.forEach(::println)
        assertTrue("${odd.size}", odd.size < 6)
        println(tell(whole(way("5224"))))
    }

    @Test
    fun alongACycleRoute() {
        val w = bike.ways.first { it.ref == "047" }
        val p = whole(w)
        assertTrue(p.route.length > 85_000)
        // The app may be closed meanwhile
        val kept = Plan.read(Plan.write(p.from, p.goals))!!
        assertEquals(p.route.length, Plan.bike(maps, kept[0], kept.drop(1), 801, true)!!.route.length, 30.0)
        // Back along the same route, and not the shortest way
        val back = Plan.bike(maps, p.goals[0], listOf(p.from), 801, true)!!
        assertEquals(p.route.length, back.route.length, 6000.0)
        assertSame(w, back.stretches!!.maxBy { it.metres }.way)
        // From the middle of it only the rest
        val half = p.route.spot(p.route.length / 2)
        val rest = Plan.bike(maps, Place(Kind.START, "", half.e, half.n, 0.0, null, 0.0, MapPage.POINT), p.goals, 801, true)!!
        assertEquals(p.route.length / 2, rest.route.length, 4000.0)
        // Around a circle the whole circle
        val round = bike.ways.filter { it.round && it.metres > 8000 }
        assertTrue(round.isNotEmpty())
        for (r in round) assertTrue(r.title, whole(r).route.length > r.metres * 0.6)
    }

    /** Rides along a route with the errors of the satellites. */
    private inner class Rider(val guide: Guide, seed: Int, val speed: Double) {
        private val random = java.util.Random(seed.toLong())
        private var de = 0.0
        private var dn = 0.0
        private var time = 1_000_000L
        val said = ArrayList<Pair<Double, Guide.Say>>()

        fun at(e: Double, n: Double, s: Double = 0.0) {
            de = de * 0.9 + random.nextGaussian() * 2.5
            dn = dn * 0.9 + random.nextGaussian() * 2.5
            time += 2000
            guide.move(e + de, n + dn, 7.0, time)?.let { said.add(s to it) }
        }

        fun ride(line: Line, from: Double, to: Double) {
            var s = from
            while (if (to > from) s < to else s > to) {
                line.spot(s).let { at(it.e, it.n, s) }
                s += if (to > from) speed * 2 else -speed * 2
            }
        }

        fun words() = said.map { (s, it) -> "%6.0f m  %s".format(s, clean(Voice.words(RuntimeEnvironment.getApplication(), it, guide.plan))) }
    }

    @Test
    fun guidedRides() {
        for ((i, p) in listOf(ride("Starý Smokovec", "Hrebienok"), ride("Pezinok", "Buková"), whole(way("5224")), whole(way("2863").takeIf { it.line.isNotEmpty() } ?: way("2866"))).withIndex()) {
            val rider = Rider(Guide(p), i, if (i == 0) 2.5 else 6.5)
            rider.ride(p.route, 0.0, p.route.length)
            if (i < 2) rider.words().take(14).forEach(::println)
            val signals = rider.said.map { it.second.signal }
            assertEquals(Signal.START, signals.first())
            assertEquals(Signal.GOAL, signals.last())
            assertTrue("${p.goals[0].name}: $signals", signals.none { it == Signal.OFF || it == Signal.WRONG })
            // Every turn is told in time, and not much sooner
            for (t in p.turns.dropLast(1)) {
                val told = rider.said.filter { (_, say) -> say.turn === t || say.next === t }
                assertTrue("${t.at} ${Words.turn(t)}", told.isNotEmpty())
                assertTrue("${t.at} ${told.map { it.first }}", told.all { (s, _) -> t.at - s in -15.0..520.0 })
            }
        }
        val first = ride("Starý Smokovec", "Hrebienok").let { Rider(Guide(it), 3, 2.5).apply { ride(it.route, 0.0, 400.0) } }.words().map { it.substringAfter("m  ") }
        assertTrue(first[0], Regex("Do cieľa je to 3(,\\d)? kilomet\\S+, asi \\d+ minút\\. Vyraz na \\S+, po červenej cyklotrase 007\\.").matches(first[0]))
        assertEquals("Teraz vľavo na modrú cyklotrasu 2864.", first.first { it.startsWith("Teraz") })
    }

    @Test
    fun astrayAndBack() {
        val p = ride("Pezinok", "Buková")
        val rider = Rider(Guide(p), 5, 6.0)
        rider.ride(p.route, 0.0, 12_000.0)
        val at = p.route.spot(12_000.0)
        val way = p.heading(11_900.0, 12_000.0) + Math.PI / 2
        rider.said.clear()
        for (k in 1..30) rider.at(at.e + Math.sin(way) * k * 12, at.n + Math.cos(way) * k * 12)
        assertEquals(listOf(Signal.OFF), rider.said.map { it.second.signal })
        for (k in 30 downTo 0) rider.at(at.e + Math.sin(way) * k * 12, at.n + Math.cos(way) * k * 12)
        assertTrue(rider.said.any { it.second.signal == Signal.BACK })
        rider.said.clear()
        // The wrong direction
        rider.ride(p.route, 12_000.0, 11_500.0)
        assertTrue("${rider.said.map { it.second.signal }}", rider.said.any { it.second.signal == Signal.WRONG })
    }

    @Test
    fun tipsForRides() {
        for (range in Range.entries) for (mountain in listOf(false, true)) {
            val t = System.nanoTime()
            val found = Tips(maps, 801, true, mountain).around(range)
            println(clean("$range ${if (mountain) "mountain" else "trekking"} ${(System.nanoTime() - t) / 1_000_000} ms: " + found.joinToString { "${it.way?.title ?: "${it.from!!.name} › ${it.to.name}"} ${Words.time(it.minutes)} ${Words.distance(it.metres)}" }))
            assertTrue("$range", found.size >= 4)
            assertTrue("$range", found.count { it.way != null } in 1..3)
            for (f in found) assertTrue(f.to.name, f.minutes in 20.0..240.0)
        }
        val winter = Tips(maps, 115, true, true).around(Range.TATRY)
        for (t in winter) assertTrue(t.to.name, Plan.bike(maps, t.from!!, listOf(t.to), 115, true)!!.route.high < 901)
        // In the winter somebody high up gets more than one idea
        val high = place("Starý Smokovec")
        val cold = Tips(maps, 102, true).from(Place(Kind.START, "", high.e, high.n, 0.0, null, 0.0, MapPage.POINT))
        println("winter in Smokovec: " + cold.joinToString { "${it.way?.title ?: it.to.name} ${Words.time(it.minutes)}" })
        assertTrue("${cold.size}", cold.size >= 2)
        val home = place("Pezinok")
        val near = Tips(maps, 801, true).from(Place(Kind.START, "", home.e, home.n, 0.0, null, 0.0, MapPage.POINT))
        println(near.joinToString { "${it.way?.title ?: it.to.name} ${it.from?.name}" })
        assertTrue(near.size >= 4)
        // A ride to a place begins in a village that is not next to it
        val start = Tips(maps, 801, true).start(place("Hrebienok"))!!
        assertNotNull(start)
        println("to Hrebienok from ${start.name}")
    }

    @Test
    fun savedRides() {
        val folder = java.nio.file.Files.createTempDirectory("rides").toFile()
        val hikes = Hikes(folder)
        val r = Recorder(Recorder.RIDING) { _, _ -> 200.0 }
        // Downhill at sixty kilometres an hour
        for (i in 0..60) r.add(200_000.0 + i * 33.4, 5_350_000.0, 200.0, 5.0, 1_000_000L + i * 2000, 16.7)?.let { hikes.append(it, r.sums().points == 1) }
        assertEquals(2000.0, r.sums().metres, 120.0)
        assertEquals(Sport.BIKE, hikes.finish(Sport.BIKE) { "Jazda" }!!.sport)
        assertEquals(Sport.BIKE, hikes.all().single().sport)
        folder.deleteRecursively()
    }
}
