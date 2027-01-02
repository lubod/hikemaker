package io.github.lubod.ahoypeaks

import android.Manifest
import android.content.Context
import android.os.Looper
import android.view.View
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

/** A ride with the bike in the app. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "sk-w400dp-h880dp-xhdpi")
class BikePageTest : Phone() {
    private val bike get() = Data.maps.bike

    @Before
    fun summer() {
        MapPage.day = 715
    }

    @After
    fun anyDay() {
        MapPage.day = null
    }

    private fun idle(ms: Long = 400) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))
    private fun clean(s: CharSequence) = s.toString().replace(Words.GAP, ' ')
    private fun way(ref: String) = bike.ways.first { it.ref == ref }
    private fun steps() = find<LinearLayout>(R.id.map_stops).let { b -> (0 until b.childCount).map { i -> listOf(R.id.row_sign, R.id.row_name, R.id.row_small, R.id.row_right).map { clean(b.getChildAt(i).findViewById<TextView>(it).text) } } }
    private fun tips() = find<LinearLayout>(R.id.map_tips_row).let { b -> (0 until b.childCount).map { clean((b.getChildAt(it) as TextView).text) } }

    private fun cycling(range: Range = Range.MALE_KARPATY) {
        begin(range)
        map.show(Data.maps.land.areas.filter { it.name == range.areas[0] })
        idle()
        waitFor("the tips") { page().refresh(); page().tipsShown.isNotEmpty() }
        click(R.id.sport_bike)
        map.viewTreeObserver.dispatchOnPreDraw()
        idle()
    }

    @Test
    fun theMapForTheBike() {
        cycling()
        waitFor("the tips") { page().tipsShown.any { it.way != null } }
        mapPicture("bike_home")
        assertEquals("Tipy na bicykel: Malé Karpaty a okolie", title)
        assertEquals("Miesto alebo cyklotrasa…", text(R.id.map_search))
        assertTrue(find<View>(R.id.bike_trekking).isSelected && !find<View>(R.id.bike_mountain).isSelected)
        assertTrue("${map.names()}", map.names().any { it.startsWith("047 ") })
        println(tips())
        // A tip that is a whole cycle route
        find<LinearLayout>(R.id.map_tips_row).getChildAt(page().tipsShown.indexOfFirst { it.way != null }).performClick()
        waitFor("the ride") { page().state == MapPage.State.ROUTE }
        idle()
        mapPicture("bike_tip")
        val on = page().tipsShown.first { it.way != null }.way!!
        click(R.id.route_close)
        assertEquals(MapPage.State.HOME, page().state)
        // Nearer there are the numbers of routes
        map.show(on.places[0].e, on.places[0].n, 12.0)
        idle()
        mapPicture("bike_near")
        assertTrue("${map.names()}", map.names().count { n -> bike.ways.any { it.title == n } } >= 3)
        // On foot again there are the hikes and the marks for walking
        click(R.id.sport_walk)
        idle()
        assertTrue(title, title.startsWith("Tipy na túry"))
        assertEquals(null, map.bike)
        assertFalse(find<View>(R.id.map_bikes).isVisible)
    }

    @Test
    fun aCycleRoute() {
        cycling()
        val w = way("047")
        page().show(w.places[5])
        idle()
        mapPicture("bike_way")
        assertEquals("⇄ 047 Štefánikova cyklomagistrála", card(R.id.card_title).text)
        assertTrue(card(R.id.card_facts).text.toString(), clean(card(R.id.card_facts).text).startsWith("Červená cyklotrasa, na našej mape 1") && "Kamzík" in card(R.id.card_facts).text)
        action("Prejsť celú trasu")
        waitFor("the ride") { page().state == MapPage.State.ROUTE }
        idle()
        mapPicture("bike_whole")
        println(clean(title) + " | " + clean(facts) + " | " + clean(text(R.id.map_warning)))
        assertTrue(facts, clean(facts).startsWith("047 Štefánikova cyklomagistrála\nasfalt "))
        assertTrue(clean(text(R.id.map_warning)), "hrubý povrch" in text(R.id.map_warning))
        click(R.id.bike_mountain)
        waitFor("the same for a mountain bike") { "hrubý povrch" !in text(R.id.map_warning) }
        assertTrue(find<View>(R.id.bike_mountain).isSelected)
        action("Rozpis trasy")
        idle()
        mapPicture("bike_steps")
        println(steps())
        assertTrue("${steps()}", steps().any { it[0] == "047" && it[1] == "Štefánikova cyklomagistrála" && it[2].startsWith("Červená cyklotrasa · ") })
        assertTrue("${steps()}", steps().size > 8 && steps()[0][0] == "0:00" && steps()[1][0] == "047")
        // The other way round along the same route
        val long = find<ProfileView>(R.id.profile).line!!.length
        val from = text(R.id.route_from_name)
        click(R.id.route_swap)
        waitFor("the way back") { text(R.id.route_to_name) == from && text(R.id.route_from_name) != from }
        assertEquals(long, find<ProfileView>(R.id.profile).line!!.length, 8000.0)
    }

    @Test
    fun searchForTheBike() {
        cycling(Range.TATRY)
        click(R.id.map_search)
        val list = find<ListView>(R.id.search_list)
        fun names() = (0 until minOf(6, list.adapter.count)).map { list.adapter.getView(it, null, list).findViewById<TextView>(R.id.row_name).text.toString() }
        action("Cyklotrasy")
        mapPicture("bike_search")
        assertTrue("${names()}", names().all { n -> bike.ways.any { it.title == n } })
        action("Všetko")
        find<android.widget.EditText>(R.id.search).setText("2864")
        assertEquals(listOf("2864 Na Hrebienok"), names())
        find<android.widget.EditText>(R.id.search).setText("hrebie")
        assertEquals("Hrebienok", names()[0])
        type("Hrebienok")
        assertEquals(MapPage.State.PLACE, page().state)
        action("Trasa sem")
        waitFor("the ride") { page().state == MapPage.State.ROUTE }
        idle()
        mapPicture("bike_route")
        println(clean(title) + " | " + clean(facts) + " | " + text(R.id.route_from_name))
        click(R.id.route_from)
        type("Starý Smokovec")
        waitFor("the other start") { text(R.id.route_from_name) == "Starý Smokovec" }
        assertEquals("35 min · 3,0 km · ↑ 270 m", clean(title))
    }

    @Test
    @Config(qualifiers = "sk-w360dp-h640dp-xhdpi")
    fun onASmallScreen() {
        cycling()
        mapPicture("bike_small")
        assertTrue("the map has ${map.height - find<View>(R.id.map_panel).height}", find<View>(R.id.map_panel).height < map.height * 0.62)
        page().show(way("047").places[5])
        idle()
        action("Prejsť celú trasu")
        waitFor("the ride") { page().state == MapPage.State.ROUTE }
        idle()
        mapPicture("bike_small_route")
        // The whole of it is seen between the bar and the panel
        val all = find<ProfileView>(R.id.profile).line!!.n.map { map.height / 2 - (it - map.n) / map.mpp }
        assertTrue("${all.min()} ${all.max()}", all.min() > map.topInset && all.max() < map.height - map.bottomInset)
    }

    @Test
    @Config(qualifiers = "en-rUS-w400dp-h880dp-xhdpi")
    fun inEnglish() {
        cycling()
        mapPicture("bike_english")
        assertTrue(title, title.startsWith("Ideas for rides: Little Carpathians"))
        page().show(way("047").places[5])
        idle()
        assertTrue(card(R.id.card_facts).text.toString(), clean(card(R.id.card_facts).text).startsWith("Red cycle route, 101 km on our map"))
        action("Ride the whole route")
        waitFor("the ride") { page().state == MapPage.State.ROUTE }
        action("Itinerary")
        idle()
        mapPicture("bike_english_steps")
        assertTrue(facts, "asphalt " in facts && "rough surface " in facts)
        assertTrue("${steps()}", steps().any { it[0] == "047" && it[2].startsWith("Red cycle route · ") })
    }

    @Test
    fun theBikeStaysForTheNextTime() {
        RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE).edit().putBoolean("bike", true).putBoolean("bike_mountain", true).commit()
        begin(Range.MALE_KARPATY)
        idle()
        assertTrue(find<View>(R.id.sport_bike).isSelected && find<View>(R.id.bike_mountain).isSelected)
        assertEquals(bike.ways.size, map.bike!!.ways.size)
    }

    @Test
    fun aRecordedRide() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE).edit().putBoolean("battery_told", true).putBoolean("background_agreed", true).commit()
        cycling(Range.TATRY)
        fun at(e: Double, n: Double, pause: Long) = Utm.toDegrees(e, n).let { (lat, lon) -> gps(lat, lon, pause) }
        val smokovec = Data.maps.places.first { it.name == "Starý Smokovec" }
        at(smokovec.e, smokovec.n, 2000)
        idle()
        page().show(Data.maps.places.first { it.name == "Hrebienok" })
        idle()
        action("Trasa sem")
        waitFor("the route") { page().state == MapPage.State.ROUTE }
        action("Vyraziť")
        if (ShadowDialog.getLatestDialog()?.isShowing == true) press(android.app.AlertDialog.BUTTON_POSITIVE)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the navigation") { RecordService.guide != null && RecordService.recorder != null }
        val route = RecordService.guide!!.plan.route
        var s = 0.0
        while (s < 900) {
            route.spot(s).let { at(it.e, it.n, 5000) }
            idle(50)
            if (s in 20.0..32.0) mapPicture("bike_going")
            s += 12
        }
        assertTrue("${RecordService.guide!!.done}", RecordService.guide!!.done!! > 700)
        assertTrue(text(R.id.map_recording), text(R.id.map_recording).startsWith("● Jazda sa nahráva"))
        action("Ukončiť")
        assertEquals("Ukončiť jazdu?", shadowOf(ShadowDialog.getLatestDialog() as android.app.AlertDialog).title)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        service!!.destroy()
        service = null
        waitFor("the saved ride") { page().state == MapPage.State.HIKE }
        mapPicture("bike_saved")
        click(R.id.map_back)
        idle()
        val list = find<ListView>(R.id.hikes_list)
        assertTrue(clean(list.adapter.getView(0, null, list).findViewById<TextView>(R.id.row_small).text).endsWith(" · bicykel"))
    }
}
