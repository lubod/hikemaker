package io.github.lubod.ahoypeaks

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
import java.io.File
import java.util.Locale
import java.util.Random
import kotlin.math.abs
import kotlin.math.hypot

/** Ways from files of other programs. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk")
class TrackTest {
    private val maps = Data.maps

    @Before
    fun folder() {
        Words.use(RuntimeEnvironment.getApplication())
        maps.tracks = Tracks(File(RuntimeEnvironment.getApplication().filesDir, "tracks"))
    }

    private fun clean(s: String) = s.replace(Words.GAP, ' ')
    private fun place(name: String) = Data.place(name)
    private fun read(text: String, file: String = "") = Gpx.read(text.byteInputStream(), file)

    companion object {
        /** A file as another program would write it: a point every few metres, `noise` metres beside the way. */
        fun gpx(line: Line, step: Double, noise: Double, name: String = "Skúška", type: String? = null, heights: Boolean = true): String = buildString {
            val r = Random(7)
            append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"test\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>$name</name>${if (type == null) "" else "<type>$type</type>"}<trkseg>\n")
            var s = 0.0
            var de = 0.0
            var dn = 0.0
            while (true) {
                val p = line.spot(s)
                // The errors of the satellites change slowly
                de = de * 0.9 + r.nextGaussian() * noise * 0.43
                dn = dn * 0.9 + r.nextGaussian() * noise * 0.43
                val (lat, lon) = Utm.toDegrees(p.e + de, p.n + dn)
                append(String.format(Locale.ROOT, "<trkpt lat=\"%.6f\" lon=\"%.6f\">%s</trkpt>\n", lat, lon, if (heights) String.format(Locale.ROOT, "<ele>%.1f</ele>", p.h + 43 + r.nextGaussian() * 4) else ""))
                if (s >= line.length) break
                s = minOf(line.length, s + step)
            }
            append("</trkseg></trk></gpx>")
        }
    }

    private fun opened(text: String): Track = read(text).let { c -> maps.tracks!!.add(Track.of(maps.land, c.ways[0], c.marks)!!) }

    private fun follow(t: Track, bike: Boolean = false, back: Boolean = false): Plan {
        val from = Plan.end(maps, t, !back)
        val to = listOf(Plan.end(maps, t, back))
        return (if (bike) Plan.bike(maps, from, to, 801, false) else Plan.make(maps, from, to, 801))!!
    }

    @Test
    fun whatIsInAFile() {
        val c = read("""<?xml version="1.0"?><gpx:gpx xmlns:gpx="http://www.topografix.com/GPX/1/0" version="1.0"><gpx:metadata><gpx:name>Celý súbor</gpx:name></gpx:metadata>
            <gpx:wpt lat="49.1" lon="20.2"><gpx:ele>1000</gpx:ele><gpx:name>Most &amp; lavica</gpx:name></gpx:wpt>
            <gpx:trk><gpx:name>Prvý
               deň</gpx:name><gpx:type>Mountain Biking</gpx:type><gpx:trkseg><gpx:trkpt lat="49.10" lon="20.20"><gpx:ele>1000.5</gpx:ele></gpx:trkpt><gpx:trkpt lat="49.11" lon="20.20"/></gpx:trkseg>
            <gpx:trkseg><gpx:trkpt lat="49.12" lon="20.20"/><gpx:trkpt lat="x" lon="20.20"/><gpx:trkpt lat="95" lon="20.20"/></gpx:trkseg></gpx:trk>
            <gpx:trk><gpx:trkseg><gpx:trkpt lat="49.2" lon="20.2"/><gpx:trkpt lat="49.3" lon="20.2"/></gpx:trkseg></gpx:trk>
            <gpx:rte><gpx:rtept lat="49.2" lon="20.2"/><gpx:rtept lat="49.3" lon="20.2"/></gpx:rte></gpx:gpx>""")
        assertEquals(listOf("Prvý deň", "Celý súbor"), c.ways.map { it.name })
        assertEquals(listOf(Sport.BIKE, null), c.ways.map { it.sport })
        assertEquals(3, c.ways[0].latitude.size)
        assertEquals(1000.5f, c.ways[0].height[0])
        assertTrue(c.ways[0].height[1].isNaN())
        assertEquals("Most & lavica", c.marks.single().name)
        // Without a track there is the route, with its named points
        val r = read("<gpx><rte><rtept lat='49.2' lon='20.2'><name>Chata</name></rtept><rtept lat='49.3' lon='20.2'/></rte></gpx>", "moja trasa")
        assertEquals("moja trasa", r.ways.single().name)
        assertEquals("Chata", r.marks.single().name)
        assertEquals(0, read("<gpx><wpt lat='49.2' lon='20.2'><name>Chata</name></wpt></gpx>").ways.size)
    }

    @Test
    fun whatIsNoFileForUs() {
        for (text in listOf("", "hello", "<kml><Document/></kml>", "<html><body>gpx</body></html>", "<gpx><trk><trkseg><trkpt lat='49.1' lon='20.2'/>", "PK\u0003\u0004\u0000\u0000", "{\"a\":1}")) {
            assertTrue(text, runCatching { read(text) }.isFailure)
        }
        // Entities that would grow to gigabytes
        val bomb = "<!DOCTYPE gpx [<!ENTITY a \"aaaaaaaaaa\">" + (1..9).joinToString("") { "<!ENTITY ${'a' + it} \"${"&${'a' + it - 1};".repeat(10)}\">" } + "]><gpx><trk><name>&j;</name><trkseg><trkpt lat='49.1' lon='20.2'/><trkpt lat='49.2' lon='20.2'/></trkseg></trk></gpx>"
        runCatching { read(bomb) }.onSuccess { c -> assertTrue(c.ways.all { it.name.length <= 80 }) }
        // A file of somebody's disk must not get into the name
        runCatching { read("<!DOCTYPE gpx [<!ENTITY a SYSTEM \"file:///etc/passwd\">]><gpx><trk><name>x&a;</name><trkseg><trkpt lat='49.1' lon='20.2'/><trkpt lat='49.2' lon='20.2'/></trkseg></trk></gpx>") }.onSuccess { c -> assertTrue("root" !in c.ways[0].name) }
        // The Alps and Spain are on other maps
        for ((lat, lon) in listOf(46.5 to 8.0, 40.0 to -3.0, -45.0 to 170.0)) assertNull(Track.of(maps.land, read("<gpx><trk><trkseg><trkpt lat='$lat' lon='$lon'/><trkpt lat='${lat + 0.1}' lon='$lon'/></trkseg></trk></gpx>").ways[0], emptyList()))
    }

    /** The same hike planned by the app and followed from a file with the errors of the satellites. */
    @Test
    fun theSameHikeFromAFile() {
        for ((from, to) in listOf("Hrebienok" to "Téryho chata", "Štrbské Pleso" to "Rysy", "Podlesok" to "Kláštorisko", "Pezinok" to "Kamzík", "Čertovica" to "Ďumbier")) {
            val plan = Plan.make(maps, place(from), listOf(place(to)), 801)!!
            val t = System.nanoTime()
            val p = follow(opened(gpx(plan.route, 8.0, 6.0)))
            val ms = (System.nanoTime() - t) / 1_000_000
            val right = (1 until p.route.size).sumOf { i -> if (p.route.edgeAt(i) >= 0) p.route.at[i] - p.route.at[i - 1] else 0.0 } / p.route.length
            fun turns(p: Plan) = p.turns.joinToString { "${it.at.toInt()} ${Words.turn(it)}" }
            println("$from › $to, $ms ms, ${(right * 100).toInt()} % on trails\n  ${clean(Words.distance(plan.route.length))} ${clean(Words.time(plan.route.minutes()))} ${plan.route.climb().first.toInt()} m: ${turns(plan)}\n  ${clean(Words.distance(p.route.length))} ${clean(Words.time(p.route.minutes()))} ${p.route.climb().first.toInt()} m: ${turns(p)}")
            assertEquals("$from › $to", plan.route.length, p.route.length, plan.route.length * 0.05)
            assertEquals("$from › $to", plan.route.minutes(), p.route.minutes(), plan.route.minutes() * 0.12)
            assertEquals("$from › $to", plan.route.climb().first, p.route.climb().first, 60 + plan.route.climb().first * 0.1)
            assertTrue("$from › $to ${right}", right > 0.95)
            assertEquals(plan.route.aids, p.route.aids)
            // No turn of the app may be missing where the way bends
            bends("$from › $to", plan, p)
        }
    }

    private fun bends(name: String, plan: Plan, p: Plan) {
        // Over a crossing with two corners the way goes on straight
        fun bend(at: Double) = Heading.wrap(plan.heading(at + 15, at + 50) - plan.heading(at - 50, at - 15))
        // A way that comes from behind leads nobody away
        val junctions = plan.route.net.junctions(plan.route)
        fun ahead(at: Double) = junctions.any { j -> abs(plan.route.at[j.i] - at) < 20 && j.others.any { abs(Heading.wrap(it - plan.heading(at - 30, at - 5))) < 2.2 } }
        for (a in plan.turns.filter { it.goal == null && it.at in 60.0..plan.route.length - 60 && abs(it.angle) > 0.8 && abs(bend(it.at)) > 0.8 && ahead(it.at) }) {
            val here = plan.route.spot(a.at)
            assertTrue("$name at ${a.at}", p.turns.any { t -> p.route.spot(t.at).let { hypot(it.e - here.e, it.n - here.n) } < 50 && t.angle * bend(a.at) > 0 })
        }
    }

    @Test
    fun aRideFromAFile() {
        for ((from, to) in listOf("Pezinok" to "Modra", "Starý Smokovec" to "Hrebienok", "Stupava" to "Marianka")) {
            val plan = Plan.bike(maps, place(from), listOf(place(to)), 801, false)!!
            val t = System.nanoTime()
            val p = follow(opened(gpx(plan.route, 12.0, 5.0, type = "cycling")), true)
            val ms = (System.nanoTime() - t) / 1_000_000
            fun turns(p: Plan) = p.turns.joinToString { "${it.at.toInt()} ${Words.turn(it)}" }
            println("$from › $to, $ms ms\n  ${clean(Words.distance(plan.route.length))} ${clean(Words.time(plan.route.minutes()))}: ${turns(plan)}\n  ${clean(Words.distance(p.route.length))} ${clean(Words.time(p.route.minutes()))}: ${turns(p)}\n  ${p.stretches!!.joinToString { "${it.way?.title ?: it.kind} ${it.metres.toInt()}" }} ${maps.bike.surfaces(p.route).map { it.toInt() }}")
            assertEquals(Sport.BIKE, p.sport)
            assertEquals(Sport.BIKE, p.track!!.sport)
            assertEquals(plan.route.minutes(), p.route.minutes(), 5 + plan.route.minutes() * 0.2)
            assertTrue(maps.bike.surfaces(p.route)[4] < p.route.length * 0.05)
            bends("$from › $to", plan, p)
        }
    }

    /** On foot over roads and tracks without marks. */
    @Test
    fun withoutMarks() {
        val plan = Plan.bike(maps, place("Pezinok"), listOf(place("Modra")), 801, true)!!
        val p = follow(opened(gpx(plan.route, 10.0, 5.0)))
        println(p.turns.joinToString("\n") { "${it.at.toInt()} ${Words.turn(it)} ${Math.toDegrees(it.angle).toInt()}" })
        println(p.stretches!!.joinToString { "${it.color} ${it.kind} ${it.metres.toInt()}" })
        assertTrue(p.turns.size in 4..plan.route.length.toInt() / 250)
        assertTrue(p.turns.all { Words.turn(it).length > 4 })
        // The voice has something to say all the way
        val app = RuntimeEnvironment.getApplication()
        for (t in p.turns) for (signal in listOf(Guide.Signal.SOON, Guide.Signal.NOW)) if (t.goal == null) assertTrue(Voice.words(app, Guide.Say(signal, t, metres = 100.0), p).isNotEmpty())
        println(Voice.words(app, Guide.Say(Guide.Signal.START, metres = p.route.length, side = 1.0, minutes = 100.0, color = p.colorAfter(10.0)), p))
    }

    @Test
    fun thereAndBack() {
        val plan = Plan.make(maps, place("Hrebienok"), listOf(place("Téryho chata")), 801)!!
        val t = opened(gpx(plan.route, 8.0, 3.0))
        val there = follow(t)
        val back = follow(t, back = true)
        assertEquals(there.route.length, back.route.length, 1.0)
        assertEquals(there.route.climb().first, back.route.climb().second, 25.0)
        assertEquals("Téryho chata", back.from.name)
        // From the middle of it: only the rest is left, also after it was written down
        val p = there.route.spot(2000.0)
        val goals = listOf(Plan.end(maps, t, false, 1900.0))
        val kept = Plan.read(Plan.write(Place(Kind.START, "x", p.e, p.n, 0.0, null, 0.0, MapPage.POINT), goals))!!
        val rest = Plan.make(maps, kept[0], kept.drop(1), 801)!!
        assertEquals(there.route.length - 2000, rest.route.length, 30.0)
        assertNotNull(rest.track)
        // From a hut beside it a marked trail leads to it
        val hut = place("Zamkovského chata")
        val from = Plan.make(maps, hut, listOf(Plan.end(maps, t, false)), 801)!!
        println("${from.route.length} ${from.route.before}")
        assertTrue(from.route.length < there.route.length)
    }

    /** Standing at its beginning means to walk the whole of it, also when it ends there. */
    @Test
    fun aRoundAndTheSameWayBack() {
        val there = Plan.make(maps, place("Hrebienok"), listOf(place("Zamkovského chata")), 801)!!.route
        val twice = opened(gpx(Line(there.e + there.e.reversedArray(), there.n + there.n.reversedArray(), there.h + there.h.reversedArray()), 8.0, 4.0))
        assertTrue(twice.round)
        fun from(s: Double, since: Double = 0.0) = there.spot(s).let { Plan.make(maps, Place(Kind.START, "x", it.e + 6, it.n - 4, 0.0, null, 0.0, MapPage.POINT), listOf(Plan.end(maps, twice, false, since)), 801)!! }
        assertEquals(twice.length, from(0.0).route.length, 60.0)
        // In the middle of the way there it is not taken for the way back
        assertEquals(twice.length - 1500, from(1500.0).route.length, 120.0)
        // But on the way back it is
        assertEquals(1500.0, from(1500.0, there.length + 200).route.length, 120.0)
        // What is left is counted from where the person is
        val plan = from(0.0)
        val left = plan.left(2000.0).single()
        assertEquals(twice.length - 2000, Plan.make(maps, plan.route.spot(2000.0).let { Place(Kind.START, "x", it.e, it.n, 0.0, null, 0.0, MapPage.POINT) }, listOf(left), 801)!!.route.length, 60.0)
        assertEquals(Plan.end(maps, twice, false).name, left.name)
    }

    /** A route of a few points drawn with a finger. */
    @Test
    fun aFewPointsOnly() {
        val points = listOf("Hrebienok", "Zamkovského chata", "Téryho chata").map { place(it).let { p -> Utm.toDegrees(p.e, p.n) } }
        val t = opened("<gpx><rte><name>Od oka</name>${points.joinToString("") { (lat, lon) -> "<rtept lat='$lat' lon='$lon'/>" }}</rte></gpx>")
        assertEquals(t.length, t.straight, 1.0)
        val p = follow(t)
        println("${p.route.length} ${p.known} ${p.turns.map { Words.turn(it) }} ${p.route.climb()}")
        assertTrue(p.known < p.route.length / 2)
        assertEquals(t.length, p.route.length, 1.0)
        // The heights are those of the land
        assertEquals(place("Téryho chata").ground, p.route.h.last().toDouble(), 30.0)
    }

    /** Suchá Belá may be walked only up. */
    @Test
    fun againstAOneWayTrail() {
        val up = Plan.make(maps, place("Suchá Belá, dolný koniec"), listOf(place("Suchá Belá, horný koniec")), 801)!!
        val t = opened(gpx(up.route, 8.0, 3.0))
        println("${follow(t).route.against} ${follow(t, back = true).route.against} of ${t.length}")
        assertEquals(0.0, follow(t).route.against, 30.0)
        assertTrue(follow(t, back = true).route.against > 2000)
    }

    @Test
    fun aRestIsNoWalk() {
        val plan = Plan.make(maps, place("Hrebienok"), listOf(place("Zamkovského chata")), 801)!!
        val r = Random(3)
        val middle = plan.route.spot(1000.0)
        val e = ArrayList<Double>()
        val n = ArrayList<Double>()
        for (s in 0..plan.route.length.toInt() step 8) {
            plan.route.spot(s.toDouble()).let { e.add(it.e); n.add(it.n) }
            // An hour at a table
            if (s == 1000) for (k in 0 until 400) { e.add(middle.e + r.nextGaussian() * 7); n.add(middle.n + r.nextGaussian() * 7) }
        }
        val t = opened(gpx(Line(e.toDoubleArray(), n.toDoubleArray(), FloatArray(e.size) { 1400f }), 8.0, 0.0))
        println("${plan.route.length} ${t.length}")
        assertEquals(plan.route.length, t.length, 250.0)
    }

    @Test
    fun keptInThePhone() {
        val tracks = maps.tracks!!
        val plan = Plan.make(maps, place("Hrebienok"), listOf(place("Zamkovského chata")), 801)!!
        val a = opened(gpx(plan.route, 8.0, 3.0, "Na\tchatu &amp; späť", "hiking").replace("<trk>", "<wpt lat=\"49.1640\" lon=\"20.2200\"><name>Lavička</name></wpt><trk>"))
        assertEquals("Na chatu & späť", a.name)
        assertEquals("Lavička", a.marks.single().name)
        assertEquals(Sport.FOOT, a.sport)
        val b = opened(gpx(plan.route, 50.0, 3.0))
        assertEquals(2, tracks.all().size)
        assertEquals(a.id, opened(gpx(plan.route, 8.0, 3.0, "Na\tchatu &amp; späť", "hiking").replace("<trk>", "<wpt lat=\"49.1640\" lon=\"20.2200\"><name>Lavička</name></wpt><trk>")).id)
        assertEquals(2, tracks.all().size)
        assertEquals(b.length, tracks.all().first { it.id == b.id }.metres, 1.0)
        assertEquals(b.length, Tracks(File(RuntimeEnvironment.getApplication().filesDir, "tracks")).get(b.id)!!.length, 1.0)
        tracks.delete(a.id)
        assertEquals(listOf(b.id), tracks.all().map { it.id })
        assertNull(tracks.get(a.id))
        assertNull(tracks.get("nothing"))
    }
}
