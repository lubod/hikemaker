package io.github.lubod.hikemaker

import android.Manifest
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.location.LocationManager
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import java.io.File
import java.time.Duration

/** Not a test: makes the pictures for Google Play from the real screens, with -Pstore into build/store. English is the main language of the shop page. */
@RunWith(ScreenRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = PHONE, shadows = [ShadowGl20::class, ShadowGl30::class])
open class StoreTest : Phone() {
    private val files = Files { path -> listOf("src/main/assets", System.getProperty("land")).map { File(it, path) }.first { it.exists() }.readBytes() }
    private val root: View get() = activity.window.decorView

    @Before
    fun wanted() = assumeTrue(System.getProperty("store") != null)

    private fun idle(ms: Long = 300) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun save(name: String, bitmap: Bitmap, format: Bitmap.CompressFormat = Bitmap.CompressFormat.JPEG) {
        val file = File(System.getProperty("store")!!, "${activity.getString(R.string.language)}/$name.${if (format == Bitmap.CompressFormat.PNG) "png" else "jpg"}")
        file.parentFile!!.mkdirs()
        file.outputStream().use { bitmap.compress(format, 92, it) }
    }

    private fun screen(): Bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }

    private fun mapScreen(): Bitmap {
        waitFor("the squares") {
            screen()
            map.complete
        }
        return screen()
    }

    /** The window lies over the darker page, as on the phone. */
    private fun over(page: Bitmap, dialog: Dialog): Bitmap {
        val canvas = Canvas(page)
        canvas.drawColor(Color.argb(150, 0, 0, 0))
        val window = dialog.window!!.decorView
        canvas.translate((page.width - window.width) / 2f, (page.height - window.height) / 2f)
        window.draw(canvas)
        return page
    }

    private fun planned(from: String, to: String) {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        search(from)
        press(R.id.map_second, activity.getString(R.string.route_from))
        search(to)
        press(R.id.map_first, activity.getString(R.string.route_here))
        waitFor("the route") { find<ProfileView>(R.id.profile).line != null }
    }

    /** The page of the walk with the land that OpenGL draws under it. */
    private fun walk(at: Double, camera: Double): Bitmap {
        click(R.id.map_walk)
        val walker = page().walk.walker!!
        walker.camera(camera)
        walker.jump(at)
        idle()
        val view = find<ViewGroup>(R.id.walk_place).getChildAt(0) as WalkView
        WalkView::class.java.getDeclaredField("ready").apply { isAccessible = true }.set(view, true) // the page does not wait for its own picture
        val signs = Signs(Data.maps.places.filter { it.kind != Kind.PEAK || it.alone > 150 })
        val look = Look().apply { shift = view.covered }
        Screen.open()
        val scene = Scene(Data.maps, files, 8)
        scene.start()
        scene.show(find<ProfileView>(R.id.walk_profile).line)
        scene.resize(root.width, root.height)
        var marks = emptyList<Signs.Mark>()
        Screen.shot("store_walk_${Words.tongue.code}", root.width, root.height) {
            val end = System.currentTimeMillis() + 60_000
            var frames = 0
            while (!scene.complete || frames < 60) {
                walker.update(if (scene.complete) 1 / 30.0 else 0.0, scene.ground::height, look)
                scene.frame(look, 10.0, 50)
                marks = signs.marks(scene.look, scene::visible)
                if (scene.complete) frames++
                check(System.currentTimeMillis() < end) { "not complete" }
                Thread.sleep(2)
            }
        }
        idle()
        find<SignsView>(R.id.walk_signs).show(marks, signs.person(scene.look))
        scene.close()
        val page = BitmapFactory.decodeFile(File(System.getProperty("pictures"), "store_walk_${Words.tongue.code}.png").path).copy(Bitmap.Config.ARGB_8888, true)
        for (id in intArrayOf(R.id.walk_signs, R.id.walk_tools, R.id.walk_panel)) Canvas(page).let { canvas ->
            val part = find<View>(id)
            canvas.translate(part.left.toFloat(), part.top.toFloat())
            part.draw(canvas)
        }
        return page
    }

    private fun look(from: String, name: String, turn: Float): Bitmap {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_place)
        val dialog = ShadowDialog.getLatestDialog()
        dialog.findViewById<EditText>(R.id.search).setText(from)
        shadowOf(dialog.findViewById<ListView>(R.id.list)).performItemClick(0)
        waitFor("the panorama") { find<SkyView>(R.id.sky).panorama != null }
        waitFor("the texts") { find<TextView>(R.id.where).text.contains(name) && !find<View>(R.id.message).isVisible }
        find<SkyView>(R.id.sky).onDrag(turn, 0f)
        idle()
        return screen()
    }

    @Test
    fun walkBehind() {
        planned("hrebienok", "teryho chata")
        save("phone_1_3d", walk(3900.0, Walker.CHASE))
    }

    @Test
    fun walkDrone() {
        planned("hrebienok", "zbojnicka chata")
        save("phone_2_drone", walk(3000.0, Walker.DRONE))
    }

    @Test
    fun routeOnTheMap() {
        planned("hrebienok", "teryho chata")
        save("phone_3_route", mapScreen())
    }

    @Test
    fun leading() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        val way = RouteTest.route(RouteTest.place("Podlesok"), RouteTest.place("Kláštorisko"))!!
        fun walk(metres: Double) = way.spot(metres).let { Utm.toDegrees(it.e, it.n) }.let { (lat, lon) -> gps(lat, lon, 15_000) }
        click(R.id.start_map)
        walk(0.0)
        waitFor("the position") { map.me != null }
        search("klastorisko")
        action(activity.getString(R.string.route_here))
        waitFor("the route") { title == activity.getString(R.string.my_place) + " – Kláštorisko" }
        action(activity.getString(R.string.navigate))
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null && RecordService.guide != null }
        for (i in 0..9) walk(5.0 + i * 15)
        map.azimuth = -2.2
        map.course = -2.2
        repeat(40) { screen() }
        save("phone_4_navigation", mapScreen())
    }

    @Test
    fun lookFromKrivan() = save("phone_5_view", look("krivan", "Kriváň", 0f))

    @Test
    fun story() {
        waitFor("the maps") { find<View>(R.id.start).isVisible }
        click(R.id.start_map)
        search("gerlachovsky stit")
        val page = mapScreen()
        click(R.id.map_story)
        save("phone_6_story", over(page, ShadowDialog.getLatestDialog()))
    }

    @Test
    @Config(qualifiers = FOLDABLE)
    open fun foldableWalk() {
        planned("hrebienok", "teryho chata")
        save("foldable_1_3d", walk(3900.0, Walker.CHASE))
    }

    @Test
    @Config(qualifiers = FOLDABLE)
    open fun foldableMap() {
        planned("hrebienok", "teryho chata")
        save("foldable_2_route", mapScreen())
    }

    @Test
    @Config(qualifiers = FOLDABLE)
    open fun foldableLook() = save("foldable_3_view", look("krivan", "Kriváň", 0f))

    @Test
    fun icon() {
        // Google Play rounds the corners itself and a launcher shows only the middle 72 of 108 parts
        val bitmap = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(activity.getColor(R.color.night))
        val side = 512 * 108 / 72
        activity.getDrawable(R.drawable.icon_front)!!.apply { setBounds(0, 0, side, side) }.let {
            canvas.translate((512 - side) / 2f, (512 - side) / 2f)
            it.draw(canvas)
        }
        save("icon_512", bitmap, Bitmap.CompressFormat.PNG)
    }

    /** The land of the app with its name, 1024 x 500. */
    @Test
    fun banner() {
        Words.use(activity)
        val r = RouteTest.route(RouteTest.place("Štrbské Pleso"), RouteTest.place("Chata pod Rysmi"))!!
        val w = 2048
        val h = 1000
        val s = r.spot(5500.0)
        val t = r.spot(5560.0)
        val a = kotlin.math.atan2(t.e - s.e, t.n - s.n)
        Screen.open()
        val scene = Scene(Data.maps, files, 8)
        scene.start()
        scene.show(r)
        scene.resize(w, h)
        val look = Look().apply {
            e = s.e - Math.sin(a) * 100; n = s.n - Math.cos(a) * 100; azimuth = a - 0.22; personE = s.e; personN = s.n; personAzimuth = a; person = false
        }
        Screen.shot("store_banner_${Words.tongue.code}", w, h) {
            val end = System.currentTimeMillis() + 60_000
            var frames = 0
            while (!scene.complete || frames < 5) {
                look.h = scene.ground.height(s.e, s.n).let { if (it.isNaN()) s.h else it } + 60
                look.pitch = 0.02
                scene.frame(look, 10.0, 50)
                if (scene.complete) frames++
                check(System.currentTimeMillis() < end) { "not complete" }
                Thread.sleep(2)
            }
        }
        scene.close()
        val land = BitmapFactory.decodeFile(File(System.getProperty("pictures"), "store_banner_${Words.tongue.code}.png").path)
        val bitmap = Bitmap.createBitmap(1024, 500, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawBitmap(land, null, RectF(0f, 0f, 1024f, 500f), Paint(Paint.FILTER_BITMAP_FLAG))
        canvas.drawRect(0f, 0f, 1024f, 500f, Paint().apply { shader = LinearGradient(0f, 0f, 760f, 0f, Color.argb(225, 16, 28, 32), Color.argb(0, 16, 28, 32), Shader.TileMode.CLAMP) })
        activity.getDrawable(R.drawable.icon_front)!!.apply { setBounds(26, 62, 206, 242) }.draw(canvas)
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 78f; typeface = Typeface.DEFAULT_BOLD }
        canvas.drawText("HikeMaker", 64f, 300f, text)
        text.apply { textSize = 33f; typeface = Typeface.DEFAULT; color = activity.getColor(R.color.gold) }
        val slovak = Words.tongue === Slovak
        canvas.drawText(if (slovak) "Slovenské hory v mape," else "Mountains of Slovakia:", 64f, 356f, text)
        canvas.drawText(if (slovak) "v kamere a v 3D" else "map, camera and 3D", 64f, 400f, text)
        save("banner", bitmap)
    }
}

private const val PHONE = "w432dp-h768dp-400dpi"
private const val FOLDABLE = "w852dp-h883dp-xhdpi"

@Config(sdk = [35], qualifiers = "sk-$PHONE", shadows = [ShadowGl20::class, ShadowGl30::class])
class StoreSlovakTest : StoreTest() {
    @Test
    @Config(qualifiers = "sk-$FOLDABLE")
    override fun foldableWalk() = super.foldableWalk()

    @Test
    @Config(qualifiers = "sk-$FOLDABLE")
    override fun foldableMap() = super.foldableMap()

    @Test
    @Config(qualifiers = "sk-$FOLDABLE")
    override fun foldableLook() = super.foldableLook()
}
