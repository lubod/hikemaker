package io.github.lubod.hikemaker

import android.Manifest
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
import org.robolectric.shadows.ShadowChoreographer
import org.robolectric.shadows.ShadowDialog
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

    private fun <T : View> find(id: Int): T = activity.findViewById(id)

    private fun waitFor(what: String, ready: () -> Boolean) {
        val end = System.currentTimeMillis() + 30_000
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
        picture("app_card")
        val old = sky.panorama
        find<Button>(R.id.card_look).performClick()
        waitFor("the next panorama") { sky.panorama != null && sky.panorama !== old }
        assertEquals(seen.place.e, sky.panorama!!.e, 1.0)

        find<Button>(R.id.from).performClick()
        assertTrue(find<View>(R.id.start).isVisible)
    }

    private fun gps(latitude: Double, longitude: Double) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(1200)) // more often Android does not tell the position
        val manager = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        shadowOf(manager).simulateLocation(Location(LocationManager.GPS_PROVIDER).apply {
            this.latitude = latitude
            this.longitude = longitude
            altitude = 1400.0
            accuracy = 6f
            time = System.currentTimeMillis()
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
}
