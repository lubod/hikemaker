package io.github.lubod.hikeahead

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.Duration

/** Draws the map really and keeps the pictures in app/build/pictures. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk-w400dp-h880dp-xhdpi")
class MapTest {
    @org.junit.Before
    fun language() = Words.use(org.robolectric.RuntimeEnvironment.getApplication())

    private fun save(bitmap: Bitmap, name: String) {
        val file = File(System.getProperty("pictures")!!, "$name.png")
        file.parentFile!!.mkdirs()
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun view(w: Int = 800, h: Int = 1760) = MapView(RuntimeEnvironment.getApplication()).apply {
        layout(0, 0, w, h)
        topInset = 48
        bottomInset = 500
        maps = Data.maps
    }

    /** Draws until all the squares are there. */
    private fun shot(view: MapView, name: String) {
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        val end = System.currentTimeMillis() + 30_000
        do {
            view.draw(Canvas(bitmap))
            assertTrue("the map is not ready", System.currentTimeMillis() < end)
            Thread.sleep(5)
        } while (!view.complete)
        save(bitmap, name)
    }

    @Test
    fun routeOnTheMap() {
        val view = view()
        val r = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Téryho chata"))!!
        view.route = r
        val at = r.spot(2500.0)
        view.me = MapView.Me(at.e, at.n, 12.0)
        view.azimuth = 0.3
        view.fit(r)
        shot(view, "view_route")
        assertTrue(view.names().toString(), view.names().containsAll(listOf("Téryho chata", "Bilíkova chata", "Zamkovského chata")))
        // The whole route lies between the insets
        for (i in 0 until r.size) {
            val y = (view.n - r.n[i]) / view.mpp + view.height / 2
            val x = (r.e[i] - view.e) / view.mpp + view.width / 2
            assertTrue("$x $y", x in 0.0..800.0 && y in 48.0..1260.0)
        }
        view.centre(at.e, at.n, 1.5)
        shot(view, "view_near")
        view.centre(at.e, at.n, 20.0)
        shot(view, "view_wide")
        view.centre(325000.0, 5380000.0, 330.0)
        shot(view, "view_all")
        view.close()
    }

    @Test
    fun turnedByTheWalk() {
        val view = view()
        val r = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Téryho chata"))!!
        val at = r.spot(2500.0)
        view.route = r
        view.turn = r.spot(2835.0)
        view.centre(at.e, at.n, 3.0)
        view.following = true
        view.ahead = true
        view.me = MapView.Me(at.e, at.n, 8.0)
        view.course = 2.0 // to the south-east
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        repeat(40) { view.draw(Canvas(bitmap)) }
        shot(view, "view_turned")
        // A finger that presses above the position points to the south-east
        var pressed: Utm.Point? = null
        view.onPoint = { e, n -> pressed = Utm.Point(e, n) }
        val start = SystemClock.uptimeMillis()
        for ((action, wait) in listOf(MotionEvent.ACTION_DOWN to 1200L, MotionEvent.ACTION_UP to 0L)) {
            MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, 400f, 696.4f, 0).let { view.dispatchTouchEvent(it); it.recycle() }
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(wait))
        }
        assertEquals(at.e + 600 * Math.sin(2.0), pressed!!.e, 2.0)
        assertEquals(at.n + 600 * Math.cos(2.0), pressed.n, 2.0)
        // The position stays over the panel
        view.bottomInset = 880
        repeat(2) { view.draw(Canvas(bitmap)) }
        val later = SystemClock.uptimeMillis()
        for ((action, wait) in listOf(MotionEvent.ACTION_DOWN to 1200L, MotionEvent.ACTION_UP to 0L)) {
            MotionEvent.obtain(later, SystemClock.uptimeMillis(), action, 400f, 630.4f, 0).let { view.dispatchTouchEvent(it); it.recycle() }
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(wait))
        }
        assertEquals(at.e, pressed.e, 2.0)
        assertEquals(at.n, pressed.n, 2.0)
        // From the side, with the line to the route
        view.ahead = false
        view.me = MapView.Me(at.e + 300, at.n + 200, 8.0)
        view.lead = at
        repeat(40) { view.draw(Canvas(bitmap)) }
        shot(view, "view_lead")
        view.close()
    }

    @Test
    fun marianka() {
        val view = view()
        val p = RouteTest.place("Marianka")
        view.centre(p.e, p.n, 6.0)
        shot(view, "view_marianka")
        assertTrue(view.names().toString(), view.names().contains("Marianka"))
        view.close()
    }

    @Test
    fun fingersMoveTheMap() {
        val view = view()
        val p = RouteTest.peak("Chopok")
        view.centre(p.e, p.n, 4.0)
        shot(view, "view_chopok")
        var tapped: Place? = null
        var pressed: Utm.Point? = null
        view.onPlace = { tapped = it }
        view.onPoint = { e, n -> pressed = Utm.Point(e, n) }
        val looper = shadowOf(Looper.getMainLooper())
        var start = 0L
        fun touch(action: Int, x: Float, y: Float) {
            if (action == MotionEvent.ACTION_DOWN) start = SystemClock.uptimeMillis()
            MotionEvent.obtain(start, SystemClock.uptimeMillis(), action, x, y, 0).let { view.dispatchTouchEvent(it); it.recycle() }
        }
        // A tap on the summit in the middle
        touch(MotionEvent.ACTION_DOWN, 402f, 883f)
        touch(MotionEvent.ACTION_UP, 402f, 883f)
        looper.idleFor(Duration.ofMillis(500))
        assertEquals("Chopok", tapped?.name)
        assertEquals(null, pressed)
        // A long press gives the point under the finger
        touch(MotionEvent.ACTION_DOWN, 500f, 680f)
        looper.idleFor(Duration.ofMillis(1200))
        touch(MotionEvent.ACTION_UP, 500f, 680f)
        assertEquals(p.e + 400, pressed!!.e, 1.0)
        assertEquals(p.n + 800, pressed.n, 1.0)
        // The land goes with the finger and following ends
        view.following = true
        looper.idleFor(Duration.ofMillis(500))
        touch(MotionEvent.ACTION_DOWN, 300f, 600f)
        for (i in 1..10) {
            looper.idleFor(Duration.ofMillis(40))
            touch(MotionEvent.ACTION_MOVE, 300f + i * 10, 600f + i * 5)
        }
        looper.idleFor(Duration.ofMillis(300))
        touch(MotionEvent.ACTION_UP, 400f, 650f)
        assertEquals(p.e - 400, view.e, 60.0)
        assertEquals(p.n + 200, view.n, 60.0)
        assertTrue(!view.following)
        view.close()
    }

    @Test
    fun profiles() {
        val view = ProfileView(RuntimeEnvironment.getApplication())
        view.layout(0, 0, 760, 216)
        fun draw(name: String) {
            val bitmap = Bitmap.createBitmap(760, 216, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap).apply { drawColor(0xFF101C20.toInt()) })
            save(bitmap, name)
        }
        view.line = RouteTest.route(RouteTest.place("Chata pri Popradskom plese"), RouteTest.peak("Rysy"))
        view.done = 2000.0
        draw("profile_rysy")
        view.done = null
        view.line = RouteTest.route(RouteTest.place("Podlesok"), RouteTest.place("Suchá Belá, horný koniec"))
        draw("profile_bela")
        // On the flat small differences do not look like mountains
        view.line = Line(DoubleArray(50) { it * 10.0 }, DoubleArray(50) { 0.0 }, FloatArray(50) { 150f + it % 2 })
        draw("profile_flat")
    }

    @Test
    fun squares() {
        val painter = MapPainter(Data.maps, 2f)
        for ((name, lat, lon) in listOf(Triple("marianka", 48.248, 17.062), Triple("pleso", 49.153, 20.083), Triple("raj", 48.965, 20.38))) {
            val p = Utm.fromDegrees(lat, lon)
            for (k in 0 until MapPainter.LEVELS) {
                val size = MapPainter.SIZE * (1 shl k).toDouble()
                val x = Math.floor((p.e - Network.EAST) / size).toInt()
                val y = Math.floor((Network.NORTH - p.n) / size).toInt()
                val t = System.nanoTime()
                val b = painter.paint(k, x, y)
                val t2 = System.nanoTime()
                painter.paint(k, x, y)
                println("$name level $k: ${(t2 - t) / 1000000} ms, again ${(System.nanoTime() - t2) / 1000000} ms")
                save(b, "map_${name}_$k")
            }
        }
    }
}
