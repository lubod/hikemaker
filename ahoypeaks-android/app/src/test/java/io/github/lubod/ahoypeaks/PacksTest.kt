package io.github.lubod.ahoypeaks

import android.os.Looper
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.net.ServerSocket
import java.util.Collections
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.max

/** A server with one folder that understands "Range: bytes=N-" and can be made to behave badly. */
class Served(private val folder: File) {
    private val door = ServerSocket(0)
    val address = "http://localhost:${door.localPort}"
    /** "FILE FROM" of every request. */
    val asked: MutableList<String> = Collections.synchronizedList(ArrayList())
    /** How many bytes of the next answers it sends before it hangs up. */
    val cuts: MutableList<Int> = Collections.synchronizedList(ArrayList())
    @Volatile var code = 0
    @Volatile var wrong = false
    /** Sends slowly, so that there is something to stop. */
    @Volatile var slow = false

    init {
        thread(isDaemon = true) {
            while (true) {
                val line = runCatching { door.accept() }.getOrNull() ?: break
                thread(isDaemon = true) { runCatching { line.use(::answer) } }
            }
        }
    }

    private fun answer(line: java.net.Socket) {
        val head = line.getInputStream().bufferedReader().let { r -> generateSequence { r.readLine() }.takeWhile { it.isNotEmpty() }.toList() }
        val name = head[0].split(' ')[1].substringAfterLast('/')
        val from = head.firstOrNull { it.startsWith("Range:") }?.substringAfter('=')?.removeSuffix("-")?.toInt() ?: 0
        asked.add("$name $from")
        val out = line.getOutputStream()
        val file = File(folder, name)
        if (code != 0 || !file.exists()) return out.write("HTTP/1.1 ${if (code != 0) code else 404} no\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
        val data = file.readBytes()
        if (wrong) data[data.size / 2] = (data[data.size / 2] + 1).toByte()
        out.write("HTTP/1.1 ${if (from > 0) "206 Partial Content" else "200 OK"}\r\nContent-Length: ${data.size - from}\r\nConnection: close\r\n\r\n".toByteArray())
        var at = from
        val end = synchronized(cuts) { cuts.removeFirstOrNull() }?.let { from + it } ?: data.size
        while (at < end) {
            val n = minOf(1 shl 16, end - at)
            out.write(data, at, n)
            at += n
            if (slow) Thread.sleep(20)
        }
    }

    fun close() = door.close()
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class)
class PacksTest {
    @get:Rule val place = TemporaryFolder()
    private val ready = File(System.getProperty("packs")!!)
    private val server = Served(ready)
    private val range = Range.MALE_KARPATY // the smallest one
    private val changes = ArrayList<Range?>()

    @Before
    fun quickly() {
        Packs.PAUSE = 20
    }

    @After
    fun close() = server.close()

    private fun packs(address: String = server.address) = Data.packs(place.root, address).also { it.onChange = changes::add }

