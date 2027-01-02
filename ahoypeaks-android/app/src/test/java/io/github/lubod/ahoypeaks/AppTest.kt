package io.github.lubod.ahoypeaks

import android.Manifest
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.location.LocationManager
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import org.robolectric.shadows.ShadowTextToSpeech
import java.time.Duration

/** Goes through the app without a camera and without sensors. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "sk-w400dp-h880dp-xhdpi")
class AppTest : Phone() {
    private fun dialog() = ShadowDialog.getLatestDialog() as android.app.AlertDialog
    private fun idle(ms: Long = 300) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))
    private fun names() = find<ListView>(R.id.search_list).adapter.let { a -> (0 until a.count).map { a.getItem(it) as Row } }

    /** The phone knows where it is. */
    private fun outside(): Context = RuntimeEnvironment.getApplication().also { app ->
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
    }

    @Test
    fun firstStart() {
        begin(null)
        assertEquals("Kam chodíš do hôr?", title)
        assertFalse(find<View>(R.id.tabs).isVisible || find<View>(R.id.map_box).isVisible)
        mapPicture("app_first")
        action("Nízke Tatry")
        assertEquals("Tipy na túry: Nízke Tatry", title)
        assertTrue(find<View>(R.id.tabs).isVisible && find<View>(R.id.map_box).isVisible && find<View>(R.id.tab_map).isSelected)
        waitFor("the tips") { page().tipsShown.isNotEmpty() }
        idle()
        mapPicture("app_home")
        // Every tip is a route from a trailhead
        val tip = page().tipsShown.first()
        assertTrue(tip.from!!.name, Range.NIZKE_TATRY.of(Data.land).any { it.away(tip.to.e, tip.to.n) == 0.0 })
        (find<android.view.ViewGroup>(R.id.map_tips_row).getChildAt(0) as Button).performClick()
        waitFor("the route of the tip") { text(R.id.route_to_name) == tip.to.name && find<View>(R.id.map_ends).isVisible }
        assertEquals(tip.from.name, text(R.id.route_from_name))
        assertTrue(title, title.startsWith(Words.time(tip.minutes)))
        idle()
        mapPicture("app_tip")
        // Back closes the route, then the app
        activity.onBackPressedDispatcher.onBackPressed()
        idle()
        assertEquals("Tipy na túry: Nízke Tatry", title)
        activity.onBackPressedDispatcher.onBackPressed()
        assertTrue(activity.isFinishing)
        // The question is asked only once
        val next = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        waitFor("the maps again") { next.findViewById<View>(R.id.map_page).isVisible }
        assertFalse(next.findViewById<View>(R.id.map_ranges).isVisible)
        next.finish()
    }

    @Test
    fun searchAndView() {
        begin()
        click(R.id.map_search)
        assertTrue(names().size == 100 && names().all { it.right.isEmpty() })
        picture("app_search_empty")
        find<EditText>(R.id.search).setText("krivan")
        val found = names()
        assertTrue("${found.map { it.name + it.small }}", found[0].name == "Kriváň" && found[0].small == "Národný vrchol Slovenska, 2\u00A0494\u00A0m\u00A0n.\u00A0m." && found.count { it.name == "Kriváň" } > 2)
        idle()
        picture("app_search")
        action("Chaty")
        assertTrue(names().isEmpty() && find<View>(R.id.search_nothing).isVisible)
        find<EditText>(R.id.search).setText("")
        assertTrue("${names().map { it.small }}", names().size > 20 && names().take(5).any { it.small.startsWith("Chata") })
        action("S príbehom")
        picture("app_search_story")
        // Back closes only the search
        activity.onBackPressedDispatcher.onBackPressed()
        assertFalse(find<View>(R.id.search_page).isVisible)

        search("krivan")
        assertEquals("▲ Kriváň", card(R.id.card_title).text.toString())
        mapPicture("app_place")
        action("Výhľad odtiaľ")
        val sky = find<SkyView>(R.id.sky)
        waitFor("the panorama") { sky.panorama != null && !find<View>(R.id.message).isVisible }
        assertEquals("Výhľad: Kriváň", text(R.id.view_title))
        assertFalse(find<View>(R.id.tabs).isVisible)
        picture("app_view")
        assertTrue(sky.names().toString(), sky.names().size > 3)
        // The finger turns the land
        val before = sky.names()
        sky.onDrag(-700f, 0f)
        picture("app_turned")
        assertFalse(before == sky.names())
        // A tap on a name opens the same card as on the map
        val seen = sky.panorama!!.seen.first()
        sky.onPlace(seen)
        idle(600)
        assertTrue(card(R.id.card_title).text.endsWith(seen.place.name))
        assertEquals(Data.maps.facts.has(seen.place), seen().any { it.id == R.id.card_story })
        picture("app_card")
        activity.onBackPressedDispatcher.onBackPressed()
        assertTrue(find<View>(R.id.camera_view).isVisible)
        // Back to the same place on the map
        click(R.id.camera_back)
        assertEquals("▲ Kriváň", card(R.id.card_title).text.toString())
        assertTrue(find<View>(R.id.map_page).isVisible && sky.panorama == null)
        // The view leads to a walk there and the walk back to the map
        action("Výhľad odtiaľ")
        waitFor("the panorama again") { sky.panorama != null }
        sky.onPlace(sky.panorama!!.seen.first { it.place.name != "Kriváň" })
        action("Ukázať na mape")
        assertFalse(card(R.id.card_title).text.endsWith("Kriváň"))
        action("Výhľad odtiaľ")
        action("Prejsť sa tu v 3D")
        assertTrue(find<View>(R.id.walk_page).isVisible && page().walk.walker!!.wanted > 40)
        action("Späť na mapu")
        assertTrue(find<View>(R.id.map_page).isVisible)
        click(R.id.card_close)
        idle()
    }

    @Test
    fun routeFromHome() {
        begin()
        mapPicture("map_empty")
        search("teryho chata")
        assertTrue(seen().any { it.id == R.id.card_story } && card(R.id.card_story_text).text.startsWith("Téryho chata (hovorovo"))
        assertEquals("Chata pri Piatich Spišských plesách, 2\u00A0015\u00A0m\u00A0n.\u00A0m.", card(R.id.card_facts).text.lines()[0])
        mapPicture("map_place")
        // The app does not know where the phone is, so the route begins at the nearest trailhead
        action("Trasa sem")
        waitFor("the route") { find<View>(R.id.map_ends).isVisible && title.contains("km") }
        assertEquals("Téryho chata", text(R.id.route_to_name))
        assertTrue(text(R.id.route_from_name), find<View>(R.id.route_from_note).isVisible && text(R.id.route_from_name) != "Téryho chata")
        assertFalse(find<View>(R.id.tabs).isVisible)
        // Another start
        click(R.id.route_from)
        picture("app_from")
        assertEquals("Vybrať na mape", names()[0].name)
        assertTrue("${names().map { it.name }}", names().drop(1).take(4).any { it.name == "Hrebienok" })
        type("hrebienok")
        waitFor("the route from Hrebienok") { text(R.id.route_from_name) == "Hrebienok" }
        assertEquals("2\u00A0h 35\u00A0min · 6,3\u00A0km · ↑\u00A0750\u00A0m", title)
        assertFalse(find<View>(R.id.route_from_note).isVisible)
        assertTrue(find<View>(R.id.profile).isVisible)
        mapPicture("map_route")
        // At home the walk in 3D comes first
        find<android.view.ViewGroup>(R.id.map_actions).let { row -> assertEquals(listOf("Prejsť v 3D", "Vyraziť"), listOf(0, 1).map { (row.getChildAt(it) as Button).text.toString() }) }
        // The finger on the profile
        find<ProfileView>(R.id.profile).let { p ->
            val ev = MotionEvent.obtain(0, 0, MotionEvent.ACTION_DOWN, p.width * 0.7f, 60f, 0)
            p.dispatchTouchEvent(ev)
            assertTrue(facts, facts.contains("od začiatku"))
            assertTrue(map.pointer != null)
            mapPicture("map_pointer")
            p.dispatchTouchEvent(ev.apply { action = MotionEvent.ACTION_UP })
            assertEquals(null, map.pointer)
        }
        action("Rozpis trasy")
        val rows = find<android.view.ViewGroup>(R.id.map_stops).let { box -> (0 until box.childCount).map { box.getChildAt(it) } }
        fun part(row: View, id: Int) = row.findViewById<TextView>(id).text.toString()
        assertEquals("0:00 Hrebienok", part(rows.first(), R.id.row_sign) + " " + part(rows.first(), R.id.row_name))
        assertEquals("2:34 Téryho chata", part(rows.last(), R.id.row_sign) + " " + part(rows.last(), R.id.row_name))
        assertTrue(rows.any { part(it, R.id.row_name) == "Zamkovského chata" && part(it, R.id.row_small).endsWith("ďalej zelená značka") })
        mapPicture("map_stops")
        // The list leaves a part of the map free
        assertTrue(find<View>(R.id.map_panel).height < map.height * 0.63)
        action("Skryť rozpis")
        // A stop on the way stays on the way, another hut is the next goal
        action("Pridať zastávku")
        type("rainerova chata")
        waitFor("the stop") { text(R.id.route_to_name) == "Rainerova chata › Téryho chata" }
        action("Pridať zastávku")
        type("zbojnicka chata")
        waitFor("the longer route") { text(R.id.route_to_name) == "Rainerova chata › Téryho chata › Zbojnícka chata" }
        mapPicture("map_further")
        click(R.id.route_swap)
        waitFor("the way back") { text(R.id.route_from_name) == "Zbojnícka chata" && text(R.id.route_to_name).endsWith("› Hrebienok") }

        // The start can be any place of the map
        click(R.id.route_from)
        shadowOf(find<ListView>(R.id.search_list)).performItemClick(0)
        idle()
        assertEquals("Odkiaľ pôjdeš?", title)
        mapPicture("map_pointing")
        RouteTest.place("Starý Smokovec").let { map.onPoint(it.e, it.n) }
        waitFor("the route from the point") { text(R.id.route_from_name) == "Vybraný bod" }

        // The next start of the app still knows the route
        val goals = text(R.id.route_to_name)
        val next = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        waitFor("the route again") { next.findViewById<TextView>(R.id.route_to_name).text.toString() == goals }
        next.finish()
        click(R.id.route_close)
        assertTrue(find<View>(R.id.map_box).isVisible && map.route == null)
    }

    /** Both buttons of a window are whole also in a narrow phone, and so is everything else. */
    @Test
    @Config(sdk = [35], qualifiers = "sk-w360dp-h740dp-xhdpi")
    fun narrowPhone() {
        begin(null)
        mapPicture("app_narrow_first")
        val map = find<MapView>(R.id.map)
        for (a in Data.land.areas) assertTrue("${a.name} ${map.mpp}", kotlin.math.abs(a.west - map.e) < map.width / 2 * map.mpp && kotlin.math.abs(a.east - map.e) < map.width / 2 * map.mpp)
        fun darkClock() = androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView).isAppearanceLightStatusBars
        assertTrue(darkClock())
        // The tips belong to the chosen mountains and not to those under the panel
        fun aWhile() = org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(700))
        for (r in Range.entries) {
            activity.getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE).edit().remove(MapPage.RANGE).commit()
            aWhile()
            action(activity.getString(r.title))
            map.viewTreeObserver.dispatchOnPreDraw()
            aWhile()
            assertEquals(activity.getString(R.string.tips_range, activity.getString(r.title)), title)
        }
        mapPicture("app_narrow_home")
        click(R.id.map_menu)
        picture("app_menu")
        assertFalse(darkClock())
        seen().filterIsInstance<TextView>().first { it.text.toString() == "O aplikácii a súkromí" }.let { (it.parent.parent as View).performClick() }
        idle()
        picture("app_about_narrow", dialog().window!!.decorView)
        val (close, rules) = listOf(android.app.AlertDialog.BUTTON_POSITIVE, android.app.AlertDialog.BUTTON_NEGATIVE).map { dialog().getButton(it) }
        assertEquals("side by side", close.top, rules.top)
        assertTrue(rules.left >= 0 && rules.right <= close.left)
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
        assertEquals(activity.getString(R.string.privacy_link), shadowOf(activity).nextStartedActivity.dataString)
        // A switch of the menu
        val prefs = activity.getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE)
        seen().filterIsInstance<TextView>().first { it.text.toString() == "Mapa sa otáča podľa chôdze" }.let { (it.parent.parent as View).performClick() }
        assertTrue(prefs.getBoolean(MapPage.AHEAD, false) && map.ahead)
        for (name in listOf("Ako na to", "Presnosť a zdroje", "Ktoré názvy ukazovať")) {
            seen().filterIsInstance<TextView>().first { it.text.toString() == name }.let { (it.parent.parent as View).performClick() }
            idle()
            picture("app_menu_${name.length}", dialog().window!!.decorView)
            press(android.app.AlertDialog.BUTTON_POSITIVE)
        }
        activity.onBackPressedDispatcher.onBackPressed()
        assertFalse(find<View>(R.id.menu_page).isVisible)
        planned("hrebienok", "teryho chata")
        mapPicture("app_narrow_route")
        // Nothing is cut off
        for (b in seen().filterIsInstance<Button>()) assertTrue("${b.text}", b.layout == null || b.layout.lineCount <= 2 && (0 until b.layout.lineCount).none { b.layout.getEllipsisCount(it) > 0 })
    }

    @Test
    @Config(sdk = [35], qualifiers = "sk-w880dp-h400dp-land-xhdpi")
    fun mapInALowWindow() {
        RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", Context.MODE_PRIVATE).edit()
            .putString("route", "start\tPodlesok\t${RouteTest.place("Podlesok").e}\t${RouteTest.place("Podlesok").n}\t540\t\nsight\tKláštorisko\t${RouteTest.place("Kláštorisko").e}\t${RouteTest.place("Kláštorisko").n}\t760\t").commit()
        begin()
        waitFor("the route") { text(R.id.route_to_name) == "Kláštorisko" }
        mapPicture("map_low")
        val panel = find<View>(R.id.map_panel)
        assertTrue("${panel.width} ${panel.height}", panel.width < map.width * 0.6 && panel.height <= map.height)
        assertTrue("the route box beside the panel", find<View>(R.id.map_top).left >= panel.right)
        action("Prejsť v 3D")
        picture("app_walk_low")
        assertTrue(find<View>(R.id.walk_panel).let { it.width < map.width * 0.6 && it.height < map.height * 0.8 })
        click(R.id.walk_close)
        click(R.id.route_close)
        search("klastorisko")
        mapPicture("map_low_place")
        assertTrue(card(R.id.card_main).let { it.isVisible && it.height > 0 })
    }

    @Test
    fun hikeWithoutARoute() {
        val app = outside()
        begin()
        val way = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Zamkovského chata"))!!
        fun walk(metres: Double, side: Double = 0.0) = way.spot(metres).let { Utm.toDegrees(it.e + side, it.n) }.let { (lat, lon) -> gps(lat, lon) }

        // The first position may be far from the truth
        click(R.id.map_me)
        gps(37.4220, -122.0840)
        idle()
        assertTrue(org.robolectric.shadows.ShadowToast.getTextOfLatestToast().startsWith("Si mimo našich máp"))
        walk(0.0)
        waitFor("the position") { map.me != null && title == "Kam odtiaľto" }
        assertTrue(facts, facts.contains("Hrebienok"))
        waitFor("the tips from here") { page().tipsShown.isNotEmpty() && page().tipsShown.all { it.from == null } }
        idle()
        mapPicture("app_home_there")
        // Without an agreement nothing is recorded
        action("Vyraziť bez trasy")
        picture("app_background", dialog().window!!.decorView)
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
        assertEquals(null, shadowOf(app as android.app.Application).nextStartedService)
        action("Vyraziť bez trasy")
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        press(android.app.AlertDialog.BUTTON_NEGATIVE) // the advice about the battery
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null }
        for (i in 0..20) walk(i * 30.0)
        waitFor("the points") { (RecordService.recorder?.sums()?.points ?: 0) >= 20 }
        idle(600)
        val sums = text(R.id.map_recording)
        assertTrue(sums, Regex("● Túra sa nahráva: (5[6-9]0|600)\u00A0m, 10\u00A0min").matches(sums))
        assertFalse(find<View>(R.id.tabs).isVisible)
        mapPicture("map_recording")

        // Android ends the app, the service starts again and goes on with the same hike
        val before = RecordService.recorder!!.sums()
        service!!.destroy()
        assertEquals(null, RecordService.recorder)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the old points") { (RecordService.recorder?.sums()?.points ?: 0) >= before.points }
        assertEquals(before.metres, RecordService.recorder!!.sums().metres, 1.0)
        for (i in 21..30) walk(i * 30.0)
        waitFor("more points") { RecordService.recorder!!.sums().points >= before.points + 9 }

        // On the way a goal is chosen; the route begins where the phone is and the hike goes on
        search("zamkovskeho chata")
        assertTrue(card(R.id.card_facts).text.contains("od teba na"))
        action("Trasa sem")
        waitFor("the route") { text(R.id.route_from_name) == "Moja poloha" && find<View>(R.id.map_ends).isVisible }
        find<android.view.ViewGroup>(R.id.map_actions).let { assertEquals("Vyraziť", (it.getChildAt(0) as Button).text.toString()) }
        mapPicture("map_planned_there")
        action("Vyraziť")
        walk(905.0)
        idle(600)
        assertTrue(RecordService.guide != null && title.contains("· cieľ "))
        // The route is left, the hike still goes on
        action("Ukončiť")
        picture("app_end", dialog().window!!.decorView)
        press(android.app.AlertDialog.BUTTON_NEUTRAL)
        assertTrue(RecordService.guide == null && RecordService.recorder != null && map.route == null)

        // The end saves it and shows it
        action("Ukončiť")
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        service!!.destroy()
        service = null
        waitFor("the hike") { title.startsWith("Hrebienok") }
        assertTrue(facts, facts.contains("v pohybe"))
        assertTrue(find<View>(R.id.tabs).isVisible && find<View>(R.id.tab_hikes).isSelected)
        idle()
        mapPicture("map_hike")
        val hikes = RecordService.hikes(app)
        val saved = hikes.all().single()
        assertFalse(hikes.current.exists())
        val gpx = Hikes.gpx(saved.name, hikes.steps(saved.file))
        assertTrue(gpx, gpx.contains("<trkpt lat=\"49.15") && gpx.contains("<ele>12") && Regex("<trkpt").findAll(gpx).count() >= 30)
        javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(gpx.byteInputStream())
        // The list of hikes and back
        click(R.id.map_back)
        assertTrue(find<View>(R.id.hikes_page).isVisible && text(R.id.hikes_sums).startsWith("Spolu "))
        picture("app_hikes")
        shadowOf(find<ListView>(R.id.hikes_list)).performItemClick(0)
        waitFor("the hike again") { find<View>(R.id.map_page).isVisible && title == saved.name }
        // From it straight to the map
        click(R.id.tab_map)
        assertEquals("Kam odtiaľto", title)
        assertTrue(find<View>(R.id.tab_map).isSelected && !find<View>(R.id.map_back).isVisible)
        click(R.id.tab_hikes)
        shadowOf(find<ListView>(R.id.hikes_list)).performItemClick(0)
        waitFor("the hike once more") { find<View>(R.id.map_page).isVisible && title == saved.name }
        action("Zmazať")
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        assertTrue(hikes.all().isEmpty())
        assertTrue(text(R.id.hikes_sums).startsWith("Zatiaľ tu nič nie je"))
        picture("app_hikes_empty")
        click(R.id.tab_map)
        assertEquals("Kam odtiaľto", title)
    }

    @Test
    fun leadsAlongTheRoute() {
        val app = outside()
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("sk-online", java.util.Locale.forLanguageTag("sk-SK"), 500, 100, true, emptySet()))
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("sk-here", java.util.Locale.forLanguageTag("sk-SK"), 300, 100, false, emptySet()))
        begin(Range.SLOVENSKY_RAJ)
        val way = RouteTest.route(RouteTest.place("Podlesok"), RouteTest.place("Kláštorisko"))!!
        // To the right of the way
        fun walk(metres: Double, side: Double = 0.0) = way.spot(metres).let { p ->
            val q = way.spot(metres + 10)
            val far = Math.hypot(q.e - p.e, q.n - p.n)
            Utm.toDegrees(p.e + (q.n - p.n) / far * side, p.n - (q.e - p.e) / far * side)
        }.let { (lat, lon) -> gps(lat, lon, 15_000) }
        fun said() = ShadowTextToSpeech.getLastTextToSpeechInstance()?.let { shadowOf(it).lastSpokenText }
        fun notice() = shadowOf(app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).getNotification(1)?.extras
        fun strip() = find<View>(R.id.map_turn).let { if (!it.isVisible) "" else listOf(R.id.turn_arrow, R.id.turn_words).map { id -> it.findViewById<TextView>(id) }.filter { t -> t.isVisible }.joinToString(" ") { t -> t.text } }

        walk(0.0)
        waitFor("the position") { map.me != null }
        search("klastorisko")
        action("Trasa sem")
        waitFor("the route") { text(R.id.route_from_name) == "Moja poloha" && title.contains("km") }
        mapPicture("map_before")
        action("Vyraziť")
        press(android.app.AlertDialog.BUTTON_POSITIVE) // the position with the screen off
        press(android.app.AlertDialog.BUTTON_NEGATIVE) // the advice about the battery
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null && RecordService.guide != null }
        walk(5.0)
        waitFor("the voice") { ShadowTextToSpeech.getLastTextToSpeechInstance() != null }
        shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).onInitListener?.onInit(android.speech.tts.TextToSpeech.SUCCESS)
        idle()
        assertEquals(false, Voice.missing)
        assertEquals("sk-here", ShadowTextToSpeech.getLastTextToSpeechInstance().voice.name)
        assertTrue("${said()}", said()!!.startsWith("Do cieľa je to 4,8 kilometra, asi 1 hodinu a "))
        for (i in 1..9) walk(5.0 + i * 15)
        assertTrue(strip(), Regex("↖ O (1[789]0|2[012]0)\u00A0m drž sa vľavo, po červenej").matches(strip()))
        assertTrue(title, Regex("1\u00A0h \\d+\u00A0min · 4,7\u00A0km · cieľ .*").matches(title))
        assertTrue(facts, facts.startsWith("Ďalej ") && facts.endsWith("›"))
        assertEquals(strip(), notice()!!.getCharSequence(android.app.Notification.EXTRA_TITLE).toString())
        assertTrue(notice()!!.getCharSequence(android.app.Notification.EXTRA_TEXT).toString().startsWith("Do cieľa 4,7"))
        map.azimuth = -2.2
        map.course = -2.2
        repeat(40) { activity.window.decorView.draw(Canvas(Bitmap.createBitmap(800, 1760, Bitmap.Config.ARGB_8888))) }
        mapPicture("map_leading")
        click(R.id.map_facts)
        assertTrue(find<View>(R.id.map_stops).isVisible)
        mapPicture("map_leading_stops")
        click(R.id.map_facts)

        // The camera shows the same turn and leads back to the hike
        shadowOf(app as android.app.Application).grantPermissions(Manifest.permission.CAMERA)
        action("Kamera")
        waitFor("the camera") { find<View>(R.id.camera_page).isVisible && find<SkyView>(R.id.sky).panorama != null }
        idle(600)
        assertTrue(find<View>(R.id.camera_turn).isVisible && !find<View>(R.id.tabs).isVisible)
        picture("app_camera_hike")
        action("Späť na túru")
        assertTrue(find<View>(R.id.map_page).isVisible)

        // The same in the 3D walk: the person is where the phone is
        action("3D")
        val walker = page().walk.walker!!
        assertTrue(walker.live)
        assertEquals(140.0, walker.at, 6.0)
        assertTrue(find<View>(R.id.walk_me).isSelected)
        assertFalse(find<View>(R.id.walk_speed).isVisible)
        walk(140.0, 3.0)
        idle()
        repeat(100) { walker.update(0.1, { _, _ -> 550.0 }, Look()) }
        way.spot(140.0).let { assertEquals(3.0, Math.hypot(walker.e - it.e, walker.n - it.n), 0.5) }
        click(R.id.walk_play)
        assertTrue("from here as in a game", !walker.live && walker.playing && Math.abs(walker.at - 140) < 6)
        click(R.id.walk_me)
        assertTrue(walker.live)
        action("Späť na túru")
        assertEquals(View.VISIBLE, find<View>(R.id.map_page).visibility)
        assertTrue(RecordService.guide != null)
        for (i in 10..21) walk(5.0 + i * 15)
        walk(325.0)
        idle()
        assertEquals("Teraz drž sa vľavo, po červenej. Potom o 70 metrov vľavo po červenej.", said())

        // Away from the route, without the voice
        action("Hlas")
        for (i in 1..5) walk(320.0, i * 25.0)
        idle()
        assertTrue(strip(), strip().startsWith("Mimo trasy, vráť sa "))
        assertEquals("Teraz drž sa vľavo, po červenej. Potom o 70 metrov vľavo po červenej.", said())
        assertTrue(seen().filterIsInstance<Button>().any { it.text == "Nová trasa odtiaľto" })
        mapPicture("map_astray")
        action("Hlas")
        for (i in 4 downTo 0) walk(320.0, i * 25.0)
        idle()
        assertEquals("Si späť na trase.", said())

        // Android ends the app, the service finds the route again
        service!!.destroy()
        assertEquals(null, RecordService.guide)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the route in the service") { RecordService.guide != null }
        walk(350.0)
        walk(360.0)
        idle()
        assertTrue(strip(), strip().startsWith("← O ") && strip().endsWith("vľavo po červenej"))

        // One button ends the navigation and the recording
        action("Ukončiť")
        dialog().findViewById<TextView>(android.R.id.message).text.let { assertTrue("$it", Regex("Máš za sebou .* Do cieľa ostáva 4,[45].*").matches(it)) }
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        service!!.destroy()
        service = null
        waitFor("the hike") { title.startsWith("Podlesok") }
        assertTrue(RecordService.guide == null && RecordService.recorder == null && map.route == null)
    }

    @Test
    fun storiesOfPlaces() {
        begin(Range.MALE_KARPATY)
        search("marianka")
        assertTrue(card(R.id.card_title).text.endsWith("Marianka"))
        mapPicture("map_story")
        click(R.id.card_story)
        val story = ShadowDialog.getLatestDialog()
        val text = story.window!!.decorView.let { root ->
            val all = ArrayList<View>().apply { root.findViewsWithText(this, "legendu o pustovníkovi", View.FIND_VIEWS_WITH_TEXT) }
            (all.single() as TextView).text.toString()
        }
        assertTrue(text, text.contains("CC BY-SA 4.0") && text.contains("článok „Marianka“"))
        picture("map_story_whole", story.window!!.decorView)
        // A place without a story has no empty line
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        val silent = Data.places.first { it.kind == Kind.PEAK && it.alone > 300 && !Data.maps.facts.has(it) && Data.land.mapped(it.e, it.n) }
        map.onPlace(silent)
        assertFalse(seen().any { it.id == R.id.card_story })
        map.onPlace(null)
        assertFalse(find<View>(R.id.map_card).isVisible)
    }

    @Test
    fun whereThePhoneIs() {
        val app = outside()
        shadowOf(app as android.app.Application).grantPermissions(Manifest.permission.CAMERA)
        begin()
        val message = find<TextView>(R.id.message)
        click(R.id.tab_camera)
        waitFor("the search") { message.text.startsWith("Hľadám polohu") }
        assertTrue(find<View>(R.id.tab_camera).isSelected)

        // On the shore of Štrbské pleso
        gps(49.1205, 20.0610)
        val sky = find<SkyView>(R.id.sky)
        waitFor("the panorama") { sky.panorama != null && !message.isVisible }
        idle(600)
        assertTrue(find<View>(R.id.camera_strip).isVisible)
        picture("app_live")
        // The card of a peak leads to the map and to a route
        sky.onPlace(sky.panorama!!.seen.first { it.place.kind == Kind.PEAK })
        idle()
        picture("app_live_card")
        activity.onBackPressedDispatcher.onBackPressed()
        assertTrue(find<View>(R.id.camera_strip).isVisible)

        // A few steps do not start the sums again, a walk does
        val first = sky.panorama
        gps(49.12055, 20.0611)
        idle(600)
        assertTrue(first === sky.panorama)
        gps(49.1230, 20.0620)
        waitFor("the next panorama") { sky.panorama !== first }

        // Marianka in the Little Carpathians
        val tatras = sky.panorama
        gps(48.2480, 17.0620)
        waitFor("the Little Carpathians") { sky.panorama !== tatras && sky.panorama != null }
        click(R.id.tab_map)
        waitFor("the place") { facts.contains("Chodník Jurka Szomolanyiho") }
        assertTrue(facts, facts.startsWith("2"))
        mapPicture("app_marianka")
        // From Marianka nobody walks to the Tatras: the route begins at the nearest trailhead
        search("teryho chata")
        action("Trasa sem")
        waitFor("the route") { find<View>(R.id.map_ends).isVisible && title.contains("km") }
        assertTrue(find<View>(R.id.route_from_note).isVisible)
        click(R.id.route_close)

        // Košice
        click(R.id.tab_camera)
        gps(48.7200, 21.2600)
        waitFor("the excuse") { message.isVisible && message.text.startsWith("Tu ešte nemáme mapu") }
        assertEquals(null, sky.panorama)
        picture("app_outside")
    }

    @Test
    fun walkInThreeDimensions() {
        begin()
        planned("hrebienok", "teryho chata")
        action("Prejsť v 3D")
        assertTrue(find<View>(R.id.walk_page).isVisible)
        assertFalse(find<View>(R.id.map_page).isVisible || find<View>(R.id.tabs).isVisible)
        assertEquals("Pripravujem krajinu…", text(R.id.walk_title))
        assertEquals("Zastaviť", text(R.id.walk_play))
        assertFalse("the position is not known", find<View>(R.id.walk_me).isVisible)
        assertTrue(find<View>(R.id.walk_behind).isSelected)
        picture("app_walk")
        action("Očami")
        assertEquals(0.0, page().walk.walker!!.wanted, 0.0)
        action("Dron")
        assertTrue(find<View>(R.id.walk_drone).isSelected && page().walk.walker!!.wanted > 40)
        click(R.id.walk_play)
        assertEquals("Kráčať", text(R.id.walk_play))
        click(R.id.walk_speed)
        assertEquals("Rýchlosť 30×", text(R.id.walk_speed))
        // The profile jumps
        val profile = find<ProfileView>(R.id.walk_profile)
        profile.onPoint(profile.line!!.spot(5000.0))
        idle()
        assertTrue(text(R.id.walk_facts), text(R.id.walk_facts).startsWith("5,0\u00A0km z "))
        // The stick leaves the route, the button returns to it
        val signs = find<SignsView>(R.id.walk_signs)
        signs.show(listOf(Signs.Mark(Data.maps.places.first { it.name == "Lomnický štít" }, 0.5f, 0.4f, 3100.0)))
        fun touch(action: Int, x: Float, y: Float) = MotionEvent.obtain(0, 0, action, x, y, 0).let { signs.dispatchTouchEvent(it) }
        val x = 72 * activity.resources.displayMetrics.density
        val y = signs.height - signs.bottomInset - x
        touch(MotionEvent.ACTION_DOWN, x, y)
        touch(MotionEvent.ACTION_MOVE, x, y - x)
        val walker = activity.let { find<View>(R.id.walk_page); page().walk.walker!! }
        assertEquals(1.0, walker.stickY, 0.01)
        walker.update(0.1, { _, _ -> 1500.0 }, Look())
        touch(MotionEvent.ACTION_UP, x, y - x)
        assertEquals(0.0, walker.stickY, 0.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertEquals("Na trasu", text(R.id.walk_play))
        picture("app_walk_free")
        assertEquals(listOf("Lomnický štít"), signs.names())
        // No name goes under the buttons
        signs.show(listOf(Signs.Mark(Data.maps.places.first { it.name == "Lomnický štít" }, 0.15f, 0.07f, 3100.0)))
        picture("app_walk_free")
        assertTrue(signs.names().isEmpty())
        click(R.id.walk_play)
        assertFalse(walker.free)
        // A finger elsewhere pulls the picture to the right
        click(R.id.walk_play)
        val view = walker.view
        touch(MotionEvent.ACTION_DOWN, 500f, 700f)
        touch(MotionEvent.ACTION_MOVE, 600f, 700f)
        touch(MotionEvent.ACTION_MOVE, 700f, 700f)
        touch(MotionEvent.ACTION_UP, 700f, 700f)
        repeat(60) { walker.update(0.05, { _, _ -> 1500.0 }, Look()) }
        assertEquals(-0.3, Heading.wrap(walker.view - view), 0.15)
        // Back goes to the map, the route stays
        activity.onBackPressedDispatcher.onBackPressed()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertFalse(find<View>(R.id.walk_page).isVisible)
        assertTrue(find<View>(R.id.map_page).isVisible)
        assertEquals("Hrebienok", text(R.id.route_from_name))
    }
}
