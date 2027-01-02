package io.github.lubod.ahoypeaks

import android.Manifest
import android.content.Context
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import java.time.Duration

/** A day on the skis in the app. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "sk-w400dp-h880dp-xhdpi")
class SkiPageTest : Phone() {
    private val jasna get() = Data.maps.ski.resorts.single()

    @Before
    fun winter() {
        MapPage.day = 115
    }

    @After
    fun anyDay() {
        MapPage.day = null
    }

    private fun idle(ms: Long = 400) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))
    private fun run(ref: String) = jasna.runs.first { it.ref == ref }
    private fun words(box: Int) = find<LinearLayout>(box).let { b -> (0 until b.childCount).map { i -> listOf(R.id.row_sign, R.id.row_name, R.id.row_small, R.id.row_right).map { b.getChildAt(i).findViewById<TextView>(it).text.toString().replace(Words.GAP, ' ') } } }

    private fun skiing() {
        begin(Range.NIZKE_TATRY)
        map.show(jasna.base.e, jasna.base.n, 10.0)
        idle()
        waitFor("the switch") { page().refresh(); find<View>(R.id.map_sports).isVisible }
        click(R.id.sport_ski)
        map.viewTreeObserver.dispatchOnPreDraw()
        idle()
    }

    @Test
    fun aRouteToTheTop() {
        begin(Range.NIZKE_TATRY)
        map.show(Data.maps.land.areas.filter { it.name == "tatry" })
        idle()
        page().refresh()
        assertFalse("no skiing of ours in the Tatras", find<View>(R.id.map_sports).isVisible)
        map.show(Data.maps.land.areas.filter { it.name == "nizke_tatry" })
        waitFor("the switch anywhere in the Low Tatras") { page().refresh(); find<View>(R.id.map_sports).isVisible }
        waitFor("the tips") { page().tipsShown.isNotEmpty() }
        mapPicture("ski_offer")
        click(R.id.sport_ski)
        mapPicture("ski_home")
        assertEquals("Jasná", title)
        assertEquals("Stanica, lanovka, zjazdovka…", text(R.id.map_search))
        assertFalse(find<View>(R.id.map_tips).isVisible)
        assertTrue("${map.names()}", map.names().containsAll(listOf("Biela Púť", "Chopok", "Krupová")))
        map.show(jasna.top.e - 300, jasna.top.n + 1500, 3.0)
        idle()
        mapPicture("ski_near")
        action("Chopok a späť")
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        idle()
        mapPicture("ski_route")
        assertEquals("25 min · 3,3 km dole · ↓ 880 m", title.replace(Words.GAP, ' '))
        assertEquals("Chopok › Biela Púť", text(R.id.route_to_name))
        val steps = words(R.id.map_stops)
        assertEquals(listOf("A6", "A1", "1a", "1", "2b", "13"), steps.map { it[0] })
        assertEquals(listOf("1a", "Vrcholová Chopok – Luková", "Červená zjazdovka · 1,1 km · ↓ 330 m", "3 min"), steps[2])
        find<LinearLayout>(R.id.map_stops).getChildAt(3).performClick()
        idle()
        mapPicture("ski_step")
        // Another colour gives another way at once
        click(R.id.level_blue)
        waitFor("the blue way") { words(R.id.map_stops).let { s -> s.isNotEmpty() && s.none { it[0] == "1" } } }
        idle()
        mapPicture("ski_blue")
        click(R.id.level_red)
        waitFor("the red way") { words(R.id.map_stops).any { it[0] == "1" } }
        click(R.id.route_close)
        assertEquals(MapPage.State.HOME, page().state)
        click(R.id.sport_walk)
        idle()
        assertTrue("on foot again: $title", title.startsWith("Tipy"))
        assertEquals(null, map.resort)
    }

    /** On a small phone with a forecast there is less place for the map. */
    @Test
    @Config(qualifiers = "sk-w360dp-h740dp-xhdpi")
    fun onASmallScreen() {
        skiing()
        mapPicture("ski_small")
        assertTrue("${map.names()}", map.names().containsAll(listOf("Biela Púť", "Chopok", "Priehyba")))
        val numbers = jasna.runs.filter { it.ref.isNotEmpty() }.map { it.title }
        assertTrue("${map.names()}", map.names().count { it in numbers } >= 5)
    }

    @Test
    fun liftsAndPistesOnTheMap() {
        skiing()
        page().show(run("1").place)
        idle()
        mapPicture("ski_piste")
        assertEquals("⇣ 1 Petra Vlhová", card(R.id.card_title).text)
        assertEquals("Červená zjazdovka · 1,6 km · ↓ 420 m", card(R.id.card_facts).text.toString().replace(Words.GAP, ' '))
        page().show(run("A1").place)
        idle()
        assertEquals("Kabínková lanovka · 2,1 km · ↑ 660 m · zvyčajne 8:30 – 16:00", card(R.id.card_facts).text.toString().replace(Words.GAP, ' '))
        // A black piste needs to be allowed
        page().show(run("6").place)
        idle()
        action("Trasa sem")
        waitFor("the question") { ShadowDialog.getLatestDialog()?.isShowing == true }
        assertEquals("Bez čiernej zjazdovky sa tam nedá dostať.", shadowOf(ShadowDialog.getLatestDialog() as android.app.AlertDialog).message)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        assertEquals("6 Slalomák", text(R.id.route_to_name))
        assertTrue(find<View>(R.id.level_black).isSelected)
        click(R.id.level_red) // and it asks again, the old route stays
        idle()
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
        click(R.id.route_close)
        // Closed lifts are left out
        action("Chopok a späť")
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        page().show(run("A6").place)
        idle()
        action("Dnes zatvorené")
        waitFor("another way") { page().state == MapPage.State.ROUTE && words(R.id.map_stops).none { it[0] == "A6" } }
        mapPicture("ski_around")
        println(words(R.id.map_stops))
        page().show(run("A6").place)
        idle()
        mapPicture("ski_shut")
        action("Je otvorené")
        waitFor("the first way") { page().state == MapPage.State.ROUTE && words(R.id.map_stops).any { it[0] == "A6" } }
    }

    @Test
    fun searchOnTheSkis() {
        skiing()
        click(R.id.map_search)
        mapPicture("ski_search")
        val list = find<ListView>(R.id.search_list)
        fun names() = (0 until minOf(6, list.adapter.count)).map { list.adapter.getView(it, null, list).findViewById<TextView>(R.id.row_name).text.toString() }
        assertTrue("${names()}", "Chopok" in names())
        find<android.widget.EditText>(R.id.search).setText("vlh")
        assertEquals(listOf("1 Petra Vlhová"), names())
        find<android.widget.EditText>(R.id.search).setText("")
        action("Zjazdovky")
        assertEquals(listOf("1 Petra Vlhová", "1a Vrcholová Chopok – Luková"), names().take(2))
        action("Lanovky a vleky")
        mapPicture("ski_lifts")
        assertEquals("A1 Funitel Priehyba – Chopok", names()[0])
        type("Krupová")
        assertEquals(MapPage.State.PLACE, page().state)
        action("Trasa sem")
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        click(R.id.route_from)
        type("Chopok")
        waitFor("the other start") { text(R.id.route_from_name) == "Chopok" }
    }

    @Test
    fun theAppOpensOnTheSkisAgain() {
        val prefs = RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE)
        prefs.edit().putString("ski_resort", "jasna").putFloat("map_e", 0f).putFloat("map_n", 0f).putFloat("map_mpp", 400f).commit()
        begin(Range.NIZKE_TATRY)
        map.viewTreeObserver.dispatchOnPreDraw()
        idle()
        assertEquals("Jasná", title)
        mapPicture("ski_opened")
        assertTrue("${map.names()}", map.names().containsAll(listOf("Biela Púť", "Chopok")))
    }

    @Test
    fun nothingOfItInTheSummer() {
        MapPage.day = 715
        begin(Range.NIZKE_TATRY)
        map.show(jasna.base.e, jasna.base.n, 10.0)
        idle()
        page().refresh()
        assertFalse(find<View>(R.id.map_sports).isVisible)
    }

    /** Sets off, goes up by two lifts, misses the piste and is led another way, all of it recorded as a day on the skis. */
    @Test
    fun aDayOnTheSkis() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE).edit().putBoolean("battery_told", true).putBoolean("background_told", true).commit()
        skiing()
        fun at(e: Double, n: Double, pause: Long) = Utm.toDegrees(e, n).let { (lat, lon) -> gps(lat, lon, pause) }
        val slopes = Slopes(RuntimeEnvironment.getApplication().getSharedPreferences("test", Context.MODE_PRIVATE)).apply { hardest = 2 }
        fun station(name: String) = jasna.stations.first { it.name == name }
        val wrong = Plan.ski(Data.maps, station("Chopok"), listOf(station("Lúčky")), slopes)!!
        at(station("Chopok").e, station("Chopok").n, 2000)
        idle()
        action("Chopok a späť")
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        assertEquals("from the top it only leads down", "Biela Púť", text(R.id.route_to_name))
        action("Vyraziť")
        if (ShadowDialog.getLatestDialog()?.isShowing == true) press(android.app.AlertDialog.BUTTON_POSITIVE)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the navigation") { RecordService.guide != null && RecordService.recorder != null }
        val first = RecordService.guide
        var s = 0.0
        while (s < 2600 && RecordService.guide === first) {
            wrong.route.spot(s).let { at(it.e, it.n, 2000) }
            if (s in 500.0..530.0) mapPicture("ski_going")
            idle(50)
            s += 24
        }
        println("another way at $s")
        waitFor("another way") { RecordService.guide !== first }
        val now = RecordService.guide!!
        assertEquals("5a", now.plan.legs!![0].run.ref)
        assertEquals("Biela Púť", now.plan.goals.last().name)
        mapPicture("ski_again")
        action("Ukončiť")
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        service!!.destroy()
        service = null
        waitFor("the saved day") { page().state == MapPage.State.HIKE }
        assertEquals("Jasná, lyže", title)
        assertTrue(facts, "↓" in facts && "↑" !in facts)
        mapPicture("ski_saved")
    }
}
