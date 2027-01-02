package io.github.lubod.hikeahead

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.hypot

/** The person of the 3D walk and the camera behind them, without drawing. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class)
class WalkerTest {
    private val route = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Téryho chata"))!!
    private val look = Look()
    private val land = { e: Double, n: Double -> Data.maps.relief.height(e, n) }

    private fun Walker.run(seconds: Double, ground: (Double, Double) -> Double = land, each: (Look) -> Unit = {}) {
        repeat((seconds * 30).toInt()) {
            update(1 / 30.0, ground, look)
            each(look)
        }
    }

    @Test
    fun walksTheWholeRoute() {
        val w = Walker(route, 0.0, 0.0)
        assertEquals(0.0, w.at, 0.0)
        w.run(2.0)
        assertEquals("stands until told", 0.0, w.at, 0.0)
        w.times = 80
        w.play(true)
        var last = w.view
        var turned = 0.0
        w.run(route.length / (80 * Walker.PACE) + 1) {
            val s = route.spot(w.at)
            assertEquals(0.0, hypot(it.personE - s.e, it.personN - s.n), 0.01)
            assertEquals(land(it.personE, it.personN), it.personH, 0.01)
            assertTrue("the camera is under the land at ${w.at}", it.h > land(it.e, it.n) + 0.9)
            turned = maxOf(turned, abs(Heading.wrap(it.azimuth - last)))
            last = it.azimuth
        }
        assertTrue(w.finished)
        assertFalse(w.playing)
        assertTrue("the view jumped by $turned", turned < 0.3)
        // From the end it begins again
        w.play(true)
        assertTrue(w.playing && w.at < 1)
    }

    @Test
    fun speedOfAHiker() {
        val w = Walker(route, 0.0, 0.0)
        w.times = 1
        w.play(true)
        w.run(60.0)
        assertEquals(60 * Walker.PACE, w.at, 1.0)
        w.times = 10
        w.run(60.0)
        assertEquals(660 * Walker.PACE, w.at, 3.0)
    }

    @Test
    fun cameraFromTheEyesToTheDrone() {
        val w = Walker(route, 0.0, 0.0)
        w.jump(2000.0)
        w.run(3.0)
        assertTrue(look.person)
        assertEquals(Walker.CHASE, hypot(hypot(look.e - look.personE, look.n - look.personN), look.h - look.personH - 1.7), 2.5)
        w.camera(0.0)
        w.run(3.0)
        assertFalse(look.person)
        assertEquals(1.68, look.h - look.personH, 0.15)
        w.camera(Walker.DRONE)
        w.run(4.0)
        assertTrue(look.h - look.personH > 60)
        assertTrue("looks down", look.pitch in -0.6..-0.1)
        // The person stays in the picture, somewhere in its middle
        look.aim(800, 1500)
        val at = DoubleArray(3)
        look.project(look.personE - look.e, look.personH - look.h, look.n - look.personN, at)
        assertTrue("${at.toList()}", abs(at[0]) < 0.1 && at[1] in -0.5..0.1 && at[2] > 100)
        // Two fingers
        w.pinch(0.01)
        w.run(3.0)
        assertFalse(look.person)
        w.pinch(1.5)
        w.run(3.0)
        assertTrue(look.person)
    }

    @Test
    fun freelyAndBack() {
        val w = Walker(route, 0.0, 0.0)
        w.jump(1000.0)
        w.run(1.0)
        w.play(true)
        w.stickX = 1.0
        w.stickY = 1.0
        w.run(4.0)
        assertTrue(w.free)
        assertFalse(w.playing)
        w.stickX = 0.0
        val e = w.e
        val n = w.n
        w.run(5.0)
        assertEquals("a run", 30.0, hypot(w.e - e, w.n - n), 0.5)
        assertEquals(0.0, abs(Heading.wrap(kotlin.math.atan2(w.e - e, w.n - n) - w.view)), 0.05)
        w.stickY = 0.0
        w.run(1.0)
        assertTrue(w.free)
        // Back to the nearest point of the route
        val near = route.nearest(w.e, w.n, 1000.0).first
        w.play(true)
        assertFalse(w.free)
        assertEquals(near, w.at, 0.1)
    }

    @Test
    fun staysOnTheMaps() {
        val w = Walker(null, 500.0, 500.0) { e, _ -> e < 510 }
        w.stickY = 1.0
        w.drag(PI / 2, 0.0) // to the east
        w.run(10.0, { _, _ -> 100.0 })
        assertTrue("${w.e}", w.e in 509.0..510.0)
    }

    @Test
    fun goesWithThePhone() {
        val w = Walker(route, 0.0, 0.0)
        var s = route.spot(3000.0)
        w.follow(s.e, s.n, null)
        assertTrue(w.live)
        assertEquals(3000.0, w.at, 1.0)
        s = route.spot(3010.0)
        w.follow(s.e, s.n, 1.0)
        w.run(1.0)
        assertTrue("glides", hypot(w.e - s.e, w.n - s.n) in 0.5..9.0)
        w.run(6.0)
        assertEquals(0.0, hypot(w.e - s.e, w.n - s.n), 0.2)
        assertEquals(1.0, w.view, 0.05)
        // Without a picture of the land the heights are those of the route
        w.jump(3000.0)
        w.run(0.1, { _, _ -> Double.NaN })
        assertEquals(route.spot(3000.0).h, look.personH, 0.1)
        assertTrue(w.h.isNaN())
        w.face(2.0)
        assertEquals(2.0, w.view, 0.0)
    }

    @Test
    fun whatTheCameraSees() {
        look.e = 1000.0; look.n = 1000.0; look.h = 500.0; look.azimuth = 0.7; look.pitch = -0.2
        val random = java.util.Random(4)
        val p = DoubleArray(3)
        for (shift in listOf(0.0, 0.3)) for ((w, h) in listOf(800 to 1500, 1500 to 800)) {
            look.shift = shift
            look.aim(w, h)
            val m = FloatArray(16)
            look.matrix(1.0, 100_000.0, m)
            repeat(3000) {
                val x = random.nextGaussian() * 300
                val y = random.nextGaussian() * 200
                val z = random.nextGaussian() * 300
                look.project(x, y, z, p)
                val cw = m[3] * x + m[7] * y + m[11] * z
                assertEquals(cw, p[2], 0.01)
                if (p[2] < 1.5) return@repeat
                assertEquals((m[0] * x + m[4] * y + m[8] * z) / cw, p[0], 1e-3 * (1 + abs(p[0])))
                assertEquals((m[1] * x + m[5] * y + m[9] * z) / cw, p[1], 1e-3 * (1 + abs(p[1])))
                // A point in the picture is never left out
                if (abs(p[0]) < 1 && abs(p[1]) < 1) assertTrue(look.sees(1000 + x, 1000 - z, 1000 + x, 1000 - z, 500 + y, 500 + y))
            }
        }
    }
}
