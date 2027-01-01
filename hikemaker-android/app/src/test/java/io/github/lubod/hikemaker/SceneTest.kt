package io.github.lubod.hikemaker

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(ScreenRunner::class)
@Config(sdk = [35], application = android.app.Application::class, shadows = [ShadowGl20::class, ShadowGl30::class])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SceneTest {
    private val files = Files { path -> listOf("src/main/assets", System.getProperty("land")).map { File(it, path) }.first { it.exists() }.readBytes() }

    @Test
    fun pictures() {
        Screen.open()
        val scene = Scene(Data.maps, files, 8)
        scene.start()
        for ((name, from, to, at, back, up) in listOf(
            V("walk_eyes", "Hrebienok", "Téryho chata", 2500.0, 0.0, 1.7), V("walk_behind", "Hrebienok", "Téryho chata", 1400.0, 6.0, 3.0), V("walk_drone", "Hrebienok", "Téryho chata", 3500.0, 160.0, 110.0),
            V("walk_valley", "Hrebienok", "Téryho chata", 6200.0, 30.0, 14.0), V("walk_forest", "Marianka", "Pajštún", 1800.0, 7.0, 4.0), V("walk_castle", "Marianka", "Pajštún", 5000.0, 220.0, 160.0),
            V("walk_lake", "Štrbské Pleso", "Popradské pleso", 300.0, 60.0, 40.0), V("walk_raj", "Podlesok", "Kláštorisko", 2400.0, 12.0, 6.0),
        )) {
            val r = RouteTest.route(RouteTest.place(from), RouteTest.place(to))!!
            scene.show(r)
            val s = r.spot(at)
            val t = r.spot(at + 40)
            val a = kotlin.math.atan2(t.e - s.e, t.n - s.n)
            val look = Look()
            look.personE = s.e; look.personN = s.n; look.personAzimuth = a; look.step = 0.2; look.person = back > 2
            look.e = s.e - Math.sin(a) * back; look.n = s.n - Math.cos(a) * back; look.azimuth = a
            scene.resize(800, 1500)
            var frames = 0
            val began = System.currentTimeMillis()
            Screen.shot(name, 800, 1500) {
                while (true) {
                    val g = scene.ground.height(s.e, s.n).let { if (it.isNaN()) s.h else it }
                    look.personH = g
                    look.h = maxOf(g + up, (scene.ground.height(look.e, look.n).let { if (it.isNaN()) 0.0 else it }) + 1.7)
                    look.pitch = if (back > 0) -Math.atan2(look.h - g - 1.5, back) * 0.8 else -0.03
                    scene.frame(look, 10.0, 50)
                    frames++
                    if (scene.complete && frames > 3) break
                    check(System.currentTimeMillis() - began < 60_000) { "not complete" }
                    Thread.sleep(5)
                }
            }
            println("$name: $frames frames, ${System.currentTimeMillis() - began} ms, squares ${scene.ground.choose(doubleArrayOf(look.e, look.n, look.h), look::sees).size}")
        }
        scene.close()
    }

    /** Goes quickly along a route with the three cameras, as on the phone. */
    @Test
    fun moving() {
        Screen.open()
        val scene = Scene(Data.maps, files, 4)
        val signs = Signs(Data.maps.places.filter { it.kind != Kind.PEAK || it.alone > 150 })
        scene.start()
        scene.resize(540, 960)
        val look = Look()
        look.shift = 0.28
        val r = RouteTest.route(RouteTest.place("Hrebienok"), RouteTest.place("Téryho chata"))!!
        scene.show(r)
        val walker = Walker(r, 0.0, 0.0)
        for ((name, camera, from) in listOf(Triple("eyes", 0.0, 4200.0), Triple("behind", Walker.CHASE, 5200.0), Triple("drone", Walker.DRONE, 3000.0))) {
            walker.jump(from)
            walker.camera(camera)
            walker.times = 10
            walker.play(true)
            val marks = ArrayList<Signs.Mark>()
            var late = 0
            var longest = 0L
            Screen.shot("walk_moving_$name", 540, 960) {
                val began = System.currentTimeMillis()
                while (!(scene.complete && System.currentTimeMillis() - began > 300)) {
                    walker.update(0.0, scene.ground::height, look)
                    scene.frame(look, 1.0, 12)
                    check(System.currentTimeMillis() - began < 30_000)
                }
                repeat(150) {
                    val t = System.nanoTime()
                    walker.update(1 / 30.0, scene.ground::height, look)
                    scene.frame(look, it / 30.0, 3)
                    marks.clear()
                    marks.addAll(signs.marks(scene.look, scene::visible))
                    longest = maxOf(longest, System.nanoTime() - t)
                    if (!scene.complete) late++
                    // The land is always under the feet and the camera never under it
                    val under = scene.ground.height(look.personE, look.personN)
                    assertEquals(under, look.personH, 0.01)
                    assertEquals("the drawn land at ${walker.at}", Data.maps.relief.height(look.personE, look.personN), under, 2.5)
                    assertTrue(look.h > scene.ground.height(look.e, look.n) + 0.9)
                    Thread.sleep(8)
                }
            }
            assertEquals(from + 5 * 10 * Walker.PACE, walker.at, 5.0)
            val person = signs.person(scene.look)
            assertEquals("an arrow over the small person", camera == Walker.DRONE, person != null)
            if (person != null) assertTrue("${person.x} ${person.y}", person.x in 0.3f..0.7f && person.y in 0.2f..0.7f)
            val peaks = marks.map { it.place.name }
            println("$name: names $peaks, $late of 150 pictures not complete, the longest ${longest / 1_000_000} ms")
            if (camera != Walker.CHASE) assertTrue("no names: $peaks", marks.size > 2) // a wall stands there
            assertTrue(marks.all { it.x in 0f..1f && it.y in 0f..1f })
        }
        scene.close()
    }

    private data class V(val name: String, val from: String, val to: String, val at: Double, val back: Double, val up: Double)
}
