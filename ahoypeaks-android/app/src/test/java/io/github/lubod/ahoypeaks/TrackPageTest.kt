package io.github.lubod.ahoypeaks

import android.Manifest
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Looper
import android.view.View
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

/** Files with routes in the app. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "sk-w400dp-h880dp-xhdpi")
class TrackPageTest : Phone() {
    private val app get() = RuntimeEnvironment.getApplication()
    private val prefs get() = app.getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE)
    private var files = 0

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
    private fun place(name: String) = Data.place(name)
    private fun steps() = find<LinearLayout>(R.id.map_stops).let { b -> (0 until b.childCount).map { i -> listOf(R.id.row_sign, R.id.row_name, R.id.row_small, R.id.row_right).map { clean(b.getChildAt(i).findViewById<TextView>(it).text) } } }
    private fun rows() = find<ListView>(R.id.hikes_list).let { l -> (0 until l.adapter.count).map { i -> l.adapter.getView(i, null, l).let { v -> listOf(R.id.row_name, R.id.row_small, R.id.row_right).map { clean(v.findViewById<TextView>(it).text) } } } }
    private fun dialog() = shadowOf(ShadowDialog.getLatestDialog() as AlertDialog)

    /** An address under which another app gives the file. */
    private fun file(text: String): Uri = Uri.parse("content://other.app/files/${++files}").also { shadowOf(app.contentResolver).registerInputStream(it, text.byteInputStream()) }

    private fun hike(name: String = "Na Térynku", type: String? = null, from: String = "Hrebienok", to: String = "Téryho chata") =
        TrackTest.gpx(Plan.make(Data.maps, place(from), listOf(place(to)), 715)!!.route, 8.0, 4.0, name, type)

    private fun wild(name: String = "Cez vinohrady", type: String? = null) =
        TrackTest.gpx(Plan.bike(Data.maps, place("Pezinok"), listOf(place("Modra")), 715, true)!!.route, 10.0, 4.0, name, type)

    /** Another app opens the file while this one runs. */
    private fun open(text: String) {
        activity.let { MainActivity::class.java.getDeclaredMethod("onNewIntent", Intent::class.java).apply { isAccessible = true }.invoke(it, Intent(Intent.ACTION_VIEW, file(text))) }
        idle()
    }

    private fun opened() {
        waitFor("the route") { page().state == MapPage.State.ROUTE && find<ProfileView>(R.id.profile).line != null }
        activity.window.decorView.viewTreeObserver.dispatchOnPreDraw()
        idle()
    }

    @Test
    fun aFileOpensTheApp() {
        sent = Intent(Intent.ACTION_VIEW, file(hike()))
        begin()
        opened()
        mapPicture("track_open")
        assertEquals("Na Térynku\npo značkách 6,2 km", clean(facts))
        assertTrue(clean(title), clean(title).startsWith("2 h 35 min · 6,2 km · ↑ 7"))
        assertEquals("Téryho chata", text(R.id.route_to_name))
        assertEquals("Hrebienok", text(R.id.route_from_name))
        assertEquals("", text(R.id.map_warning))
        assertFalse(seen().filterIsInstance<android.widget.Button>().any { it.text == "Pridať zastávku" })
        action("Rozpis trasy")
        println(steps().joinToString("\n"))
        mapPicture("track_plan")
        assertEquals(listOf("0:00", "Hrebienok"), steps()[0].take(2))
        assertTrue(steps().any { it[1] == "Zelená značka" || it[1] == "Červená značka" })
        assertTrue(steps().any { it[1] == "Zamkovského chata" })
        // And back
        click(R.id.route_swap)
        waitFor("the way back") { text(R.id.route_from_name) == "Téryho chata" }
        idle()
        assertTrue(clean(title), clean(title).contains(" 6,2 km · ↑ "))
        assertEquals("Hrebienok", text(R.id.route_to_name))
        click(R.id.route_swap)
        waitFor("the way there") { text(R.id.route_from_name) == "Hrebienok" }
        // The same route is there the next time
        val kept = Plan.read(prefs.getString(MapPage.ROUTE, null)!!)!!
        assertEquals("Na Térynku", Plan.make(Maps.of(app), kept[0], kept.drop(1), 715)!!.track!!.name)
        // With another start the map leads to it
        click(R.id.route_from)
        type("Starý Smokovec")
        waitFor("the other start") { text(R.id.route_from_name) == "Starý Smokovec" }
        idle()
        assertEquals("Na Térynku", clean(facts).lines()[0])
        println(clean(title))
        assertTrue(page().state == MapPage.State.ROUTE)
        click(R.id.route_from)
        mapPicture("track_start")
        type("")
        idle()
    }

    @Test
    fun offTheTrailsOnFootAndOnTheBike() {
        begin(Range.MALE_KARPATY)
        open(wild())
        opened()
        mapPicture("track_wild")
        println(clean(facts) + "\n" + clean(text(R.id.map_warning)))
        assertTrue(clean(facts), Regex("Cez vinohrady\npo značkách .* · mimo nich .* km").matches(clean(facts)))
        assertTrue(clean(text(R.id.map_warning)).contains("vedie mimo značených chodníkov a ciest"))
        action("Rozpis trasy")
        mapPicture("track_wild_plan")
        println(steps().joinToString("\n"))
        action("Skryť rozpis")
        // The same on the bike
        assertTrue(find<View>(R.id.map_sports).isVisible && !find<View>(R.id.sport_ski).isVisible)
        click(R.id.sport_bike)
        waitFor("the ride") { clean(facts).contains("asfalt") }
        idle()
        mapPicture("track_bike")
        println(clean(title) + "\n" + clean(facts) + "\n" + clean(text(R.id.map_warning)))
        assertTrue(find<View>(R.id.sport_bike).isSelected)
        assertEquals("Cez vinohrady", clean(facts).lines()[0])
        assertEquals("Pezinok", text(R.id.route_from_name))
        // A file that says it is for the bike
        click(R.id.route_close)
        click(R.id.sport_walk)
        open(wild("Okruh na bicykli", "cycling"))
        opened()
        assertTrue(find<View>(R.id.sport_bike).isSelected)
        assertEquals("Okruh na bicykli", clean(facts).lines()[0])
    }

    @Test
    fun routesStayUnderHikes() {
        begin()
        click(R.id.tab_hikes)
        assertEquals(0, rows().size)
        action("Otvoriť súbor GPX")
        val asked = shadowOf(activity).nextStartedActivityForResult
        assertEquals(Intent.ACTION_OPEN_DOCUMENT, asked.intent.action)
        shadowOf(activity).receiveResult(asked.intent, android.app.Activity.RESULT_OK, Intent().setData(file(hike())))
        opened()
        click(R.id.route_close)
        open(wild("Okruh na bicykli", "cycling"))
        opened()
        click(R.id.route_close)
        click(R.id.tab_hikes)
        picture("track_list")
        println(rows())
        assertEquals("Trasy zo súborov", rows()[0][1])
        assertEquals(setOf("Na Térynku", "Okruh na bicykli"), rows().drop(1).map { it[0] }.toSet())
        assertTrue(rows().first { it[0] == "Okruh na bicykli" }[1].endsWith(" · bicykel"))
        find<ListView>(R.id.hikes_list).let { l -> shadowOf(l).performItemClick(rows().indexOfFirst { it[0] == "Na Térynku" }) }
        opened()
        assertEquals("Na Térynku", clean(facts).lines()[0])
        action("Zmazať")
        assertTrue(dialog().message.toString().contains("„Na Térynku“"))
        press(AlertDialog.BUTTON_POSITIVE)
        idle()
        assertTrue(find<View>(R.id.hikes_page).isVisible)
        assertEquals(listOf("Okruh na bicykli"), rows().drop(1).map { it[0] })
        click(R.id.tab_map)
        assertEquals(MapPage.State.HOME, page().state)
        assertNull(prefs.getString(MapPage.ROUTE, null))
    }

    @Test
    fun filesThatAreNoRoutes() {
        begin()
        fun says(text: String, words: String) {
            ShadowDialog.reset()
            open(text)
            waitFor(words) { ShadowDialog.getLatestDialog() != null }
            assertEquals(words, dialog().message.toString())
            press(AlertDialog.BUTTON_POSITIVE)
            assertFalse(find<View>(R.id.message).isVisible)
            assertEquals(MapPage.State.HOME, page().state)
        }
        says("no xml at all", "Tento súbor sa nedá prečítať ako trasa GPX.")
        says(hike().dropLast(2000), "Tento súbor sa nedá prečítať ako trasa GPX.")
        says("<gpx><wpt lat='49.1' lon='20.2'><name>Lavička</name></wpt></gpx>", "V súbore nie je trasa, len jednotlivé body alebo nič.")
        says("<gpx><trk><trkseg><trkpt lat='40.1' lon='-3.2'/><trkpt lat='40.2' lon='-3.2'/></trkseg></trk></gpx>", "Táto trasa leží mimo našich máp.")
        // Nothing from this phone, only what another app gives
        activity.let { MainActivity::class.java.getDeclaredMethod("onNewIntent", Intent::class.java).apply { isAccessible = true }.invoke(it, Intent(Intent.ACTION_VIEW, Uri.parse("file:///data/data/io.github.lubod.ahoypeaks/shared_prefs/ahoypeaks.xml"))) }
        idle()
        assertFalse(find<View>(R.id.message).isVisible)
        // More routes in one file
        ShadowDialog.reset()
        val second = hike("Druhý deň", to = "Zamkovského chata")
        open(hike("Prvý deň").replace("</gpx>", second.substring(second.indexOf("<trk>"))))
        waitFor("the choice") { ShadowDialog.getLatestDialog() != null }
        println(dialog().items.map(::clean))
        assertEquals(listOf("Prvý deň", "Druhý deň"), dialog().items.map { clean(it).substringBefore(" · ") })
        dialog().clickOnItem(1)
        opened()
        assertEquals("Druhý deň", clean(facts).lines()[0])
    }

    @Test
    fun ledAlongAFile() {
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        prefs.edit().putBoolean("battery_told", true).putBoolean("background_agreed", true).commit()
        begin()
        fun at(e: Double, n: Double) = Utm.toDegrees(e, n).let { (lat, lon) -> gps(lat, lon, 12_000) }
        val start = place("Hrebienok")
        at(start.e, start.n)
        idle()
        open(hike())
        opened()
        // The phone is at its beginning, so the route begins there
        assertEquals("Moja poloha", text(R.id.route_from_name))
        action("Vyraziť")
        if (ShadowDialog.getLatestDialog()?.isShowing == true) press(AlertDialog.BUTTON_POSITIVE)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the navigation") { RecordService.guide != null && RecordService.recorder != null }
        val route = RecordService.guide!!.plan.route
        val told = LinkedHashSet<String>()
        var s = 0.0
        while (s < 1200) {
            route.spot(s).let { at(it.e, it.n) }
            idle(50)
            told.add(page().next()!!.replace(Regex("[0-9 ]+m"), "…"))
            if (s in 1000.0..1015.0) mapPicture("track_going")
            s += 15
        }
        println(told)
        assertTrue("${RecordService.guide!!.done}", RecordService.guide!!.done!! > 1100)
        // Off the way, and a new one from there to the rest of it
        val p = route.spot(1200.0)
        for (k in 1..12) at(p.e - 15.0 * k, p.n - 15.0 * k).also { idle(50) }
        waitFor("the lost way") { page().refresh(); seen().filterIsInstance<android.widget.Button>().any { it.text == "Nová trasa odtiaľto" } }
        val before = RecordService.guide
        action("Nová trasa odtiaľto")
        waitFor("the new route") { RecordService.guide !== before }
        idle()
        val new = RecordService.guide!!.plan
        println("${new.route.length} ${route.length}")
        assertEquals("Na Térynku", new.track!!.name)
        assertTrue(new.route.length < route.length - 700)
        mapPicture("track_again")
        // Android ends the app and starts the service again
        val kept = Plan.read(prefs.getString(MapPage.ROUTE, null)!!)!!
        assertEquals(new.route.length, Plan.make(Maps.of(app), kept[0], kept.drop(1), 715)!!.route.length, 60.0)
        // Another file while being led
        ShadowDialog.reset()
        open(hike("Iná", to = "Zamkovského chata"))
        waitFor("the question") { ShadowDialog.getLatestDialog() != null }
        assertEquals("Práve ideš po inej trase. Nahradiť ju touto?", dialog().message.toString())
        press(AlertDialog.BUTTON_NEGATIVE)
        assertEquals("Na Térynku", RecordService.guide!!.plan.track!!.name)
    }

    /** Whatever is open, a file from another app comes over it. */
    @Test
    fun overOtherPages() {
        begin()
        search("Rysy")
        open(hike())
        opened()
        click(R.id.route_from)
        assertTrue(find<View>(R.id.search_page).isVisible)
        open(hike("Druhá", to = "Zamkovského chata"))
        waitFor("the second route") { page().state == MapPage.State.ROUTE && clean(facts).startsWith("Druhá") }
        assertFalse(find<View>(R.id.search_page).isVisible)
        action("Prejsť v 3D")
        waitFor("the walk") { page().walk.open }
        open(hike())
        waitFor("the first route") { page().state == MapPage.State.ROUTE && clean(facts).startsWith("Na Térynku") }
        assertFalse(page().walk.open)
        click(R.id.route_close)
        click(R.id.map_menu)
        open(hike())
        opened()
        picture("track_over_menu")
        assertTrue(find<View>(R.id.map_page).isVisible && find<View>(R.id.map_ends).isVisible)
    }

    @Test
    fun fromSkiingOnFoot() {
        MapPage.day = 115
        begin()
        click(R.id.sport_ski)
        idle()
        assertTrue(page().resort != null)
        open(hike())
        opened()
        assertNull(page().resort)
        assertTrue(find<View>(R.id.sport_walk).isSelected && !find<View>(R.id.sport_ski).isVisible)
        // In the winter the trail to the hut stays open, but the map reminds of snow
        println(clean(text(R.id.map_warning)))
        assertTrue(text(R.id.map_warning).isNotEmpty())
        click(R.id.route_close)
        assertTrue(find<View>(R.id.sport_ski).isVisible)
    }

    @Test
    @Config(qualifiers = "en-rUS-w400dp-h880dp-xhdpi")
    fun inEnglish() {
        begin(Range.MALE_KARPATY)
        open(wild("Through the vineyards"))
        opened()
        action("Itinerary")
        mapPicture("track_english")
        println(clean(facts) + "\n" + clean(text(R.id.map_warning)) + "\n" + steps().joinToString("\n"))
        assertTrue(clean(facts).startsWith("Through the vineyards\non marked trails "))
        assertTrue(steps().any { it[1] == "Red trail" })
    }
}