    private fun waitFor(what: String, done: () -> Boolean) {
        val end = System.currentTimeMillis() + 20_000
        while (!done()) {
            assertTrue("waited too long for $what", System.currentTimeMillis() < end)
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
    }

    @Test
    fun theHeightsAreThoseOfTheGame() {
        for ((area, tile) in listOf("tatry" to "dem_6_2.bin", "slovensky_raj" to "dem_3_3.bin", "nizke_tatry" to "dem_0_0.bin")) {
            val meta = org.json.JSONObject(File("../../ahoypeaks-godot/assets/terrain/$area/map.json").readText()).getJSONObject("meta")
            val step = meta.getDouble("height_step")
            val game = Area.unpack(File("../../ahoypeaks-godot/assets/terrain/$area/$tile").readBytes(), Area.TILE, Area.TILE * Area.TILE)
            val app = Area.detailed(Data.packs.read(area, tile)!!)
            val worst = game.indices.maxOf { abs((game[it].toInt() and 0xFFFF) * step - (app[it].toInt() and 0xFFFF) * 0.1) }
            assertTrue("$area $tile differs by $worst m", worst <= max(0.05, step / 2) + 1e-6)
        }
        assertNull(Data.packs.read("tatry", "dem_99_0.bin"))
        assertNull(Data.packs.read("fatra", "dem_0_0.bin"))
    }

    @Test
    fun everyRangeHasItsFile() {
        assertEquals(Range.entries.toSet(), Data.packs.all.map { it.range }.toSet())
        for (p in Data.packs.all) {
            assertTrue("${p.file} is made by packLand", File(ready, p.file).exists())
            assertEquals(p.bytes, File(ready, p.file).length())
            assertFalse(Data.packs.old(p.range))
        }
    }

    @Test
    fun goesOnAfterTheSignalIsLost() {
        val packs = packs()
        assertFalse(packs.has(range))
        assertNull(packs.read("male_karpaty", "dem_0_0.bin"))
        server.cuts.addAll(listOf(3_000_000, 0, 5_000_000))
        packs.download(range)
        assertEquals(range, packs.loading)
        waitFor("the download") { packs.loading == null }
        assertNull(packs.trouble)
        assertTrue(packs.has(range))
        assertEquals(listOf(0, 3_000_000, 3_000_000, 8_000_000), server.asked.map { it.substringAfter(' ').toInt() })
        assertArrayEquals(Data.packs.read("male_karpaty_sever", "dem_1_1.bin"), packs.read("male_karpaty_sever", "dem_1_1.bin"))
        assertEquals(listOf(packs[range].file), place.root.list()!!.toList())
        assertEquals(range, changes.last())
        assertTrue("the numbers were told ${changes.size} times", changes.size in 20..400)
        // It is there also after the next start
        assertTrue(packs().has(range))
        packs.delete(range)
        assertFalse(packs.has(range))
        assertEquals(0, place.root.list()!!.size)
        assertNull(packs.read("male_karpaty", "dem_0_0.bin"))
    }

    @Test
    fun canBeStopped() {
        val packs = packs()
        server.slow = true
        packs.download(range)
        packs.download(Range.TATRY)
        assertTrue(packs.waits(Range.TATRY))
        packs.stop(Range.TATRY)
        assertFalse(packs.waits(Range.TATRY))
        waitFor("a part") { packs.got > 1_000_000 }
        packs.stop(range)
        waitFor("the end") { packs.loading == null }
        assertNull("stopping is no trouble", packs.trouble)
        assertFalse(packs.has(range))
        val part = place.root.listFiles()!!.single().length()
        assertTrue(part > 1_000_000)
        // The rest comes later, and then the one that waits
        server.slow = false
        packs.download(range)
        packs.download(Range.SLOVENSKY_RAJ)
        waitFor("both") { packs.loading == null }
        assertTrue(packs.has(range) && packs.has(Range.SLOVENSKY_RAJ))
        assertEquals("${packs[range].file} $part", server.asked[1])
    }

    @Test
    fun tellsWhatIsWrong() {
        val packs = packs()
        server.wrong = true
        packs.download(range)
        waitFor("the damaged file") { packs.loading == null }
        assertEquals(range to Packs.Trouble.SERVER, packs.trouble)
        assertEquals("nothing of it stays", 0, place.root.list()!!.size)
        server.wrong = false
        server.code = 404
        packs.download(range)
        assertNull(packs.trouble)
        waitFor("the missing file") { packs.loading == null }
        assertEquals(range to Packs.Trouble.SERVER, packs.trouble)
        val alone = packs("http://localhost:1")
        alone.download(range)
        waitFor("no connection") { alone.loading == null }
        assertEquals(range to Packs.Trouble.OFFLINE, alone.trouble)
        assertFalse(alone.has(range))
    }

    @Test
    fun anOlderFileStillWorks() {
        val old = File(place.root, "male_karpaty-000000000000.zip")
        File(ready, Data.packs[range].file).copyTo(old)
        val packs = packs()
        assertTrue(packs.has(range) && packs.old(range))
        assertTrue(packs.read("male_karpaty", "dem_0_0.bin") != null)
        packs.download(range)
        waitFor("the new one") { packs.loading == null }
        assertFalse(packs.old(range) || old.exists())
    }

    @Test
    fun worksWithoutThem() {
        // The rough heights are always there
        for (name in listOf("Kriváň", "Chopok", "Gerlachovský štít", "Štrbské pleso", "Záruby", "Kláštorisko")) {
            val p = Data.place(name)
            val h = Data.bare.relief.height(p.e, p.n)
            assertEquals(name, p.ground, h, 45.0)
            Data.bare.land.prepare(p.e, p.n)
            assertEquals(name, h, Data.bare.land.height(p.e, p.n), 1.0)
        }
        val a = Data.bare.land.areas.first { it.name == "tatry" }
        assertFalse(Data.bare.relief.window(a.east - 400, a.north - 9000, 2.5, 161).heights.any { it.isNaN() || it < 300 })
        // And so are the names in the camera
        val p = Data.place("Štrbské pleso")
        val seen = Panorama.look(Data.bare.land, Data.places, p.e, p.n, false)!!.seen.map { it.place.name }
        for (name in listOf("Patria", "Kriváň", "Predné Solisko")) assertTrue("$name is hidden", name in seen)
    }

    @Test
    fun theLandChangesAtOnce() {
        val kept = Data.packs(place.root)
        val maps = Maps({ path -> listOf("src/main/assets", System.getProperty("land")).map { File(it, path) }.first { it.exists() }.readBytes() }, kept::read)
        val p = Data.place("Záruby")
        val before = maps.relief.height(p.e, p.n)
        maps.land.prepare(p.e, p.n)
        File(ready, kept[range].file).copyTo(File(place.root, kept[range].file))
        val packs = Data.packs(place.root)
        val after = Maps({ path -> listOf("src/main/assets", System.getProperty("land")).map { File(it, path) }.first { it.exists() }.readBytes() }, packs::read)
        after.land.prepare(p.e, p.n)
        val exact = after.relief.height(p.e, p.n)
        assertEquals(Data.maps.relief.height(p.e, p.n), exact, 1e-6)
        assertTrue("$before and $exact", abs(before - exact) > 0.5)
        packs.delete(range)
        after.changed(range)
        assertEquals(before, after.relief.height(p.e, p.n), 1e-6)
        assertEquals(before, after.land.height(p.e, p.n), 1.0)
    }
}
