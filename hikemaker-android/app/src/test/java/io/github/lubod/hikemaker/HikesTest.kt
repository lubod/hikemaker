package io.github.lubod.hikemaker

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files as Disk
import kotlin.random.Random

class HikesTest {
    private val flat = { _: Double, _: Double -> 500.0 }

    @Test
    fun restDoesNotAddMetres() {
        val random = Random(1)
        val r = Recorder(flat)
        // An hour of rest with errors of the satellites of some metres
        for (i in 0 until 1800) r.add(1000 + random.nextDouble(-4.0, 4.0), 2000 + random.nextDouble(-4.0, 4.0), 500.0, 8.0, i * 2000L, random.nextDouble(0.0, 0.5))
        assertTrue("${r.sums().metres}", r.sums().metres < 150)
        assertEquals(0.0, r.sums().up, 0.1)
    }

    @Test
    fun walkIsMeasured() {
        val random = Random(2)
        val r = Recorder { e, _ -> 500 + e / 10 }
        // The same for a phone that does not tell the speed
        val silent = Recorder(flat)
        for (i in 0 until 1800) silent.add(random.nextDouble(-4.0, 4.0), random.nextDouble(-4.0, 4.0), 500.0, 8.0, i * 2000L)
        assertTrue("${silent.sums().metres}", silent.sums().metres < 300)
        // 3.6 km at 1 m/s, then a jump and a rough position
        for (i in 0..1800) r.add(i * 2.0 + random.nextDouble(-2.0, 2.0), random.nextDouble(-2.0, 2.0), 0.0, 6.0, i * 2000L)
        assertEquals(null, r.add(9000.0, 0.0, 0.0, 6.0, 3603_000L))
        assertEquals(null, r.add(3650.0, 0.0, 0.0, 80.0, 3650_000L))
        val s = r.sums()
        assertEquals(3600.0, s.metres, 250.0)
        assertEquals(360.0, s.up, 15.0)
        assertEquals(3600.0, s.seconds.toDouble(), 30.0)
        assertTrue("${s.moving}", s.moving > 3400)
    }

    @Test
    fun movesAlsoWhenThePhoneSaysItStands() {
        val r = Recorder(flat)
        for (i in 0..300) r.add(i * 10.0, 0.0, 0.0, 5.0, i * 2000L, 0.0) // a bike with a wrong speed
        assertEquals(3000.0, r.sums().metres, 60.0)
        val slow = Recorder(flat)
        for (i in 0..1800) slow.add(i * 1.0, 0.0, 0.0, 8.0, i * 2000L, 0.0) // 0.5 m/s up a steep slope
        assertEquals(1800.0, slow.sums().metres, 60.0)
    }

    @Test
    fun startsAgainAfterAWrongFirstPosition() {
        val folder = Disk.createTempDirectory("hikes").toFile()
        val hikes = Hikes(folder)
        val r = Recorder { e, _ -> if (e < 0) 2000.0 else 500.0 }
        fun add(e: Double, n: Double, time: Long) = r.add(e, n, 0.0, 6.0, time)?.also { hikes.append(it, r.sums().points == 1) }
        add(-4_600_000.0, 37_000_000.0, 1000)
        for (i in 1..60) add(i * 3.0, 0.0, 1000 + i * 2000L)
        assertEquals(165.0, r.sums().metres, 12.0)
        assertEquals(0.0, r.sums().down, 0.0)
        assertEquals(r.sums().points, hikes.steps(hikes.current).size)
        assertTrue(hikes.steps(hikes.current).all { it.e > 0 })

        // A few wrong positions during the walk change nothing, neither do single ones at its start
        for (i in 61..70) assertEquals(null, r.add(90_000.0, 0.0, 0.0, 6.0, 1000 + i * 2000L))
        val start = Recorder(flat)
        start.add(0.0, 0.0, 0.0, 6.0, 0)
        for (i in 1..40) start.add(if (i % 4 == 0) 0.0 else i * 5000.0, 0.0, 0.0, 6.0, i * 2000L)
        assertEquals(1, start.sums().points)
        assertEquals(165.0, r.sums().metres, 12.0)
        folder.deleteRecursively()
    }

    @Test
    fun nothingIsLost() {
        val folder = Disk.createTempDirectory("hikes").toFile()
        val hikes = Hikes(folder)
        assertEquals(null, hikes.finish { "nothing" })
        for (i in 0..9) hikes.append(Step(300000.0 + i * 20, 5400000.0, 700.0 + i * 5, 1_700_000_000_000 + i * 15_000L))
        hikes.current.appendText("300200.00\t54000") // the phone went off in the middle of a line
        val again = Recorder(flat)
        Hikes(folder).resume(again)
        assertEquals(10, again.sums().points)
        assertEquals(180.0, again.sums().metres, 0.1)
        val saved = hikes.finish { "Devín\t& <Kobyla>" }!!
        assertEquals("Devín & <Kobyla>", saved.name)
        assertEquals(180.0, hikes.all().single().metres, 0.5)
        assertEquals(135, saved.seconds)
        assertTrue(!hikes.current.exists())
        assertEquals(10, hikes.steps(saved.file).size)
        val gpx = Hikes.gpx(saved.name, hikes.steps(saved.file))
        assertTrue(gpx, gpx.contains("<name>Devín &amp; &lt;Kobyla&gt;</name>") && gpx.contains("<time>2023-11-14T22:13:20Z</time>"))
        folder.deleteRecursively()
    }
}
