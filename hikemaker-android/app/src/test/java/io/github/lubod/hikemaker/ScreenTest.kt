package io.github.lubod.hikemaker

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Looper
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
import kotlin.math.atan2

/** Draws the view really and keeps the pictures in app/build/pictures. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = android.app.Application::class, qualifiers = "sk-w400dp-h880dp-xhdpi")
class ScreenTest {
    @org.junit.Before
    fun language() = Words.use(org.robolectric.RuntimeEnvironment.getApplication())

    private fun draw(name: String, from: String, azimuth: Double, pitch: Double, angle: Double, drawn: Boolean, wide: Boolean = false, roll: Double = 0.0): SkyView {
        val whole = Data.from(from)
        val view = SkyView(RuntimeEnvironment.getApplication())
        val w = if (wide) 1760 else 800
        val h = if (wide) 800 else 1760
        view.layout(0, 0, w, h)
        view.topInset = 48
        view.bottomInset = 160
        view.panorama = whole
        view.landscape = drawn // the land is worked out also when the camera starts later
        view.focal = { Lens.forAngle(angle, w, h) }
        view.look = { gaze ->
            gaze.set(Math.toRadians(azimuth), Math.toRadians(pitch))
            if (roll != 0.0) {
                val c = kotlin.math.cos(Math.toRadians(roll))
                val s = kotlin.math.sin(Math.toRadians(roll))
                for (i in 0..2) {
                    val r = gaze.right[i]
                    gaze.right[i] = r * c + gaze.up[i] * s
                    gaze.up[i] = gaze.up[i] * c - r * s
                }
            }
            true
        }
        val picture = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        canvas.drawColor(CAMERA)
        view.draw(canvas)
        val low = (0 until w step 10).map { picture.getPixel(it, h - 20) }
        assertEquals("the land covers the camera picture", !drawn, low.count { it == CAMERA } > low.size * 0.9)
        val file = File(System.getProperty("pictures")!!, "$name.png")
        file.parentFile!!.mkdirs()
        file.outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return view
    }

    @Test
    fun strbskePleso() {
        val names = draw("strbske", "Štrbské pleso", 14.0, 8.0, 65.0, true).names()
        assertTrue(names.toString(), names.containsAll(listOf("Patria", "Vysoká")))
    }

    @Test
    fun strbskePlesoOverCamera() {
        val names = draw("strbske_camera", "Štrbské pleso", 20.0, 6.0, 75.0, false, wide = true).names()
        assertTrue(names.toString(), names.containsAll(listOf("Patria", "Vysoká", "Končistá")))
    }

    @Test
    fun chopokToTheTatras() {
        val names = draw("chopok", "Chopok", 45.0, 0.0, 75.0, true, wide = true).names()
        assertTrue(names.toString(), names.size >= 6 && names.containsAll(listOf("Kriváň", "Gerlachovský štít", "Baranec")))
    }

    @Test
    fun rysyAround() {
        draw("rysy", "Rysy", 200.0, -3.0, 65.0, true)
        draw("rysy_slanted", "Rysy", 100.0, -12.0, 65.0, true, roll = 20.0)
        draw("rysy_far", "Rysy", 215.0, -1.0, 20.0, true, wide = true)
    }

    @Test
    fun littleCarpathians() {
        for (azimuth in listOf(45, 135, 225, 315)) draw("marianka_$azimuth", "Marianka", azimuth.toDouble(), 3.0, 75.0, false, wide = true)
        val names = draw("kobyla", "Devínska Kobyla", 205.0, 0.0, 75.0, true, wide = true).names()
        assertTrue(names.toString(), names.contains("Hundsheimer Berg"))
    }

    @Test
    fun raj() {
        draw("klastorisko", "Kláštorisko", 300.0, 0.0, 70.0, true, wide = true)
    }

    @Test
    fun namesDoNotJumpWhenThePhoneMoves() {
        val whole = Data.from("Chopok")
        val view = SkyView(RuntimeEnvironment.getApplication())
        view.layout(0, 0, 800, 1760)
        view.panorama = whole
        view.focal = { Lens.forAngle(65.0, 800, 1760) }
        var azimuth = 45.0
        view.look = { it.set(Math.toRadians(azimuth), 0.0); true }
        val canvas = Canvas(Bitmap.createBitmap(800, 1760, Bitmap.Config.ARGB_8888))
        view.draw(canvas)
        var changes = 0
        var before = view.names().toSet()
        repeat(60) {
            azimuth += if (it % 2 == 0) 0.3 else -0.3 // a trembling hand
            view.draw(canvas)
            val now = view.names().toSet()
            if (now != before) changes++
            before = now
        }
        assertTrue("$changes changes", changes <= 3)
    }

    @Test
    fun outlineFollowsTheFinger() {
        // The same sums as in MainActivity.drag: the land has to go with the finger
        val whole = Data.from("Chopok")
        val target = whole.seen.first()
        val gaze = Gaze()
        val f = 1500.0
        fun x(g: Gaze): Double {
            val v = doubleArrayOf(target.east, target.north, target.slope)
            fun dot(a: DoubleArray) = a[0] * v[0] + a[1] * v[1] + a[2] * v[2]
            return f * dot(g.right) / dot(g.ahead)
        }
        fun y(g: Gaze): Double {
            val v = doubleArrayOf(target.east, target.north, target.slope)
            fun dot(a: DoubleArray) = a[0] * v[0] + a[1] * v[1] + a[2] * v[2]
            return -f * dot(g.up) / dot(g.ahead)
        }
        val azimuth = atan2(target.east, target.north)
        gaze.set(azimuth, 0.0)
        val x0 = x(gaze)
        val y0 = y(gaze)
        gaze.turn(-30 / f)
        assertEquals(x0 + 30, x(gaze), 0.5)
        gaze.set(azimuth, 0.0)
        gaze.lift(30 / f)
        assertEquals(y0 + 30, y(gaze), 0.5)
    }

    @Test
    fun dragAfterARest() {
        val view = SkyView(RuntimeEnvironment.getApplication())
        view.layout(0, 0, 800, 1760)
        var x = 0f
        var y = 0f
        view.onDrag = { dx, dy -> x += dx; y += dy }
        fun touch(action: Int, at: Long, tx: Float, ty: Float) =
            MotionEvent.obtain(1000, 1000 + at, action, tx, ty, 0).let { view.dispatchTouchEvent(it); it.recycle() }
        touch(MotionEvent.ACTION_DOWN, 0, 300f, 600f)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
        for (i in 1..12) touch(MotionEvent.ACTION_MOVE, 2000L + i * 16, 300f + i * 10, 600f + i * 4)
        touch(MotionEvent.ACTION_UP, 2300, 420f, 648f)
        assertEquals(120f, x, 1f)
        assertEquals(48f, y, 1f)
    }

    @Test
    fun smallTremblingIsNotDrawn() {
        val a = Gaze().apply { set(1.0, 0.1) }
        assertTrue(!Gaze().apply { set(1.0001, 0.1) }.differs(a, 0.0002))
        assertTrue(Gaze().apply { set(1.001, 0.1) }.differs(a, 0.0002))
        assertTrue(Gaze().apply { set(1.0, 0.101) }.differs(a, 0.0002))
    }

    private companion object {
        val CAMERA = Color.rgb(150, 175, 200)
    }
}
