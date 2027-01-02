package io.github.lubod.ahoypeaks

import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.ConnectivityManager
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import java.io.File
import java.time.Duration
import java.time.Instant
import java.time.temporal.ChronoUnit

/** The app in a new phone: the detailed maps are still on the server. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "sk-w400dp-h880dp-xhdpi")
class NewPhoneTest : Phone() {
    @get:Rule val place = TemporaryFolder()
    private val files = File(System.getProperty("packs")!!)
    private lateinit var server: Served
    private lateinit var packs: Packs

    @Before
    fun empty() {
        // The forecast of the sample, moved to today
        val folder = place.newFolder()
        for (f in files.listFiles()!!) java.nio.file.Files.createSymbolicLink(File(folder, f.name).toPath(), f.toPath())
        val first = Instant.parse("2027-01-02T11:00:00Z")
        val now = Instant.now().truncatedTo(ChronoUnit.HOURS)
        val text = Regex("\"(20..-..-..T..:..:..Z)\"").replace(File("src/test/resources/chopok.json").readText()) { m -> "\"${now.plusSeconds(first.until(Instant.parse(m.groupValues[1]), ChronoUnit.SECONDS))}\"" }
        for (s in Spot.read(File("src/main/assets/weather.tsv").readText())) File(folder, "${s.id}.json").writeText(text)
        server = Served(folder)
        Packs.PAUSE = 20
        packs = Data.packs(place.newFolder(), server.address)
        Packs.shared = packs
        Weather.shared = Weather(File(place.root, "weather"), Spot.read(File("src/main/assets/weather.tsv").readText()), server.address)
        Maps.shared = null // it has to read these packs
        wifi(true)
    }

    @Suppress("DEPRECATION")
    private fun wifi(on: Boolean) = shadowOf(RuntimeEnvironment.getApplication().getSystemService(ConnectivityManager::class.java)).setActiveNetworkInfo(
        org.robolectric.shadows.ShadowNetworkInfo.newInstance(android.net.NetworkInfo.DetailedState.CONNECTED, if (on) ConnectivityManager.TYPE_WIFI else ConnectivityManager.TYPE_MOBILE, 0, true, android.net.NetworkInfo.State.CONNECTED))

    @After
    fun forget() {
        server.close()
        Maps.shared = null
    }

    private fun idle(ms: Long = 300) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))
    private fun dialog() = ShadowDialog.getLatestDialog() as android.app.AlertDialog
    private fun row(id: Int): List<String>? = find<View>(id).takeIf { it.isVisible }?.let(::words)
    private fun words(v: View): List<String> = listOf(R.id.row_name, R.id.row_small, R.id.row_right).map { v.findViewById<TextView>(it).text.toString() }
    private val lines get() = find<LinearLayout>(R.id.menu_list).let { l -> (0 until l.childCount).map(l::getChildAt) }
    private fun line(name: String): View = lines.first { it.findViewById<TextView?>(R.id.row_name)?.text?.toString()?.startsWith(name) == true }

    @Test
    fun firstStartDownloadsTheMap() {
        begin(null)
        server.slow = true
        mapPicture("new_first")
        wifi(false)
        action("Malé Karpaty a okolie")
        assertEquals("Stiahnuť cez mobilné dáta?", shadowOf(dialog()).title)
        assertEquals("nothing is paid without a question", null, packs.loading)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        assertEquals(Range.MALE_KARPATY, packs.loading)
        waitFor("the first megabytes") { row(R.id.map_offer)?.get(1)?.matches(Regex("sťahujem: [1-9]\\d* z 15 MB")) == true }
        waitFor("the weather") { row(R.id.map_weather) != null }
        waitFor("the tips") { page().tipsShown.isNotEmpty() }
        idle()
        mapPicture("new_loading")
        assertEquals("Podrobná mapa: Malé Karpaty a okolie", row(R.id.map_offer)!![0])
        assertEquals("Zastaviť", row(R.id.map_offer)!![2])
        find<View>(R.id.map_offer).performClick()
        waitFor("the end of the download") { packs.loading == null }
        idle()
        assertEquals(listOf("15 MB", "Stiahnuť"), row(R.id.map_offer)!!.drop(1))
        server.slow = false
        wifi(true)
        find<View>(R.id.map_offer).performClick()
        waitFor("the map") { packs.has(Range.MALE_KARPATY) }
        idle()
        assertEquals("nothing more to offer here", null, row(R.id.map_offer))
        assertTrue("it went on: ${server.asked}", server.asked.filter { it.startsWith("male") }.let { it.size == 2 && !it[1].endsWith(" 0") })
    }

    private fun shot() = Bitmap.createBitmap(map.width, map.height, Bitmap.Config.ARGB_8888).also { map.draw(Canvas(it)) }
    private fun count(b: Bitmap, what: (Int) -> Boolean) = IntArray(b.width * b.height).also { b.getPixels(it, 0, b.width, 0, 0, b.width, b.height) }.count(what)

    @Test
    fun theOfferFollowsTheMap() {
        begin(Range.TATRY)
        find<MapView>(R.id.map).show(Data.maps.land.areas.filter { it.name == "nizke_tatry" })
        waitFor("the offer") { row(R.id.map_offer)?.get(0) == "Podrobná mapa: Nízke Tatry" }
        assertEquals(listOf("44 MB", "Stiahnuť"), row(R.id.map_offer)!!.drop(1))
        waitFor("the weather there") { row(R.id.map_weather)?.get(0) == "Chopok −6 °C".replace(' ', Words.GAP).replaceFirst("Chopok${Words.GAP}", "Chopok ") }
        assertEquals("sneženie, vietor 15 km/h", row(R.id.map_weather)!![1])
        // The rough map without the detailed heights
        mapPicture("new_offer")
        find<MapView>(R.id.map).show(396950.0, 5422075.0, 3.0)
        idle()
        mapPicture("new_rough")
        // The detailed map takes its place at once, without an empty screen in between
        val rough = shot()
        find<View>(R.id.map_offer).performClick()
        waitFor("the detailed map") { packs.has(Range.NIZKE_TATRY) && row(R.id.map_offer) == null }
        val first = shot()
        assertFalse("not painted yet", map.complete)
        assertTrue("nothing of the old map has disappeared", count(first) { it == 0xFFE4E6E2.toInt() } <= count(rough) { it == 0xFFE4E6E2.toInt() } + 200)
        mapPicture("new_detailed")
        val fine = shot()
        assertTrue("the land has more detail", (0 until fine.width * 800 / 4).count { i -> (i * 4).let { p -> fine.getPixel(p % fine.width, p / fine.width + 150) != rough.getPixel(p % fine.width, p / fine.width + 150) } } > 40_000)
        packs.delete(Range.NIZKE_TATRY)
        idle()
        // No connection
        server.close()
        find<View>(R.id.map_offer).performClick()
        waitFor("the trouble") { packs.trouble != null }
        idle()
        assertEquals("Spojenie vypadlo. Čo sa stiahlo, ostáva.", row(R.id.map_offer)!![1])
        assertEquals("Stiahnuť", row(R.id.map_offer)!![2])
    }

    @Test
    fun mapsInTheMenu() {
        begin(Range.TATRY)
        click(R.id.map_menu)
        line("Podrobné mapy").performClick()
        idle()
        assertEquals("Podrobné mapy pohorí", text(R.id.menu_name))
        assertEquals(listOf("27 MB", "44 MB", "22 MB", "15 MB"), Range.entries.map { words(line(activity.getString(it.title)))[1] })
        line("Slovenský raj").performClick()
        line("Malé Karpaty").performClick()
        assertEquals(listOf("čaká, kým sa stiahne predošlá", "Zastaviť"), words(line("Malé Karpaty")).drop(1))
        waitFor("both") { packs.has(Range.SLOVENSKY_RAJ) && packs.has(Range.MALE_KARPATY) }
        idle()
        assertEquals(listOf("v telefóne, 22 MB", "Zmazať"), words(line("Slovenský raj")).drop(1))
        picture("new_packs")
        line("Slovenský raj").performClick()
        assertTrue(shadowOf(dialog()).message.toString().startsWith("Zmazať podrobnú mapu „Slovenský raj“"))
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        assertFalse(packs.has(Range.SLOVENSKY_RAJ))
        assertEquals("Stiahnuť", words(line("Slovenský raj"))[2])
        // Back goes to the menu and then to the map
        activity.onBackPressedDispatcher.onBackPressed()
        assertEquals("Nastavenia a pomoc", text(R.id.menu_name))
        idle()
        picture("new_menu")
        activity.onBackPressedDispatcher.onBackPressed()
        assertFalse(find<View>(R.id.menu_page).isVisible)
        assertTrue(find<View>(R.id.map_page).isVisible && !activity.isFinishing)
    }

    @Test
    fun weatherForFourDays() {
        begin(Range.NIZKE_TATRY)
        find<MapView>(R.id.map).show(Data.maps.land.areas.filter { it.name == "nizke_tatry" })
        waitFor("the weather") { row(R.id.map_weather) != null }
        find<View>(R.id.map_weather).performClick()
        idle()
        assertEquals("Počasie: Nízke Tatry", text(R.id.menu_name))
        picture("new_weather")
        val said = seen(find(R.id.menu_list)).filterIsInstance<TextView>().map { it.text.toString() }
        for (w in listOf("Chopok", "Jasná", "Kráľova hoľa", "Donovaly", "Chopok, 2 024 m n. m.".replace(' ', Words.GAP).replaceFirst(",${Words.GAP}", ", "), "Dnes", "Zajtra")) assertTrue("$w in $said", said.any { it.replace('\u202f', Words.GAP) == w })
        assertTrue(said.any { it.startsWith("Predpoveď: MET Norway") && "vznikla" in it.lowercase() && "dnes" in it })
        action("Jasná")
        assertTrue(seen(find(R.id.menu_list)).filterIsInstance<TextView>().any { it.text.startsWith("Jasná, 1") })
        line("Počasie: Slovenský raj").performClick()
        waitFor("the other mountains") { text(R.id.menu_name) == "Počasie: Slovenský raj" && "Dnes" in seen(find(R.id.menu_list)).filterIsInstance<TextView>().map { it.text.toString() } }
        activity.onBackPressedDispatcher.onBackPressed()
        assertFalse(find<View>(R.id.menu_page).isVisible)
    }

    @Test
    fun saysThatTheLandIsSmooth() {
        begin(Range.TATRY)
        planned("Štrbské pleso", "Popradské pleso")
        action("Prejsť v 3D")
        assertEquals("Chýba podrobná mapa", shadowOf(dialog()).title)
        assertFalse(page().walk.open)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        assertEquals(Range.TATRY, packs.loading)
        waitFor("the map") { packs.has(Range.TATRY) }
        search("Kriváň")
        action("Výhľad odtiaľ")
        waitFor("the view") { find<SkyView>(R.id.sky).panorama != null }
        idle(600)
        assertFalse("the detailed map is here", "Chýba" in text(R.id.view_facts))
        packs.delete(Range.TATRY)
        waitFor("the rough view") { text(R.id.view_facts).endsWith("Chýba tu podrobná mapa, názvy sú menej presné.") && !find<View>(R.id.message).isVisible }
        idle()
        picture("new_view")
    }
}
