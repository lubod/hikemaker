package io.github.lubod.hikemaker

import android.Manifest
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import android.os.SystemClock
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
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowDialog
import org.robolectric.shadows.ShadowTextToSpeech
import java.io.File
import java.time.Duration

/** Goes through the app without a camera and without sensors. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w400dp-h880dp-xhdpi")
class AppTest {
    private val activity by lazy { Robolectric.buildActivity(MainActivity::class.java).setup().get() }

    @Before
    fun clock() {
        // Frames come by the clock; otherwise a view that waits for the next one would move the time for ever
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    private var service: org.robolectric.android.controller.ServiceController<RecordService>? = null

    /** What is being recorded is known to the whole app, so it must not stay for the next test. */
    @After
    fun noRecording() {
        service?.destroy()
    }

    private fun <T : View> find(id: Int): T = activity.findViewById(id)

    private fun waitFor(what: String, ready: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!ready()) {
            assertTrue("waited too long for $what", System.currentTimeMillis() < end)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            Thread.sleep(20)
        }
    }

    private fun picture(name: String, root: View = activity.window.decorView) {
        if (root.width == 0) {
            root.measure(View.MeasureSpec.makeMeasureSpec(740, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(1500, View.MeasureSpec.AT_MOST))
            root.layout(0, 0, root.measuredWidth, root.measuredHeight)
        }
        val bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
        root.draw(Canvas(bitmap))
        val file = File(System.getProperty("pictures")!!, "$name.png")
        file.parentFile!!.mkdirs()
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test
    fun lookFromAChosenPlace() {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        picture("app_start")
        find<Button>(R.id.start_place).performClick()
        val dialog = ShadowDialog.getLatestDialog()
        val list = dialog.findViewById<ListView>(R.id.list)
        assertTrue(list.adapter.count > 100)
        dialog.findViewById<EditText>(R.id.search).setText("krivan")
        assertTrue(list.adapter.getItem(0).toString().contains("Kriváň, 2"))
        picture("app_places", dialog.window!!.decorView)
        shadowOf(list).performItemClick(0)

        val sky = find<SkyView>(R.id.sky)
        waitFor("the panorama") { sky.panorama != null }
        waitFor("the texts") { find<TextView>(R.id.where).text.contains("Kriváň") && !find<View>(R.id.message).isVisible }
        picture("app_place")
        assertTrue(sky.names().toString(), sky.names().size > 3)

        // The finger turns the land
        val before = sky.names()
        sky.onDrag(-700f, 0f)
        picture("app_turned")
        assertFalse(before == sky.names())

        // A tap on a name opens its card and the card leads to the next place
        val seen = sky.panorama!!.seen.first()
        sky.onPlace(seen)
        find<View>(R.id.info).performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertTrue(find<TextView>(R.id.card_title).text.endsWith(seen.place.name))
        assertEquals(Data.maps.facts.has(seen.place), find<View>(R.id.card_story).isVisible)
        picture("app_card")
        val old = sky.panorama
        find<Button>(R.id.card_look).performClick()
        waitFor("the next panorama") { sky.panorama != null && sky.panorama !== old }
        assertEquals(seen.place.e, sky.panorama!!.e, 1.0)

        find<Button>(R.id.from).performClick()
        assertTrue(find<View>(R.id.start).isVisible)
    }

    private fun click(id: Int) {
        find<View>(id).performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
    }

    private fun press(which: Int) {
        (ShadowDialog.getLatestDialog() as android.app.AlertDialog).getButton(which).performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    private fun search(name: String) {
        click(R.id.map_search)
        val dialog = ShadowDialog.getLatestDialog()
        dialog.findViewById<EditText>(R.id.search).setText(name)
        shadowOf(dialog.findViewById<ListView>(R.id.list)).performItemClick(0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    /** One of the buttons that change with the page. */
    private fun action(name: String) {
        listOf(R.id.map_first, R.id.map_second, R.id.map_third, R.id.map_fourth).map { find<Button>(it) }.first { it.isVisible && it.text == name }.performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    private val title get() = find<TextView>(R.id.map_title).text.toString()
    private val facts get() = find<TextView>(R.id.map_facts).text.toString()
    private val map get() = find<MapView>(R.id.map)

    /** The picture after all the squares of the map have been drawn. */
    private fun mapPicture(name: String) {
        val bitmap = Bitmap.createBitmap(activity.window.decorView.width, activity.window.decorView.height, Bitmap.Config.ARGB_8888)
        waitFor("the squares") {
            activity.window.decorView.draw(Canvas(bitmap))
            map.complete
        }
        picture(name)
    }

    @Test
    fun routeWithoutPosition() {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        assertTrue(find<View>(R.id.map_page).isVisible && !find<View>(R.id.start).isVisible)
        mapPicture("map_empty")
        search("teryho chata")
        assertEquals("⌂ Téryho chata", title)
        assertTrue(find<View>(R.id.map_story).isVisible && find<TextView>(R.id.map_story_text).text.startsWith("Téryho chata (hovorovo"))
        mapPicture("map_place")
        // The app does not know where the phone is
        action("Trasa sem")
        assertTrue(facts, facts.startsWith("Ešte neviem, kde si"))
        search("hrebienok")
        action("Začať tu")
        assertEquals("Začiatok: Hrebienok. Teraz vyber cieľ.", title)
        search("teryho chata")
        action("Trasa sem")
        waitFor("the route") { title == "Hrebienok – Téryho chata" }
        assertTrue(facts, facts.startsWith("6,3\u00A0km · 2\u00A0h 35\u00A0min · ↑\u00A0750\u00A0m"))
        assertTrue(find<View>(R.id.profile).isVisible)
        mapPicture("map_route")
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
        action("Rozpis")
        val rows = (ShadowDialog.getLatestDialog() as android.app.AlertDialog).listView.adapter
        val names = (0 until rows.count).map { rows.getItem(it).toString() }
        assertTrue(names.toString(), names.first().startsWith("0:00   Hrebienok") && names.any { "Zamkovského chata" in it && it.endsWith("ďalej zelená značka") } && names.last().startsWith("2:34   Téryho chata"))
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
        // Further to the next hut and then the other way round
        search("zbojnicka chata")
        action("Ďalej sem")
        waitFor("the longer route") { title == "Hrebienok – Zbojnícka chata" }
        mapPicture("map_further")
        action("Naopak")
        waitFor("the way back") { title == "Zbojnícka chata – Hrebienok" }

        // The next start of the app still knows the route
        activity.onBackPressedDispatcher.onBackPressed()
        assertTrue(find<View>(R.id.start).isVisible)
        val next = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        waitFor("the maps again") { next.findViewById<View>(R.id.start).isVisible }
        next.findViewById<View>(R.id.start_map).performClick()
        waitFor("the route again") { next.findViewById<TextView>(R.id.map_title).text.toString() == "Zbojnícka chata – Hrebienok" }
        next.finish()
    }

    @Test
    @Config(sdk = [35], qualifiers = "w880dp-h400dp-land-xhdpi")
    fun mapInALowWindow() {
        RuntimeEnvironment.getApplication().getSharedPreferences("hikemaker", Context.MODE_PRIVATE).edit()
            .putString("route", "start\tPodlesok\t${RouteTest.place("Podlesok").e}\t${RouteTest.place("Podlesok").n}\t540\t\nsight\tKláštorisko\t${RouteTest.place("Kláštorisko").e}\t${RouteTest.place("Kláštorisko").n}\t760\t").commit()
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        waitFor("the route") { title == "Podlesok – Kláštorisko" }
        mapPicture("map_low")
        click(R.id.map_walk)
        picture("app_walk_low")
        assertTrue(find<View>(R.id.walk_panel).let { it.width < map.width * 0.6 && it.height < map.height * 0.75 })
        click(R.id.walk_close)
        val panel = find<View>(R.id.map_panel)
        assertTrue("${panel.width} ${panel.height}", panel.width < map.width * 0.6 && panel.height <= map.height)
        // The place chosen in the picture of the mountains is found on the map
        activity.onBackPressedDispatcher.onBackPressed()
        assertTrue(find<View>(R.id.start).isVisible)
    }

    @Test
    fun hikeIsRecorded() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        val way = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Zamkovského chata"))!!
        fun walk(metres: Double, side: Double = 0.0) = way.spot(metres).let { Utm.toDegrees(it.e + side, it.n) }.let { (lat, lon) -> gps(lat, lon) }

        click(R.id.start_map)
        walk(0.0)
        waitFor("the position") { map.me != null }
        assertTrue(facts, facts.contains("Hrebienok"))
        search("zamkovskeho chata")
        action("Trasa sem")
        waitFor("the route") { title == "Moja poloha – Zamkovského chata" }
        click(R.id.map_record)
        press(android.app.AlertDialog.BUTTON_NEGATIVE) // the advice about the battery
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null }
        for (i in 0..20) walk(i * 30.0)
        waitFor("the points") { (RecordService.recorder?.sums()?.points ?: 0) >= 20 }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        val sums = find<TextView>(R.id.map_recording).text
        assertTrue(sums.toString(), Regex("● Nahrávam · (5[6-9]0|600)\u00A0m · 10\u00A0min.*").matches(sums))
        assertTrue(facts, facts.startsWith("Ostáva 2,") && facts.contains("v cieli o") && facts.contains("Ďalej Rázcestie nad Rainerovou chatou: ") && facts.endsWith("červená značka"))
        mapPicture("map_recording")
        walk(600.0, 400.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertTrue(facts, facts.startsWith("Si") && facts.contains("mimo trasy"))

        // Android ends the app, the service starts again and goes on with the same hike
        waitFor("the last point") { RecordService.recorder!!.sums().points >= 21 }
        val before = RecordService.recorder!!.sums()
        service!!.destroy()
        assertEquals(null, RecordService.recorder)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the old points") { (RecordService.recorder?.sums()?.points ?: 0) >= before.points }
        assertEquals(before.metres, RecordService.recorder!!.sums().metres, 1.0)
        for (i in 21..30) walk(i * 30.0)
        waitFor("more points") { RecordService.recorder!!.sums().points >= before.points + 9 }

        // The end saves it and shows it
        click(R.id.map_record)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        service!!.destroy()
        service = null
        waitFor("the hike") { title.startsWith("Hrebienok") }
        assertTrue(facts, facts.contains("v pohybe"))
        mapPicture("map_hike")
        val hikes = RecordService.hikes(app)
        val saved = hikes.all().single()
        assertFalse(hikes.current.exists())
        val gpx = Hikes.gpx(saved.name, hikes.steps(saved.file))
        assertTrue(gpx, gpx.contains("<trkpt lat=\"49.15") && gpx.contains("<ele>12") && Regex("<trkpt").findAll(gpx).count() >= 30)
        javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(gpx.byteInputStream())
        action("Zmazať")
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        assertTrue(hikes.all().isEmpty())
    }

    @Test
    fun leadsAlongTheRoute() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("sk-online", java.util.Locale.forLanguageTag("sk-SK"), 500, 100, true, emptySet()))
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("sk-here", java.util.Locale.forLanguageTag("sk-SK"), 300, 100, false, emptySet()))
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        val way = RouteTest.route(RouteTest.place("Podlesok"), RouteTest.place("Kláštorisko"))!!
        // To the right of the way
        fun walk(metres: Double, side: Double = 0.0) = way.spot(metres).let { p ->
            val q = way.spot(metres + 10)
            val far = Math.hypot(q.e - p.e, q.n - p.n)
            Utm.toDegrees(p.e + (q.n - p.n) / far * side, p.n - (q.e - p.e) / far * side)
        }.let { (lat, lon) -> gps(lat, lon, 15_000) }
        fun said() = ShadowTextToSpeech.getLastTextToSpeechInstance()?.let { shadowOf(it).lastSpokenText }
        fun notice() = shadowOf(app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).getNotification(1)?.extras

        click(R.id.start_map)
        walk(0.0)
        waitFor("the position") { map.me != null }
        search("klastorisko")
        action("Trasa sem")
        waitFor("the route") { title == "Moja poloha – Kláštorisko" }
        mapPicture("map_before")
        action("Navigovať")
        press(android.app.AlertDialog.BUTTON_NEGATIVE) // the advice about the battery
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null && RecordService.guide != null }
        walk(5.0)
        waitFor("the voice") { ShadowTextToSpeech.getLastTextToSpeechInstance() != null }
        shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).onInitListener?.onInit(android.speech.tts.TextToSpeech.SUCCESS)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertEquals(false, Voice.missing)
        assertEquals("sk-here", ShadowTextToSpeech.getLastTextToSpeechInstance().voice.name)
        assertTrue("${said()}", said()!!.startsWith("Do cieľa je to 4,8 kilometra, asi 1 hodinu a "))
        for (i in 1..9) walk(5.0 + i * 15)
        assertTrue(title, Regex("↖ O (1[789]0|2[012]0)\u00A0m drž sa vľavo, po červenej").matches(title))
        assertTrue(facts, facts.startsWith("Ostáva 4,7"))
        assertEquals(title, notice()!!.getCharSequence(android.app.Notification.EXTRA_TITLE).toString())
        assertTrue(notice()!!.getCharSequence(android.app.Notification.EXTRA_TEXT).toString().startsWith("Do cieľa 4,7"))
        map.azimuth = -2.2
        map.course = -2.2
        repeat(40) { activity.window.decorView.draw(Canvas(Bitmap.createBitmap(800, 1760, Bitmap.Config.ARGB_8888))) }
        mapPicture("map_leading")

        // The same in the 3D walk: the person is where the phone is
        click(R.id.map_walk)
        val walker = page().walk.walker!!
        assertTrue(walker.live)
        assertEquals(140.0, walker.at, 6.0)
        assertTrue(find<View>(R.id.walk_me).isSelected && find<View>(R.id.walk_look).isVisible)
        assertFalse(find<View>(R.id.walk_speed).isVisible)
        walk(140.0, 3.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        repeat(100) { walker.update(0.1, { _, _ -> 550.0 }, Look()) }
        way.spot(140.0).let { assertEquals(3.0, Math.hypot(walker.e - it.e, walker.n - it.n), 0.5) }
        click(R.id.walk_play)
        assertTrue("from here as in a game", !walker.live && walker.playing && Math.abs(walker.at - 140) < 6)
        click(R.id.walk_me)
        assertTrue(walker.live)
        click(R.id.walk_close)
        assertEquals(View.VISIBLE, find<View>(R.id.map_page).visibility)
        assertTrue(RecordService.guide != null)
        for (i in 10..21) walk(5.0 + i * 15)
        walk(325.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertEquals("Teraz drž sa vľavo, po červenej. Potom o 70 metrov vľavo po červenej.", said())

        // Away from the route, without the voice
        action("Hlas vypnúť")
        for (i in 1..5) walk(320.0, i * 25.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertTrue(title, title.startsWith("Mimo trasy, vráť sa "))
        assertEquals("Teraz drž sa vľavo, po červenej. Potom o 70 metrov vľavo po červenej.", said())
        mapPicture("map_astray")
        action("Hlas zapnúť")
        for (i in 4 downTo 0) walk(320.0, i * 25.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertEquals("Si späť na trase.", said())

        // Android ends the app, the service finds the route again
        service!!.destroy()
        assertEquals(null, RecordService.guide)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the route in the service") { RecordService.guide != null }
        walk(350.0)
        walk(360.0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertTrue(title, title.startsWith("← O ") && title.endsWith("vľavo po červenej"))

        // The navigation ends, the recording goes on
        action("Stop")
        assertEquals(null, RecordService.guide)
        assertTrue(RecordService.recorder != null)
        assertEquals("Moja poloha – Kláštorisko", title)
        action("Zrušiť")
        assertEquals("", title)
    }

    @Test
    fun storiesOfPlaces() {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        map.centre(RouteTest.place("Marianka").e, RouteTest.place("Marianka").n, 6.0)
        action("Zaujímavosti v okolí")
        val near = (ShadowDialog.getLatestDialog() as android.app.AlertDialog).listView
        val rows = (0 until near.adapter.count).map { near.adapter.getItem(it).toString() }
        assertTrue(rows.toString(), rows.size > 10 && rows[0] == "★  Marianka" && rows.any { "Pajštún" in it })
        picture("map_around", ShadowDialog.getLatestDialog().window!!.decorView)
        shadowOf(near).performItemClick(0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertEquals("Marianka", title)
        mapPicture("map_story")
        click(R.id.map_story)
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
        assertFalse(find<View>(R.id.map_story).isVisible)
    }

    private var clock = System.currentTimeMillis()

    private fun gps(latitude: Double, longitude: Double, pause: Long = 30_000) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(2100)) // more often Android does not tell the position
        val manager = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        shadowOf(manager).simulateLocation(Location(LocationManager.GPS_PROVIDER).apply {
            this.latitude = latitude
            this.longitude = longitude
            altitude = 1400.0
            accuracy = 6f
            clock += pause // a walk of some 30 m
            time = clock
            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
        })
    }

    @Test
    fun whereThePhoneIs() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        app.getSharedPreferences("hikemaker", Context.MODE_PRIVATE).edit().putBoolean("live", true).commit()
        val message = find<TextView>(R.id.message)
        val where = find<TextView>(R.id.where)
        waitFor("the search") { message.text.startsWith("Hľadám polohu") }
        assertFalse(find<View>(R.id.start).isVisible)

        // On the shore of Štrbské pleso
        gps(49.1205, 20.0610)
        val sky = find<SkyView>(R.id.sky)
        waitFor("the panorama") { sky.panorama != null && !message.isVisible }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertTrue(where.text.toString(), where.text.startsWith("1\u00A03") && where.text.contains("±6") && where.text.contains("Štrbské Pleso") && where.text.contains("červená: Tatranská magistrála"))
        picture("app_live")

        // A few steps do not start the sums again, a walk does
        val first = sky.panorama
        gps(49.12055, 20.0611)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertTrue(first === sky.panorama)
        gps(49.1230, 20.0620)
        waitFor("the next panorama") { sky.panorama !== first }

        // Marianka in the Little Carpathians
        val tatras = sky.panorama
        gps(48.2480, 17.0620)
        waitFor("the Little Carpathians") { sky.panorama !== tatras && sky.panorama != null }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
        assertTrue(where.text.toString(), where.text.startsWith("2") && where.text.contains("Chodník Jurka Szomolanyiho"))
        picture("app_marianka")

        // Košice
        gps(48.7200, 21.2600)
        waitFor("the excuse") { message.isVisible && message.text.startsWith("Tu ešte nemáme mapu") }
        assertEquals(null, sky.panorama)
        picture("app_outside")
    }

    @Test
    fun walkInThreeDimensions() {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        search("hrebienok")
        press(R.id.map_second, "Začať tu")
        search("teryho chata")
        press(R.id.map_first, "Trasa sem")
        waitFor("the route") { find<ProfileView>(R.id.profile).line != null }
        click(R.id.map_walk)
        assertTrue(find<View>(R.id.walk_page).isVisible)
        assertFalse(find<View>(R.id.map_page).isVisible)
        assertEquals("Pripravujem krajinu…", find<TextView>(R.id.walk_title).text.toString())
        assertEquals("❚❚ Pauza", find<TextView>(R.id.walk_play).text.toString())
        assertFalse("the position is not known", find<View>(R.id.walk_me).isVisible)
        picture("app_walk")
        click(R.id.walk_play)
        assertEquals("▶ Kráčať", find<TextView>(R.id.walk_play).text.toString())
        click(R.id.walk_speed)
        assertEquals("30×", find<TextView>(R.id.walk_speed).text.toString())
        // The profile jumps
        val profile = find<ProfileView>(R.id.walk_profile)
        profile.onPoint(profile.line!!.spot(5000.0))
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        assertTrue(find<TextView>(R.id.walk_facts).text.toString(), find<TextView>(R.id.walk_facts).text.startsWith("5,0\u00A0km z "))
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
        assertEquals("▶ Na trasu", find<TextView>(R.id.walk_play).text.toString())
        picture("app_walk_free")
        assertEquals(listOf("Lomnický štít"), signs.names())
        // No name goes under the buttons
        signs.show(listOf(Signs.Mark(Data.maps.places.first { it.name == "Lomnický štít" }, 0.85f, 0.11f, 3100.0)))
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
        assertEquals("Hrebienok – Téryho chata", find<TextView>(R.id.map_title).text.toString())
    }

    private fun page(): MapPage = MainActivity::class.java.getDeclaredField("page").apply { isAccessible = true }.get(activity) as MapPage

    /** Presses a button when it says what is expected. */
    private fun press(id: Int, words: String) {
        assertEquals(words, find<TextView>(id).text.toString())
        click(id)
    }
}
