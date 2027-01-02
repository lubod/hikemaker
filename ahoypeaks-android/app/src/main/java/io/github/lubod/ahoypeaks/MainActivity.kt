package io.github.lubod.ahoypeaks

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
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.view.PreviewView
import androidx.core.content.IntentCompat
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import androidx.core.view.updateLayoutParams
import androidx.core.view.updateMargins
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt

/** The camera with the names, and the way between the pages of the app. */
class MainActivity : ComponentActivity(), MapPage.Host, MenuPage.Host {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("ahoypeaks", MODE_PRIVATE) }

    private lateinit var sky: SkyView
    private lateinit var camera: Camera
    private lateinit var compass: Compass
    private lateinit var position: Position
    private lateinit var card: PlaceCard
    private val heading = Heading()

    // Made by the worker
    private lateinit var maps: Maps
    private val land get() = maps.land
    private val places get() = maps.places
    private var page: MapPage? = null
    private lateinit var search: SearchPage
    private lateinit var hikesPage: HikesPage
    private lateinit var paper: Paper
    private lateinit var menu: MenuPage
    private lateinit var packsPage: PacksPage
    private lateinit var weatherPage: WeatherPage
    private val packs by lazy { Packs.of(this) }
    private val weather by lazy { Weather.of(this) }
    private val onPack: (Range?) -> Unit = ::packed
    private val onWeather: () -> Unit = ::forecast

    private enum class Screen { MAP, CAMERA, HIKES }

    private var screen = Screen.MAP
    private var bars = Insets.NONE

    /** The place the user looks from; null is where the phone is. */
    private var from: Place? = null
    private var asked = 0 // number of the last panorama asked for
    private var askedAt: Utm.Point? = null
    private var rough = false // the heights around it are only the rough ones
    private var took = 0L
    private var lift = 0.0 // correction of the camera's tilt in radians
    private var byFinger = false
    private var azimuth = 0.0
    private var pitch = 0.0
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

    private val opener = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) received(uri) }
    /** A file that came before the maps were ready. */
    private var waiting: Uri? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Words.use(this)
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))
        setContentView(R.layout.main)
        sky = findViewById(R.id.sky)
        camera = Camera(this, findViewById<PreviewView>(R.id.camera))
        compass = Compass(this, heading)
        position = Position(this, ::onFix)
        card = PlaceCard(findViewById(R.id.camera_card))
        lift = prefs.getFloat("lift", 0f).toDouble()
        camera.correction = prefs.getFloat("lens", 1f).toDouble()
        sky.kinds = Kind.entries.filter { prefs.getBoolean("show_${it.key}", it != Kind.START) }.toSet()

        sky.look = ::look
        sky.focal = { if (drawn()) Lens.forAngle(angle, sky.width, sky.height) else camera.focalInView() }
        sky.onDrag = ::drag
        sky.onPinch = ::pinch
        sky.onPlace = ::showPlace
        click(R.id.tab_map) {
            page?.leaveHike()
            show(Screen.MAP)
        }
        click(R.id.tab_camera) { camera() }
        click(R.id.tab_hikes) { hikes() }
        click(R.id.map_menu) {
            menu.show()
            changed()
        }
        click(R.id.camera_align) { align(true) }
        click(R.id.align_done) { align(false) }
        click(R.id.align_reset) { resetAlignment() }
        click(R.id.camera_back) { closeCamera() }
        click(R.id.view_phone) { byFinger = false }
        click(R.id.view_walk) {
            from?.let {
                show(Screen.MAP)
                page?.walk(it)
            }
        }

        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root)) { _, insets ->
            bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val keyboard = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val gap = dp(12)
            for (id in intArrayOf(R.id.search_page, R.id.menu_page)) findViewById<View>(id).setPadding(bars.left + gap, bars.top, bars.right + gap, maxOf(bars.bottom, keyboard))
            pad()
            insets
        }
        findViewById<View>(R.id.camera_panel).addOnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ -> sky.bottomInset = bottom - top }
        val map = findViewById<MapView>(R.id.map)
        findViewById<View>(R.id.map_top).addOnLayoutChangeListener { v, _, top, _, bottom, _, _, _, _ -> map.topInset = if (bottom == top) v.top else bottom }
        findViewById<View>(R.id.map_panel).addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> besideOrUnder() }
        arrange(resources.configuration)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = back()
        })

        // After a turn of the phone or from the list of last apps it is the same old file again
        if (savedInstanceState == null) sent(intent)?.let { waiting = it }
        message(getString(R.string.loading))
        worker.execute {
            val read = Maps.of(this)
            if (Ski.season(MapPage.today())) read.ski
            if (Sport.of(prefs) == Sport.BIKE) read.bike
            main.post { if (!isDestroyed) loaded(read) }
            read.bike // so that the switch on the map does not wait for it
            read.facts // so that the first place does not wait for them
        }
    }

    private fun loaded(read: Maps) {
        maps = read
        message(null)
        search = SearchPage(this, read).also { worker.execute(it::prepare) }
        hikesPage = HikesPage(this, read.tracks!!, ::pick, ::follow) { hike ->
            show(Screen.MAP)
            page?.load(hike)
        }
        paper = Paper(this)
        menu = MenuPage(this, paper, prefs, this)
        packsPage = PacksPage(this, paper, packs, ::fetch)
        weatherPage = WeatherPage(this, paper, weather)
        packs.onChange = onPack
        weather.onChange = onWeather
        page = MapPage(this, read, prefs, packs, this)
        show(Screen.MAP)
        locate()
        waiting?.let(::received)
    }

    private fun back() {
        when {
            page == null -> finish()
            search.open -> search.close()
            paper.open -> paper.back()
            screen == Screen.CAMERA -> if (findViewById<View>(R.id.aligning).isVisible) align(false) else if (tapped != null) showPlace(null) else closeCamera()
            page?.back() == true -> Unit
            screen == Screen.HIKES -> show(Screen.MAP)
            else -> finish()
        }
    }

    /** From the notification of the recording. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(MAP, false) && page != null) show(Screen.MAP)
        sent(intent)?.let(::received)
    }

    // --- files with routes ---

    /** A file that another app opens in this one or shares with it. */
    private fun sent(intent: Intent): Uri? {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
            else -> null
        }
        // Nobody may send this app to its own files
        return uri?.takeIf { it.scheme == "content" }
    }

    private fun pick() {
        // Programs call GPX files by many types, so the phone shows all of them
        runCatching { opener.launch(arrayOf("*/*")) }.onFailure { tell(R.string.no_files) }
    }

    private fun tell(words: Int) {
        AlertDialog.Builder(this).setMessage(words).setPositiveButton(R.string.close, null).show()
    }

    private fun received(uri: Uri) {
        if (page == null) {
            waiting = uri
            return
        }
        waiting = null
        message(getString(R.string.gpx_reading))
        worker.execute {
            val read = runCatching {
                val name = runCatching { contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } }.getOrNull()
                contentResolver.openInputStream(uri)!!.use { Gpx.read(Limited(it, LONGEST), (name ?: "").removeSuffix(".gpx").ifEmpty { getString(R.string.track_name) }) }
            }.onFailure { android.util.Log.w("AhoyPeaks", "The file cannot be read", it) }
            main.post {
                if (isDestroyed) return@post
                message(null)
                val content = read.getOrNull() ?: return@post tell(R.string.gpx_broken)
                when (content.ways.size) {
                    0 -> tell(R.string.gpx_empty)
                    1 -> keep(content, content.ways[0])
                    else -> AlertDialog.Builder(this).setTitle(R.string.gpx_which)
                        .setItems(content.ways.map { "${it.name} · ${Words.distance(it.metres)}" }.toTypedArray()) { _, i -> keep(content, content.ways[i]) }
                        .setNegativeButton(R.string.cancel, null).show()
                }
            }
        }
    }

    private fun keep(content: Gpx.Content, way: Gpx.Way) = worker.execute {
        val track = runCatching { Track.of(maps.land, way, content.marks) }.onFailure { android.util.Log.w("AhoyPeaks", "The route cannot be used", it) }
        val kept = track.getOrNull()?.let { t -> runCatching { maps.tracks!!.add(t) }.getOrNull() }
        main.post {
            if (isDestroyed) return@post
            if (kept == null) return@post tell(if (track.isSuccess && track.getOrNull() == null) R.string.gpx_outside else R.string.gpx_broken)
            if (track.getOrNull()?.cut == true) Toast.makeText(this, R.string.gpx_part, Toast.LENGTH_LONG).show()
            follow(kept)
        }
    }

    private fun follow(track: Track) {
        search.close()
        paper.close()
        show(Screen.MAP)
        page?.open(track)
    }

    /** No route is this long; what is longer would only fill the memory. */
    private class Limited(from: InputStream, private var left: Long) : FilterInputStream(from) {
        private fun count(n: Int) = n.also { if (it > 0) left -= it; if (left < 0) throw IOException("the file is too long") }
        override fun read(): Int = super.read().also { if (it >= 0) count(1) }
        override fun read(b: ByteArray, off: Int, len: Int): Int = count(super.read(b, off, len))
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        page?.walk?.resume()
        compass.start()
        if (page != null) locate()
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
        // The next activity may be open already
        if (page != null) {
            if (packs.onChange === onPack) packs.onChange = {}
            if (weather.onChange === onWeather) weather.onChange = {}
        }
        page?.close()
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        arrange(newConfig)
        camera.turned(rotation())
    }

    // --- pages ---

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private var wide = false

    /** In a low window the panels stand beside the picture, not under it. */
    private fun arrange(config: Configuration) {
        wide = config.orientation == Configuration.ORIENTATION_LANDSCAPE && config.screenHeightDp < 600
        for (id in intArrayOf(R.id.map_panel, R.id.camera_panel, R.id.walk_panel, R.id.tabs)) findViewById<View>(id).updateLayoutParams<FrameLayout.LayoutParams> {
            width = if (wide) dp(SIDE) else FrameLayout.LayoutParams.MATCH_PARENT
            gravity = if (wide) Gravity.BOTTOM or Gravity.START else Gravity.BOTTOM
        }
        for (id in intArrayOf(R.id.map_panel, R.id.camera_panel)) findViewById<Sheet>(id).limit = if (wide) 1f else 0.62f
        pad()
    }

    /** Keeps everything away from the system bars and the panels above the tabs. */
    private fun pad() {
        val gap = dp(12)
        val tabs = findViewById<View>(R.id.tabs)
        val under = bars.bottom + if (tabs.isVisible) resources.getDimensionPixelSize(R.dimen.tabs) else 0
        tabs.setPadding(bars.left, 0, if (wide) 0 else bars.right, bars.bottom)
        for (id in intArrayOf(R.id.map_panel, R.id.camera_panel, R.id.walk_panel)) findViewById<View>(id).let {
            it.setPadding(bars.left + gap, gap / 2, if (wide) gap else bars.right + gap, (if (id == R.id.walk_panel) bars.bottom else under) + gap / 2)
        }
        findViewById<View>(R.id.hikes_page).setPadding(bars.left + gap, bars.top, bars.right + gap, under)
        findViewById<View>(R.id.map_clock).updateLayoutParams<FrameLayout.LayoutParams> { height = bars.top }
        sky.topInset = bars.top
        findViewById<SignsView>(R.id.walk_signs).topInset = bars.top
        findViewById<View>(R.id.map_top).updateLayoutParams<FrameLayout.LayoutParams> {
            updateMargins(left = if (wide) dp(SIDE) + gap else bars.left + gap, top = bars.top + gap / 2, right = bars.right + gap)
        }
        for (id in intArrayOf(R.id.camera_back, R.id.walk_close)) findViewById<View>(id).updateLayoutParams<FrameLayout.LayoutParams> {
            // Under the strip with the directions of the camera
            updateMargins(left = bars.left + gap / 2, top = bars.top + if (id == R.id.camera_back) dp(44) else gap / 2)
        }
        besideOrUnder()
    }

    /** Tells the map which part of it the panel covers, and keeps the button for the position above the panel. */
    private fun besideOrUnder() {
        val panel = findViewById<View>(R.id.map_panel)
        val map = findViewById<MapView>(R.id.map)
        map.bottomInset = if (wide) bars.bottom else panel.height
        map.leftInset = if (wide) panel.width else 0
        val button = findViewById<View>(R.id.map_me)
        val space = map.bottomInset + dp(10)
        val side = bars.right + dp(8)
        if ((button.layoutParams as FrameLayout.LayoutParams).let { it.bottomMargin != space || it.rightMargin != side }) button.post {
            button.updateLayoutParams<FrameLayout.LayoutParams> { updateMargins(right = side, bottom = space) }
        }
    }

    private fun show(next: Screen) {
        val map = page ?: return
        screen = next
        if (next != Screen.CAMERA) {
            align(false)
            showPlace(null)
            camera.stop()
            from = null
            askedAt = null
            sky.panorama = null
        }
        findViewById<View>(R.id.camera_page).isVisible = next == Screen.CAMERA
        hikesPage.show(next == Screen.HIKES)
        if (next == Screen.MAP) map.show() else map.hide()
        if (next == Screen.CAMERA) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        message(null)
        changed()
    }

    override fun changed() {
        val map = page ?: return
        // The clock of the phone is dark over the light map and white over everything else
        WindowCompat.getInsetsController(window, window.decorView).let {
            val light = screen == Screen.MAP && !map.walk.open && !search.open && !paper.open
            if (it.isAppearanceLightStatusBars != light) it.isAppearanceLightStatusBars = light
        }
        val live = screen == Screen.CAMERA && from == null && tapped == null && !sky.aligning
        val on = when (screen) {
            Screen.MAP -> map.tabs
            Screen.CAMERA -> from == null && !sky.aligning && RecordService.recorder == null
            Screen.HIKES -> true
        }
        val tabs = findViewById<View>(R.id.tabs)
        if (tabs.isVisible != on) {
            tabs.isVisible = on
            pad()
        }
        findViewById<View>(R.id.tab_map).isSelected = screen == Screen.MAP && map.state != MapPage.State.HIKE
        findViewById<View>(R.id.tab_camera).isSelected = screen == Screen.CAMERA
        findViewById<View>(R.id.tab_hikes).isSelected = screen == Screen.HIKES || screen == Screen.MAP && map.state == MapPage.State.HIKE
        if (screen != Screen.CAMERA) return
        findViewById<View>(R.id.camera_strip).isVisible = live && sky.panorama != null
        findViewById<View>(R.id.camera_align).isVisible = !drawn()
        findViewById<View>(R.id.camera_view).isVisible = from != null && tapped == null
        findViewById<View>(R.id.camera_turn).turn(if (live) map.next() else null)
        findViewById<Button>(R.id.camera_back).let {
            it.isVisible = from != null || RecordService.recorder != null && !sky.aligning
            it.setText(if (from != null) R.string.back else R.string.back_to_hike)
        }
        findViewById<View>(R.id.view_phone).isVisible = byFinger && heading.ready
        // Over the picture of the camera the few words need no panel
        val bare = live
        findViewById<View>(R.id.camera_panel).let {
            if (it.tag == bare) return@let
            it.tag = bare
            val (left, top, right, bottom) = listOf(it.paddingLeft, it.paddingTop, it.paddingRight, it.paddingBottom)
            it.setBackgroundResource(if (bare) 0 else R.drawable.panel_full)
            it.setPadding(left, top, right, bottom)
            it.isClickable = !bare
        }
    }

    // --- detailed maps and the weather ---

    private fun packed(range: Range?) {
        if (range != null) {
            maps.changed(range)
            page?.map?.anew()
            if (screen == Screen.CAMERA) askedAt?.let { ask(it.e, it.n) }
        }
        packsPage.refresh()
        page?.refresh()
    }

    private fun forecast() {
        weatherPage.refresh()
        page?.refresh()
    }

    override fun fetch(range: Range) {
        if (!Packs.paid(this)) return packs.download(range)
        AlertDialog.Builder(this).setTitle(R.string.paid_title).setMessage(getString(R.string.paid_text, getString(range.title), packs[range].megabytes))
            .setPositiveButton(R.string.download) { _, _ -> packs.download(range) }.setNegativeButton(R.string.not_now, null).show()
    }

    override fun offer(range: Range): Row? = packsPage.offer(range)

    override fun weather(range: Range): Row? = weatherPage.now(range) {
        weatherPage.show(range, null)
        changed()
    }

    override fun packs(leave: () -> Unit) = packsPage.show(leave)

    override fun weather(leave: () -> Unit) = weatherPage.show(page!!.map.middle.let { Range.at(land, it.e, it.n) }, leave)

    // --- the camera and the view from a place ---

    /** The position is found out while somebody looks at it. */
    private fun locate() {
        if (resumed && allowed(Manifest.permission.ACCESS_FINE_LOCATION)) position.start()
    }

    /** Privacy, warnings and the sources of the data, which their licences ask to name. */
    override fun about() {
        AlertDialog.Builder(this).setTitle(R.string.app_name)
            .setMessage(getString(R.string.about_text, packageManager.getPackageInfo(packageName, 0).versionName))
            .setPositiveButton(R.string.close, null)
            .setNegativeButton(R.string.about_privacy) { _, _ -> WeatherPage.browse(this, getString(R.string.privacy_link)) }.show()
    }

    private fun startCamera() {
        if (!camera.on && allowed(Manifest.permission.CAMERA)) camera.start { askedAt?.let { ask(it.e, it.n) } }
    }

    override fun camera() {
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
        from = null
        askedAt = null
        sky.panorama = null
        show(Screen.CAMERA)
        showPlace(null)
        locate()
        startCamera()
        position.fix?.let(::onFix)
        refresh()
    }

    /** Back to where the camera or the view was opened from: the map still shows the same place or route. */
    private fun closeCamera() = show(Screen.MAP)

    override fun look(place: Place) {
        show(Screen.CAMERA)
        from = place
        showPlace(null)
        pitch = 0.0
        byFinger = !heading.ready
        text(R.id.view_title, getString(R.string.view_title, place.name))
        sky.panorama = null
        ask(place.e, place.n)
    }

    private fun onFix(fix: Location) {
        if (!::maps.isInitialized) return
        page?.onFix(fix)
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        if (screen != Screen.CAMERA) return turnToGrid(at.e, at.n)
        if (from != null) return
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
        rough = land.mapped(e, n) && !packs.has(Range.at(land, e, n))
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
        if (drawn()) {
            // The finger takes over from the phone until the button gives the look back
            byFinger = true
            azimuth = Heading.wrap(azimuth - dx / f / cos(pitch.coerceIn(-1.2, 1.2)))
            pitch = (pitch + dy / f).coerceIn(-0.7, 0.7)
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

    private fun align(on: Boolean) {
        val was = sky.aligning
        sky.aligning = on
        heading.held = on
        if (was && !on) {
            heading.aligned = true
            prefs.edit().putFloat("lift", lift.toFloat()).putFloat("lens", camera.correction.toFloat()).apply()
        }
        findViewById<View>(R.id.aligning).isVisible = on
        if (on) showPlace(null)
        changed()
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
        val map = page ?: return
        if (screen == Screen.MAP) return map.refresh()
        if (screen != Screen.CAMERA) return
        val here = from
        val fix = position.fix
        sky.landscape = drawn()
        if (here != null) text(R.id.view_facts, getString(R.string.view_text, Words.metres(here.height)) + if (rough) "\n" + getString(R.string.rough_view) else "")
        else text(R.id.camera_hint, getString(if (rough) R.string.rough_view else R.string.tap_name))
        changed()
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
        val cycling = page?.bike
        if (cycling != null) return listOfNotNull(listOfNotNull(first, place).joinToString(" · "), cycling.near(at.e, at.n, 2000.0)?.let { (way, away) ->
            getString(R.string.cycle_route, way.title).let { if (away < maxOf(25f, fix.accuracy * 1.5f)) it else getString(R.string.cycle_away, Words.distance(away), way.title) }
        }).joinToString("\n")
        val trail = maps.network.nearest(at.e, at.n, 2000.0)?.let {
            val name = "${Words.color(maps.network.color(it.edge))}: ${maps.network.name(it.edge)}"
            if (it.away < maxOf(25f, fix.accuracy * 1.5f)) name else getString(R.string.trail_away, Words.distance(it.away), name)
        }
        return listOfNotNull(listOfNotNull(first, place).joinToString(" · "), trail).joinToString("\n")
    }

    override fun accuracy(): String = buildString {
        val fix = position.fix
        fun signed(v: Double) = Words.decimal("%+.1f°", Math.toDegrees(v))
        if (fix == null) appendLine(getString(R.string.accuracy_none)) else appendLine(getString(R.string.info_position, String.format(java.util.Locale.ROOT, "%.5f, %.5f", fix.latitude, fix.longitude), fix.altitude.roundToInt(), fix.accuracy.roundToInt()))
        val error = compass.error?.let { "±${it.roundToInt()}°" } ?: getString(R.string.info_unknown)
        appendLine(getString(R.string.info_compass, if (compass.poor) getString(R.string.info_poor, error) else error, signed(heading.correction), signed(lift)))
        val f = sky.focal()
        if (f > 0) appendLine(getString(R.string.info_view,
            Math.toDegrees(2 * kotlin.math.atan(maxOf(sky.width, sky.height) / 2 / f)).roundToInt(), Words.decimal("%.2f", camera.correction), took, sky.panorama?.seen?.size ?: 0))
        append('\n' + getString(R.string.sources))
    }

    private fun showPlace(s: Seen?) {
        tapped = s
        if (s == null) {
            card.isVisible = false
            return changed()
        }
        val p = s.place
        val facts = listOf(PlaceCard.facts(this, p), getString(R.string.place_away, Words.distance(s.distance), Words.side(atan2(s.east, s.north)))).joinToString(" · ")
        card.show(p, facts, maps.facts[p], listOf(
            PlaceCard.Act(R.string.show_on_map) {
                show(Screen.MAP)
                page?.show(p)
            },
            PlaceCard.Act(R.string.route_here) {
                show(Screen.MAP)
                page?.routeTo(p)
            },
        )) { showPlace(null) }
        changed()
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

    override fun search(hint: Int, goal: Place?, extra: List<Row>, then: (Place) -> Unit) {
        val at = position.fix?.takeIf { page?.covered == true }?.let { Utm.fromDegrees(it.latitude, it.longitude) }
        val near = goal?.let { Utm.Point(it.e, it.n) } ?: at ?: page!!.map.middle
        search.show(hint, near, at != null && goal == null, goal != null, page?.resort, page?.bike, extra, then)
    }

    override fun hikes() = show(Screen.HIKES)

    override fun switched() {
        page?.switched()
    }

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
        }.onFailure { android.util.Log.w("AhoyPeaks", "The hike cannot be written", it) }
        main.post { Toast.makeText(this, if (done.isSuccess) R.string.exported else R.string.not_exported, Toast.LENGTH_LONG).show() }
    }

    // --- dialogs ---

    override fun chooseNames() {
        val all = Kind.entries
        val on = BooleanArray(all.size) { all[it] in sky.kinds }
        AlertDialog.Builder(this).setTitle(R.string.names_which)
            .setMultiChoiceItems(R.array.kinds, on) { _, i, checked ->
                on[i] = checked
                sky.kinds = all.filterIndexed { k, _ -> on[k] }.toSet()
                prefs.edit().putBoolean("show_${all[i].key}", checked).apply()
            }
            .setPositiveButton(R.string.ready, null).show()
    }

    private fun click(id: Int, action: () -> Unit) = findViewById<View>(id).setOnClickListener { action() }

    private fun text(id: Int, text: String) {
        findViewById<TextView>(id).let { if (it.text.toString() != text) it.text = text }
    }

    private fun allowed(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    companion object {
        /** An intent with this opens the map. */
        const val MAP = "map"
        private const val LONGEST = 40_000_000L // bytes of a file
        private const val SIDE = 430 // dp of a panel beside the picture
    }
}
