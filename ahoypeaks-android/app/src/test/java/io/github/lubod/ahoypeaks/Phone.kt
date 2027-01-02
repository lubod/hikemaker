package io.github.lubod.ahoypeaks

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowDialog
import java.io.File
import java.time.Duration

/** The app in a phone without a camera and without sensors, for the tests that go through it. */
abstract class Phone {
    /** What opens the app, when it is another app. */
    protected var sent: android.content.Intent? = null
    protected val activity by lazy { Robolectric.buildActivity(MainActivity::class.java, sent).setup().get() }

    @Before
    fun clock() {
        // Frames come by the clock; otherwise a view that waits for the next one would move the time for ever
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    /** Nothing in the tests goes to the internet. */
    @Before
    fun server() {
        Packs.shared = Data.packs
        Weather.shared = Weather(File(org.robolectric.RuntimeEnvironment.getApplication().cacheDir, "weather"), Spot.read(File("src/main/assets/weather.tsv").readText()), "http://localhost:1")
    }

    protected var service: org.robolectric.android.controller.ServiceController<RecordService>? = null

    /** What is being recorded is known to the whole app, so it must not stay for the next test. */
    @After
    fun noRecording() {
        service?.destroy()
    }

    protected fun <T : View> find(id: Int): T = activity.findViewById(id)

    protected fun waitFor(what: String, ready: () -> Boolean) {
        val end = System.currentTimeMillis() + 15_000
        while (!ready()) {
            assertTrue("waited too long for $what", System.currentTimeMillis() < end)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            Thread.sleep(20)
        }
    }

    protected fun picture(name: String, root: View = activity.window.decorView) {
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

    protected fun click(id: Int) {
        (seen().firstOrNull { it.id == id } ?: find(id)).performClick() // the card of a place is there twice
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(600))
    }

    protected fun press(which: Int) {
        (ShadowDialog.getLatestDialog() as android.app.AlertDialog).getButton(which).performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    /** Opens the app; without a range it asks for one as on the first start. */
    protected fun begin(range: Range? = Range.TATRY) {
        if (range != null) org.robolectric.RuntimeEnvironment.getApplication().getSharedPreferences("ahoypeaks", android.content.Context.MODE_PRIVATE).edit().putString(MapPage.RANGE, range.name).commit()
        waitFor("the maps") { find<View>(R.id.map_page).isVisible }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300)) // the page gets its size
    }

    /** Writes into the search that is already open and takes the first place. */
    protected fun type(name: String) {
        assertTrue("the search is open", find<View>(R.id.search_page).isVisible)
        find<EditText>(R.id.search).setText(name)
        shadowOf(find<ListView>(R.id.search_list)).performItemClick(0)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    protected fun search(name: String) {
        click(R.id.map_search)
        type(name)
    }

    /** All the parts of the screen that are seen now. */
    protected fun seen(root: View = activity.window.decorView): List<View> =
        if (!root.isVisible) emptyList() else listOf(root) + if (root is android.view.ViewGroup) (0 until root.childCount).flatMap { seen(root.getChildAt(it)) } else emptyList()

    /** A button by its words. */
    protected fun action(name: String) {
        val button = seen().filterIsInstance<Button>().filter { it.text.toString() == name }
        assertTrue("the button $name among ${seen().filterIsInstance<Button>().map { it.text }}", button.size == 1)
        button[0].performClick()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
    }

    /** A route between two places as somebody at home plans it. */
    protected fun planned(from: String, to: String) {
        search(to)
        action(activity.getString(R.string.route_here))
        waitFor("the route") { find<ProfileView>(R.id.profile).line != null }
        val first = find<ProfileView>(R.id.profile).line
        click(R.id.route_from)
        type(from)
        waitFor("the other start") { find<ProfileView>(R.id.profile).line !== first && !find<View>(R.id.map_facts).isVisible }
    }

    protected fun text(id: Int): String = find<TextView>(id).text.toString()

    /** The card of a place, in the camera or on the map. */
    protected fun card(id: Int): TextView = seen().first { it.id == id } as TextView

    protected val title get() = find<TextView>(R.id.map_title).text.toString()
    protected val facts get() = find<TextView>(R.id.map_facts).text.toString()
    protected val map get() = find<MapView>(R.id.map)

    /** The picture after all the squares of the map have been drawn. */
    protected fun mapPicture(name: String) {
        activity.window.decorView.viewTreeObserver.dispatchOnPreDraw() // the map waits with its movement for it
        val bitmap = Bitmap.createBitmap(activity.window.decorView.width, activity.window.decorView.height, Bitmap.Config.ARGB_8888)
        waitFor("the squares") {
            activity.window.decorView.draw(Canvas(bitmap))
            map.complete
        }
        picture(name)
    }

    private var clock = System.currentTimeMillis()

    protected fun gps(latitude: Double, longitude: Double, pause: Long = 30_000) {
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

    protected fun page(): MapPage = MainActivity::class.java.getDeclaredField("page").apply { isAccessible = true }.get(activity) as MapPage

}
