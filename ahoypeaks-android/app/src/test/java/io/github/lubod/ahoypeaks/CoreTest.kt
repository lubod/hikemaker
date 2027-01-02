package io.github.lubod.ahoypeaks

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/** The real data of the maps, read once for all tests. */
object Data {
    private val files = Files { path -> listOf("src/main/assets", System.getProperty("land")).map { File(it, path) }.first { it.exists() }.readBytes() }
    /** All the detailed heights, as if they had been downloaded. */
    val packs by lazy { packs(File(System.getProperty("packs")!!)) }
    val maps by lazy { Maps(files, packs::read) }
    /** As in a phone where nothing has been downloaded. */
    val bare by lazy { Maps(files) { _, _ -> null } }

    fun packs(folder: File, server: String = "http://localhost:1") = Packs(folder, files.read("packs.json").toString(Charsets.UTF_8), server)
    val land get() = maps.land
    val places get() = maps.places
    private val looks = HashMap<String, Panorama>()

    fun place(name: String) = places.first { it.name == name }

    @Synchronized
    fun from(name: String): Panorama = looks.getOrPut(name) { place(name).let { Panorama.look(land, places, it.e, it.n, true)!! } }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class CoreTest {
    @org.junit.Before
    fun language() = Words.use(org.robolectric.RuntimeEnvironment.getApplication())

    @Test
    fun coordinatesAgreeWithTheMapTools() {
        // Made by latlon_to_utm34n of ahoypeaks-godot/tools/build_tatry_route.py
        for ((lat, lon, e, n) in KNOWN) {
            val p = Utm.fromDegrees(lat, lon)
            assertEquals(e, p.e, 0.05)
            assertEquals(n, p.n, 0.05)
            val (la, lo) = Utm.toDegrees(p.e, p.n)
            assertEquals(lat, la, 1e-7)
            assertEquals(lon, lo, 1e-7)
        }
    }

    @Test
    fun convergenceIsTheTurnOfTheGrid() {
        for ((lat, lon) in listOf(49.16 to 20.13, 48.9 to 19.2, 49.0 to 20.9, 48.25 to 17.06)) {
            val a = Utm.fromDegrees(lat, lon)
            val b = Utm.fromDegrees(lat + 0.001, lon) // straight to the true north
            assertEquals(-atan2(b.e - a.e, b.n - a.n), Utm.convergence(lat, lon), 1e-5)
        }
    }

    @Test
    fun heightsOfSummits() {
        for ((name, height) in listOf("Gerlachovský štít" to 2654, "Kriváň" to 2494, "Chopok" to 2024, "Kráľova hoľa" to 1946, "Rysy" to 2503)) {
            val p = Data.place(name)
            Data.land.prepare(p.e, p.n)
            assertEquals(name, height.toDouble(), Data.land.height(p.e, p.n), 6.0)
            // From afar a summit may be a bit higher, never lower
            val rough = Data.land.height(p.e, p.n, true) - Data.land.height(p.e, p.n)
            assertTrue("$name from afar: $rough", rough > -6 && rough < 15)
        }
        for ((name, height) in listOf("Záruby" to 768, "Devínska Kobyla" to 514, "Kamzík" to 439, "Veľká homoľa" to 709, "Bradlo" to 543)) {
            val p = Data.places.first { it.name == name && it.kind == Kind.PEAK && it.e < 250000 && it.n < 5420000 }
            Data.land.prepare(p.e, p.n)
            assertEquals(name, height.toDouble(), Data.land.height(p.e, p.n), 4.0)
        }
        // Between the maps and beyond them
        val liptov = Utm.fromDegrees(49.083, 19.612)
        assertEquals(575.0, Data.land.height(liptov.e, liptov.n), 40.0)
        val vienna = Utm.fromDegrees(48.21, 16.37)
        assertTrue(Data.land.height(vienna.e, vienna.n).isNaN())
        assertFalse(Data.land.covers(vienna.e, vienna.n))
    }

    @Test
    fun whatIsSeenFromStrbskePleso() {
        val seen = Data.from("Štrbské pleso").seen.associateBy { it.place.name }
        for (name in listOf("Patria", "Satan", "Vysoká", "Končistá", "Gánok", "Kriváň", "Predné Solisko")) assertTrue("$name is hidden", name in seen)
        for (name in listOf("Lomnický štít", "Rysy", "Chata pod Rysmi", "Ľadový štít")) assertFalse("$name is seen through a mountain", name in seen)
        val patria = seen.getValue("Patria")
        assertEquals(Math.toRadians(8.0), atan2(patria.east, patria.north), Math.toRadians(12.0))
        val order = Data.from("Štrbské pleso").seen.map { it.place.name }
        assertTrue(order.take(20).toString(), order.indexOf("Patria") < 12)
    }

    @Test
    fun whatIsSeenFromChopok() {
        val view = Data.from("Chopok")
        val seen = view.seen.map { it.place }
        for (name in listOf("Kriváň", "Gerlachovský štít", "Ďumbier", "Veľký Choč", "Dereše", "Baranec")) assertTrue("$name is hidden", Data.place(name) in seen)
        // All of the most remarkable ones are real mountains, not knolls nearby
        assertTrue(view.seen.take(12).map { it.place.name }.toString(), view.seen.take(12).all { it.place.height > 1200 })
    }

    @Test
    fun summitsStandOnTheOutline() {
        // A summit on the skyline must touch it: the same land is seen by both ways of looking
        var checked = 0
        for (from in listOf("Chopok", "Štrbské pleso", "Rysy", "Kráľova hoľa")) {
            val view = Data.from(from)
            for (s in view.seen.filter { it.place.kind == Kind.PEAK && it.distance > 1500 }.take(40)) {
                val c = ((atan2(s.east, s.north) / (2 * PI) + 1) % 1 * Panorama.COLUMNS).toInt()
                val lines = (view.first[c] until view.first[c + 1]).map { view.left[it].toDouble() } + view.skyline[c].toDouble()
                val miss = lines.minOf { abs(it - s.slope) }
                if (Math.toDegrees(miss) < 0.35) checked++ else println("$from: ${s.place.name} is ${Math.toDegrees(miss)} degrees from a line")
            }
        }
        assertTrue("only $checked of 160", checked > 125)
    }

    @Test
    fun phoneLooksWhereItPoints() {
        for (quarters in 0..3) for (azimuth in listOf(0.0, 75.0, 190.0, 300.0)) for (pitch in listOf(-30.0, 0.0, 20.0)) {
            val heading = Heading()
            val phone = held(azimuth, pitch, quarters)
            heading.onGyro(turnedNorth(phone, 1.1))
            heading.onCompass(phone, 1)
            heading.toGrid = Math.toRadians(7.0)
            val gaze = Gaze()
            heading.fill(gaze, quarters)
            assertEquals(0.0, Math.toDegrees(Heading.wrap(gaze.azimuth - Math.toRadians(azimuth + 7))), 0.01)
            assertEquals(pitch, Math.toDegrees(gaze.pitch), 0.01)
            assertEquals("the horizon is level", 0.0, gaze.right[2], 1e-6)
            assertTrue("the sky is up", gaze.up[2] > 0.5)
        }
    }

    @Test
    fun compassErrorStaysOutAfterAligning() {
        val heading = Heading()
        val gaze = Gaze()
        fun azimuth(): Double { heading.fill(gaze, 0); return Math.toDegrees(gaze.azimuth) }
        var time = 0L
        fun run(seconds: Int, truth: Double, error: Double) = repeat(seconds * 50) {
            time += 20_000_000
            heading.onGyro(held(truth - 40, 0.0, 0))
            heading.onCompass(held(truth + error, 0.0, 0), time)
        }
        run(10, 90.0, 12.0)
        assertEquals(102.0, azimuth(), 0.1)
        heading.held = true
        heading.correction -= Math.toRadians(12.0)
        run(5, 90.0, 30.0) // the compass goes mad while the finger works
        assertEquals(90.0, azimuth(), 0.1)
        heading.held = false
        heading.aligned = true
        run(20, 90.0, 30.0)
        assertEquals(90.0, azimuth(), 1.5)
        run(5, 120.0, 30.0) // the gyroscope follows the phone at once
        assertEquals(120.0, azimuth(), 2.0)
    }

    @Test
    fun lensAngles() {
        // 4:3 sensor of 4000 x 3000 pixels, focal length 3000: a screen of 20:9 shows its whole longer side
        val f = Lens.inView(3000.0, 4000, 3000, 4.0 / 3, 1080, 2400)
        assertEquals(3000.0 * 2400 / 4000, f, 1e-6)
        assertEquals(f, Lens.inView(3000.0, 4000, 3000, 4.0 / 3, 2400, 1080), 1e-6)
        // A squarer one shows the whole shorter side
        assertEquals(3000.0 * 2000 / 3000, Lens.inView(3000.0, 4000, 3000, 4.0 / 3, 2000, 2200), 1e-6)
        assertEquals(1200 / kotlin.math.tan(Math.toRadians(32.5)), Lens.forAngle(65.0, 1080, 2400), 1e-6)
    }

    @Test
    fun nearestTrail() {
        val p = Data.place("Chopok")
        val spot = Data.maps.network.nearest(p.e, p.n, 2000.0)!!
        val trail = spot.edge
        val away = spot.away
        assertTrue("${Data.maps.network.name(trail)} $away", away < 60)
        assertEquals(null, Data.maps.network.nearest(p.e + 60000, p.n - 40000, 2000.0))
    }

    @Test
    fun words() {
        assertEquals("2\u00A0655\u00A0m", Words.metres(2655))
        assertEquals("−40\u00A0m", Words.metres(-40))
        assertEquals("350\u00A0m", Words.distance(348.0))
        assertEquals("6,3\u00A0km", Words.distance(6310.0))
        assertEquals("27\u00A0km", Words.distance(27400.0))
        assertEquals("SV", Words.side(Math.toRadians(45.0)))
        assertEquals("S", Words.side(Math.toRadians(-10.0)))
        assertEquals("SZ", Words.side(Math.toRadians(-45.0)))
        assertEquals(350, Words.degrees(Math.toRadians(-10.0)))
        assertTrue(Place.plain("Ľadový štít") == "ladovy stit")
    }

    @Test
    fun everyPlaceLiesOnTheLand() {
        assertTrue(Data.places.size > 6000)
        assertEquals(Data.places.size, Data.places.count { Data.land.covers(it.e, it.n) })
        assertTrue(Data.places.all { it.name.isNotBlank() && it.ground > 50 })
        assertTrue(Data.places.all { hypot(it.e - 430000, it.n - 5430000) < 140000 || hypot(it.e - 233840, it.n - 5378340) < 110000 })
    }

    companion object {
        private class Known(val lat: Double, val lon: Double, val e: Double, val n: Double) {
            operator fun component1() = lat
            operator fun component2() = lon
            operator fun component3() = e
            operator fun component4() = n
        }

        private val KNOWN = listOf<Known>(
            Known(49.164, 20.134, 436867.144, 5446048.132),
            Known(48.9436, 19.5903, 396776.029, 5422143.735),
            Known(48.946, 20.385, 454968.856, 5421635.136),
            Known(49.5731, 19.5294, 393677.955, 5492206.556),
            Known(48.5, 18.7, 330100.258, 5374430.243),
            Known(48.248, 17.062, 207679.484, 5351365.063),
        )

        /** Matrix of a phone whose camera looks to an azimuth, with the screen turned by quarters; the picture is level. */
        fun held(azimuth: Double, pitch: Double, quarters: Int): FloatArray {
            val a = Math.toRadians(azimuth)
            val p = Math.toRadians(pitch)
            val right = doubleArrayOf(cos(a), -sin(a), 0.0)
            val up = doubleArrayOf(-sin(a) * sin(p), -cos(a) * sin(p), cos(p))
            val back = doubleArrayOf(-sin(a) * cos(p), -cos(a) * cos(p), -sin(p))
            // With ROTATION_90 the phone is turned to the left: its top points to the left and its right side up
            val x = when (quarters) { 0 -> right; 1 -> up; 2 -> right.neg(); else -> up.neg() }
            val y = when (quarters) { 0 -> up; 1 -> right.neg(); 2 -> up.neg(); else -> right }
            return FloatArray(9) { i -> (if (i % 3 == 0) x else if (i % 3 == 1) y else back)[i / 3].toFloat() }
        }

        private fun DoubleArray.neg() = DoubleArray(size) { -this[it] }

        /** The same phone in a world whose north is somewhere else. */
        fun turnedNorth(m: FloatArray, angle: Double): FloatArray {
            val c = cos(angle)
            val s = sin(angle)
            return FloatArray(9) { i ->
                when (i / 3) {
                    0 -> (m[i] * c - m[i + 3] * s).toFloat()
                    1 -> (m[i - 3] * s + m[i] * c).toFloat()
                    else -> m[i]
                }
            }
        }
    }

    /** Every story belongs to a place and can be read. */
    @Test
    fun storiesBelongToPlaces() {
        val places = Data.places.filter { Data.maps.facts.has(it) }
        val lines = File("src/main/assets/facts.tsv").readLines()
        assertEquals(lines.sumOf { it.split('\t')[1].split(';').size }, places.size)
        for (p in places) {
            val s = Data.maps.facts[p]!!
            assertTrue("${s.title}: ${s.parts}", s.short.length > 10 && s.parts.none { (head, body) -> "|" in head + body || "{{" in body || "[[" in body || "<" in body })
        }
        for (name in listOf("Gerlachovský štít", "Téryho chata", "Marianka", "Pajštún", "Stratenská jaskyňa", "Chopok")) assertTrue(name, places.any { it.name == name })
    }
}
