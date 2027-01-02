package io.github.lubod.hikeahead

import android.Manifest
import android.app.AlertDialog
import android.content.ComponentCallbacks2
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.hardware.GeomagneticField
import android.location.Location
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.FrameLayout
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.view.PreviewView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import androidx.core.view.updateLayoutParams
import androidx.core.view.updateMargins
import java.util.concurrent.Executors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt

class MainActivity : ComponentActivity(), MapPage.Host {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("hikeahead", MODE_PRIVATE) }

    private lateinit var sky: SkyView
    private lateinit var camera: Camera
    private lateinit var compass: Compass
    private lateinit var position: Position
    private val heading = Heading()

    // Made by the worker
    private lateinit var maps: Maps
    private val land get() = maps.land
    private val places get() = maps.places
    private var page: MapPage? = null

    /** The place the user looks from; null is where the phone is. */
    private var from: Place? = null
    private var live = false // camera and position are allowed and wanted
    private var asked = 0 // number of the last panorama asked for
    private var askedAt: Utm.Point? = null
    private var took = 0L
    private var lift = 0.0 // correction of the camera's tilt in radians
    private var byFinger = false
    private var azimuth = 0.0
    private var pitch = 0.0
    private var turned = 0.0
    private var angle = 65.0
    private var tapped: Seen? = null
    private var whereFor: Location? = null
    private var whereText = ""
    private var resumed = false

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION)) goLive() else refused()
    }
    private var afterwards: () -> Unit = {}
    private val positionPermission = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION)) located() else refused()
    }
    private val saver = registerForActivityResult(ActivityResultContracts.CreateDocument("application/gpx+xml")) { uri ->
        val name = prefs.getString("exporting", null)
        if (uri != null && name != null) write(uri, name)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Words.use(this)
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))
        setContentView(R.layout.main)
        sky = findViewById(R.id.sky)
        camera = Camera(this, findViewById<PreviewView>(R.id.camera))
        compass = Compass(this, heading)
        position = Position(this, ::onFix)
        lift = prefs.getFloat("lift", 0f).toDouble()
        camera.correction = prefs.getFloat("lens", 1f).toDouble()
        sky.kinds = Kind.entries.filter { prefs.getBoolean("show_${it.key}", it != Kind.START) }.toSet()

        sky.look = ::look
        sky.focal = { if (drawn()) Lens.forAngle(angle, sky.width, sky.height) else camera.focalInView() }
        sky.onDrag = ::drag
        sky.onPinch = ::pinch
        sky.onPlace = ::showPlace
        click(R.id.start_live) { askAndGoLive() }
        click(R.id.start_place) { choosePlace() }
        click(R.id.start_about) { about() }
        click(R.id.align) { if (drawn()) toggleFinger() else align(true) }
        click(R.id.align_done) { align(false) }
        click(R.id.align_reset) { resetAlignment() }
        click(R.id.names) { chooseNames() }
        click(R.id.from) { if (from == null) choosePlace() else backToLive() }
        click(R.id.info) { findViewById<View>(R.id.details).let { it.isVisible = !it.isVisible } }
        click(R.id.card_close) { showPlace(null) }
        click(R.id.card_map) { tapped?.let { openMap(it.place) } }
        click(R.id.open_map) { openMap() }
        click(R.id.start_map) { openMap() }
        click(R.id.card_look) { tapped?.let { lookFrom(it.place) } }
        click(R.id.card_story) { tapped?.let { s -> maps.facts[s.place]?.let { Facts.show(this, s.place, it) } } }

        val panel = findViewById<View>(R.id.panel)
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root)) { _, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val gap = (12 * resources.displayMetrics.density).toInt()
            sky.topInset = bars.top
            panel.setPadding(bars.left + gap, gap / 2, bars.right + gap, bars.bottom + gap / 2)
            findViewById<View>(R.id.start).setPadding(bars.left + 2 * gap, bars.top + 2 * gap, bars.right + 2 * gap, bars.bottom + 2 * gap)
            for (id in intArrayOf(R.id.map_panel, R.id.walk_panel)) findViewById<View>(id).setPadding(bars.left + gap, gap / 2, gap, bars.bottom + gap / 2)
            findViewById<SignsView>(R.id.walk_signs).topInset = bars.top
            for (id in intArrayOf(R.id.open_map, R.id.map_tools, R.id.walk_tools)) findViewById<View>(id).updateLayoutParams<FrameLayout.LayoutParams> {
                updateMargins(top = bars.top + gap / 2, right = bars.right + gap / 2)
            }
            findViewById<MapView>(R.id.map).topInset = bars.top
            insets
        }
        panel.addOnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ -> sky.bottomInset = bottom - top }
        findViewById<View>(R.id.map_panel).addOnLayoutChangeListener { v, left, top, right, bottom, _, _, _, _ ->
            val map = findViewById<MapView>(R.id.map)
            val beside = right - left < map.width * 0.9
            map.bottomInset = if (beside || !v.isVisible) 0 else bottom - top
            map.leftInset = if (beside) right - left else 0
        }
        arrange(resources.configuration)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = when {
                page?.open == true -> if (page?.back() != true) closeMap() else Unit
                findViewById<View>(R.id.aligning).isVisible -> align(false)
                tapped != null -> showPlace(null)
                from != null -> backToLive()
                else -> finish()
            }
        })

        message(getString(R.string.loading))
        worker.execute {
            val read = Maps.of(this)
            main.post { if (!isDestroyed) loaded(read) }
            read.facts // so that the first place does not wait for them
        }
    }

    private fun loaded(read: Maps) {
        maps = read
        message(null)
        page = MapPage(this, read, prefs, this)
        if (RecordService.recorder != null || intent.getBooleanExtra(MAP, false)) openMap() else if (allowed(Manifest.permission.ACCESS_FINE_LOCATION) && prefs.getBoolean("live", false)) goLive() else welcome(true)
    }

    /** From the notification of the recording. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(MAP, false) && page?.open == false) openMap()
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        page?.walk?.resume()
        compass.start()
        if (live || page?.open == true) locate()
        main.post(tick)
        main.post(turning)
    }

    override fun onPause() {
        resumed = false
        compass.stop()
        position.stop()
        main.removeCallbacks(tick)
        main.removeCallbacks(turning)
        page?.save()
        page?.walk?.pause()
        super.onPause()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) page?.map?.rest()
    }

    override fun onDestroy() {
        page?.close()
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        arrange(newConfig)
        camera.turned(rotation())
    }

    /** In a low window the buttons stand beside the texts. */
    private fun arrange(config: Configuration) {
        val wide = config.orientation == Configuration.ORIENTATION_LANDSCAPE
        findViewById<LinearLayout>(R.id.bottom).orientation = if (wide) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        for (id in intArrayOf(R.id.texts, R.id.buttons)) findViewById<View>(id).updateLayoutParams<LinearLayout.LayoutParams> {
            width = if (wide) 0 else LinearLayout.LayoutParams.MATCH_PARENT
            weight = if (wide) 1f else 0f
        }
        for (id in intArrayOf(R.id.map_panel, R.id.walk_panel)) findViewById<View>(id).updateLayoutParams<FrameLayout.LayoutParams> {
            width = if (wide) ((if (id == R.id.map_panel) 430 else 360) * resources.displayMetrics.density).toInt() else FrameLayout.LayoutParams.MATCH_PARENT
            gravity = if (wide) Gravity.BOTTOM or Gravity.START else Gravity.BOTTOM
        }
    }

    // --- where the user looks from ---

    private fun welcome(show: Boolean) = show(if (show) Screen.START else Screen.VIEW)

    private enum class Screen { START, VIEW, MAP }

    private fun show(screen: Screen) {
        findViewById<View>(R.id.start).isVisible = screen == Screen.START
        findViewById<View>(R.id.panel).isVisible = screen == Screen.VIEW
        findViewById<View>(R.id.open_map).isVisible = screen == Screen.VIEW
        sky.isVisible = screen != Screen.MAP
        if (screen != Screen.MAP) page?.hide()
        if (screen != Screen.VIEW) camera.stop()
        if (screen == Screen.VIEW) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun openMap(place: Place? = null) {
        val map = page ?: return
        align(false)
        show(Screen.MAP)
        if (resumed) locate()
        map.show(place)
    }

    private fun closeMap() {
        if (from != null) return welcome(false)
        if (!live) return welcome(true)
        welcome(false)
        startCamera()
        position.fix?.let(::onFix)
    }

    /** The position is found out while somebody looks at it. */
    private fun locate() {
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION)) position.start()
    }

    /** Privacy, warnings and the sources of the data, which their licences ask to name. */
    private fun about() {
        AlertDialog.Builder(this).setTitle(R.string.app_name)
            .setMessage(getString(R.string.about_text, packageManager.getPackageInfo(packageName, 0).versionName))
            .setPositiveButton(R.string.close, null)
            .setNegativeButton(R.string.about_privacy) { _, _ ->
                runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(getString(R.string.privacy_link)))) }.onFailure { Toast.makeText(this, R.string.no_browser, Toast.LENGTH_LONG).show() }
            }.show()
    }

    private fun startCamera() {
        if (!camera.on && allowed(Manifest.permission.CAMERA)) camera.start { askedAt?.let { ask(it.e, it.n) } }
    }

    private fun askAndGoLive() {
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION) && allowed(Manifest.permission.CAMERA)) return goLive()
        permissions.launch(arrayOf(Manifest.permission.CAMERA, Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
    }

    private fun refused() {
        AlertDialog.Builder(this).setMessage(R.string.refused)
            .setPositiveButton(R.string.settings) { _, _ ->
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
            }
            .setNegativeButton(R.string.close, null).show()
    }

    private fun goLive() {
        prefs.edit().putBoolean("live", true).apply()
        from = null
        askedAt = null
        sky.panorama = null
        welcome(false)
        showPlace(null)
        if (!live) {
            live = true
            if (resumed) locate()
        }
        startCamera()
        position.fix?.let(::onFix)
        refresh()
    }

    private fun backToLive() {
        if (live) goLive() else {
            from = null
            sky.panorama = null
            showPlace(null)
            welcome(true)
        }
    }

    private fun lookFrom(place: Place) {
        from = place
        welcome(false)
        showPlace(null)
        align(false)
        turned = 0.0
        pitch = 0.0
        byFinger = !heading.ready
        sky.panorama = null
        ask(place.e, place.n)
    }

    private fun onFix(fix: Location) {
        if (!::maps.isInitialized) return
        page?.onFix(fix)
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        if (page?.open == true) return turnToGrid(at.e, at.n)
        if (from != null || !live) return
        val last = askedAt
        if (!land.covers(at.e, at.n)) {
            sky.panorama = null
            askedAt = null
        } else if (last == null || hypot(at.e - last.e, at.n - last.n) > maxOf(20.0, fix.accuracy * 0.7)) {
            ask(at.e, at.n)
        }
        refresh()
    }

    /** Works out the panorama in the background. */
    private fun ask(e: Double, n: Double) {
        val number = ++asked
        askedAt = Utm.Point(e, n)
        turnToGrid(e, n)
        val picture = drawn()
        sky.landscape = picture
        worker.execute {
            if (number != asked) return@execute
            val start = SystemClock.elapsedRealtime()
            val view = Panorama.look(land, places, e, n, picture)
            main.post {
                if (number != asked || isDestroyed) return@post
                took = SystemClock.elapsedRealtime() - start
                val first = sky.panorama == null
                sky.panorama = view
                // A look turned by the finger starts at the most remarkable summit
                if (first && drawn()) view?.seen?.firstOrNull()?.let {
                    azimuth = atan2(it.east, it.north)
                }
                refresh()
            }
        }
        refresh()
    }

    private fun turnToGrid(e: Double, n: Double) {
        val (lat, lon) = Utm.toDegrees(e, n)
        val field = GeomagneticField(lat.toFloat(), lon.toFloat(), 1200f, System.currentTimeMillis())
        heading.toGrid = Math.toRadians(field.declination.toDouble()) - Utm.convergence(lat, lon)
    }

    /** Whether the land is drawn because there is no camera picture under it. */
    private fun drawn() = from != null || !camera.on

    // --- the look ---

    @Suppress("DEPRECATION") // the display of the activity may be missing while it is being turned
    private fun rotation() = windowManager.defaultDisplay.rotation

    private fun look(gaze: Gaze): Boolean {
        if (drawn() && (byFinger || !heading.ready)) {
            gaze.set(azimuth, pitch)
            return true
        }
        if (!heading.ready) return false
        heading.fill(gaze, rotation())
        if (drawn()) {
            gaze.turn(turned)
            azimuth = gaze.azimuth
            pitch = gaze.pitch
        } else {
            gaze.lift(lift)
        }
        return true
    }

    private fun drag(dx: Float, dy: Float) {
        val f = sky.focal()
        if (f <= 0) return
        val side = dx / f / cos(pitch.coerceIn(-1.2, 1.2))
        if (drawn()) {
            if (byFinger || !heading.ready) {
                azimuth = Heading.wrap(azimuth - side)
                pitch = (pitch + dy / f).coerceIn(-0.7, 0.7)
            } else {
                turned -= side
            }
        } else if (sky.aligning) {
            heading.correction -= dx / f
            lift = (lift + dy / f).coerceIn(-0.15, 0.15)
        }
    }

    private fun pinch(factor: Float) {
        if (drawn()) angle = (angle / factor).coerceIn(8.0, 95.0)
        else if (sky.aligning) camera.correction = (camera.correction * factor).coerceIn(0.8, 1.25)
        else camera.zoom(factor)
    }

    private fun toggleFinger() {
        if (!heading.ready) return
        byFinger = !byFinger
        turned = 0.0
        refresh()
    }

    private fun align(on: Boolean) {
        val was = sky.aligning
        sky.aligning = on
        heading.held = on
        if (was && !on) {
            heading.aligned = true
            prefs.edit().putFloat("lift", lift.toFloat()).putFloat("lens", camera.correction.toFloat()).apply()
        }
        findViewById<View>(R.id.aligning).isVisible = on
        findViewById<View>(R.id.bottom).isVisible = !on
        if (on) showPlace(null)
    }

    private fun resetAlignment() {
        heading.correction = 0.0
        heading.aligned = false
        lift = 0.0
        camera.correction = 1.0
    }

    // --- texts ---

    private val tick = object : Runnable {
        override fun run() {
            refresh()
            main.postDelayed(this, 500)
        }
    }

    /** Turns the arrow on the map. */
    private val turning = object : Runnable {
        private val gaze = Gaze()

        override fun run() {
            val map = page?.takeIf { it.open }?.map
            if (map != null && heading.ready) {
                heading.fill(gaze, rotation())
                // Upright the phone points where the camera looks, lying flat where its upper edge does
                map.azimuth = atan2(gaze.ahead[0] + gaze.up[0], gaze.ahead[1] + gaze.up[1])
            }
            main.postDelayed(this, if (map != null) 80 else 500)
        }
    }

    private fun refresh() {
        if (page?.open == true) return page!!.refresh()
        if (!::maps.isInitialized || findViewById<View>(R.id.start).isVisible) return
        val here = from
        val fix = position.fix
        sky.landscape = drawn()
        text(R.id.where, if (here != null) getString(R.string.looking_from, here.name, Words.metres(here.height)) else if (fix == null) "" else listOfNotNull(where(fix), page?.left()).joinToString("\n"))
        findViewById<Button>(R.id.align).setText(if (!drawn()) R.string.align else if (byFinger) R.string.by_phone else R.string.by_finger)
        findViewById<Button>(R.id.align).isEnabled = if (drawn()) heading.ready else sky.panorama != null
        findViewById<Button>(R.id.from).setText(if (here == null) R.string.look_from else R.string.back)
        text(R.id.details, details(fix))
        message(
            when {
                here == null && fix == null && !position.enabled -> getString(R.string.location_off)
                here == null && fix == null -> getString(R.string.searching)
                here == null && askedAt == null -> getString(R.string.outside)
                sky.panorama == null -> getString(R.string.counting)
                here == null && !drawn() && compass.poor && !heading.aligned -> getString(R.string.poor_compass)
                else -> null
            },
        )
    }

    override fun where(fix: Location): String {
        if (whereFor !== fix) {
            whereFor = fix
            whereText = whereAmI(fix)
        }
        return whereText
    }

    private fun whereAmI(fix: Location): String {
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        if (!land.covers(at.e, at.n)) return getString(R.string.position, Words.metres(fix.altitude.toInt()), fix.accuracy.toInt())
        val height = maps.relief.height(at.e, at.n).let { if (it.isNaN()) fix.altitude else it }
        val first = getString(R.string.position, Words.metres(height.toInt()), fix.accuracy.toInt())
        val place = maps.near(at.e, at.n, 3000.0)?.let { (p, d) -> if (d < 40) p.name else "${p.name} ${Words.distance(d)}" }
        val trail = maps.network.nearest(at.e, at.n, 2000.0)?.let {
            val name = "${Words.color(maps.network.color(it.edge))}: ${maps.network.name(it.edge)}"
            if (it.away < maxOf(25f, fix.accuracy * 1.5f)) name else getString(R.string.trail_away, Words.distance(it.away), name)
        }
        return listOfNotNull(listOfNotNull(first, place).joinToString(" · "), trail).joinToString("\n")
    }

    private fun details(fix: Location?): String = buildString {
        fun signed(v: Double) = Words.decimal("%+.1f°", Math.toDegrees(v))
        if (fix != null) appendLine(getString(R.string.info_position, String.format(java.util.Locale.ROOT, "%.5f, %.5f", fix.latitude, fix.longitude), fix.altitude.roundToInt(), fix.accuracy.roundToInt()))
        val error = compass.error?.let { "±${it.roundToInt()}°" } ?: getString(R.string.info_unknown)
        appendLine(getString(R.string.info_compass, if (compass.poor) getString(R.string.info_poor, error) else error, signed(heading.correction), signed(lift)))
        val f = sky.focal()
        if (f > 0) appendLine(getString(R.string.info_view,
            Math.toDegrees(2 * kotlin.math.atan(maxOf(sky.width, sky.height) / 2 / f)).roundToInt(), Words.decimal("%.2f", camera.correction), took, sky.panorama?.seen?.size ?: 0))
        append(getString(R.string.sources))
    }

    private fun showPlace(s: Seen?) {
        tapped = s
        findViewById<View>(R.id.card).isVisible = s != null
        if (s == null) return
        text(R.id.card_title, "${s.place.kind.symbol} ${s.place.name}")
        val way = atan2(s.east, s.north)
        val rise = s.place.height - (sky.panorama?.ground ?: 0.0).toInt()
        val facts = listOf(
            getString(R.string.above_sea, Words.metres(s.place.height)), Words.distance(s.distance),
            "${Words.side(way)} ${Words.degrees(way)}°", getString(if (rise >= 0) R.string.higher else R.string.lower, Words.metres(kotlin.math.abs(rise))),
        ).joinToString(" · ")
        text(R.id.card_facts, if (s.place.note.isEmpty()) facts else "${Words.tongue.note(s.place.note)}\n$facts")
        val story = maps.facts[s.place]
        findViewById<View>(R.id.card_story).isVisible = story != null
        text(R.id.card_story_text, story?.short ?: "")
    }

    private fun message(text: String?) {
        findViewById<TextView>(R.id.message).let {
            it.isVisible = text != null
            if (text != null && it.text.toString() != text) it.text = text
        }
    }

    // --- what the map asks for ---

    override val fix: Location? get() = position.fix

    override fun trouble(): String? = when {
        !allowed(Manifest.permission.ACCESS_FINE_LOCATION) -> null
        !position.enabled -> getString(R.string.location_off)
        position.fix == null -> getString(R.string.searching)
        page?.covered == true -> null
        else -> getString(R.string.map_outside)
    }

    override fun locate(recording: Boolean, then: () -> Unit) {
        if (recording && !prefs.getBoolean("background_agreed", false)) return explainBackground { locate(true, then) }
        val wanted = arrayListOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        // Without notifications the recording works too, so it asks for them only once
        if (recording && Build.VERSION.SDK_INT >= 33 && !prefs.getBoolean("notifications_asked", false)) {
            wanted.add(Manifest.permission.POST_NOTIFICATIONS)
            prefs.edit().putBoolean("notifications_asked", true).apply()
        }
        afterwards = then
        if (wanted.all { allowed(it) || it == Manifest.permission.ACCESS_COARSE_LOCATION }) located() else positionPermission.launch(wanted.toTypedArray())
    }

    /** Google Play wants people to know and agree before the position is used with the app closed. */
    private fun explainBackground(agreed: () -> Unit) {
        AlertDialog.Builder(this).setTitle(R.string.background_title).setMessage(R.string.background_text)
            .setPositiveButton(R.string.agree) { _, _ ->
                prefs.edit().putBoolean("background_agreed", true).apply()
                agreed()
            }
            .setNegativeButton(R.string.cancel, null).show()
    }

    private fun located() {
        locate()
        afterwards()
        afterwards = {}
    }

    override fun look(place: Place) = lookFrom(place)

    override fun camera() = if (live && from == null) closeMap() else askAndGoLive()

    override fun batterySettings() = startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

    override fun voiceSettings() {
        // Not every phone has this page
        runCatching { startActivity(Intent("com.android.settings.TTS_SETTINGS")) }.onFailure { startActivity(Intent(Settings.ACTION_SETTINGS)) }
    }

    override fun export(hike: Hikes.Saved) {
        // Android may end the app while the user chooses the folder
        prefs.edit().putString("exporting", hike.file.name).apply()
        saver.launch("${hike.file.nameWithoutExtension.take(10)} ${hike.name.replace('/', '-')}.gpx")
    }

    private fun write(uri: Uri, name: String) = worker.execute {
        val done = runCatching {
            val hikes = RecordService.hikes(this)
            val hike = hikes.all().first { it.file.name == name }
            contentResolver.openOutputStream(uri, "wt")!!.use { it.write(Hikes.gpx(hike.name, hikes.steps(hike.file)).toByteArray()) }
        }.onFailure { android.util.Log.w("HikeAhead", "The hike cannot be written", it) }
        main.post { Toast.makeText(this, if (done.isSuccess) R.string.exported else R.string.not_exported, Toast.LENGTH_LONG).show() }
    }

    // --- dialogs ---

    private fun chooseNames() {
        val all = Kind.entries
        val on = BooleanArray(all.size) { all[it] in sky.kinds }
        AlertDialog.Builder(this).setTitle(R.string.names)
            .setMultiChoiceItems(R.array.kinds, on) { _, i, checked ->
                on[i] = checked
                sky.kinds = all.filterIndexed { k, _ -> on[k] }.toSet()
                prefs.edit().putBoolean("show_${all[i].key}", checked).apply()
            }
            .setPositiveButton(R.string.done, null).show()
    }

    private fun choosePlace() {
        if (!::maps.isInitialized) return
        pick(R.string.look_from, places.filter { land.mapped(it.e, it.n) && (it.kind != Kind.PEAK || it.alone > 300) }, ::lookFrom)
    }

    override fun pick(title: Int, places: List<Place>, then: (Place) -> Unit) {
        val good = places.sortedByDescending { if (it.note == Maps.POST) 0 else (if (it.note.isEmpty()) 0 else 4000) + (if (it.kind == Kind.PEAK) it.height else 1500) }
        val body = layoutInflater.inflate(R.layout.places, null)
        val adapter = object : ArrayAdapter<String>(this, android.R.layout.simple_list_item_1) {}
        var found = good
        fun fill(text: String) {
            val wanted = Place.plain(text.trim())
            found = good.filter { wanted in it.plain }.sortedByDescending { it.plain.startsWith(wanted) }.take(200)
            adapter.clear()
            adapter.addAll(found.map { "${if (it.note == Maps.POST) "•" else it.kind.symbol}  ${it.name}" + if (it.height > 0) ", ${Words.metres(it.height)}" else "" })
        }
        fill("")
        val dialog = AlertDialog.Builder(this).setTitle(title).setView(body).setNegativeButton(R.string.close, null).create()
        body.findViewById<ListView>(R.id.list).apply {
            this.adapter = adapter
            setOnItemClickListener { _, _, i, _ ->
                dialog.dismiss()
                then(found[i])
            }
        }
        body.findViewById<EditText>(R.id.search).addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable) = fill(s.toString())
        })
        dialog.show()
    }

    private fun click(id: Int, action: () -> Unit) = findViewById<View>(id).setOnClickListener { action() }

    private fun text(id: Int, text: String) {
        findViewById<TextView>(id).let { if (it.text.toString() != text) it.text = text }
    }

    private fun allowed(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    companion object {
        /** An intent with this opens the map. */
        const val MAP = "map"
    }
}
