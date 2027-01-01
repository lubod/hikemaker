package io.github.lubod.hikemaker

import android.Manifest
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.hardware.GeomagneticField
import android.location.Location
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.Editable
import android.text.TextWatcher
import android.view.View
import android.view.WindowManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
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
import java.util.concurrent.Executors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot

class MainActivity : ComponentActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences("hikemaker", MODE_PRIVATE) }

    private lateinit var sky: SkyView
    private lateinit var camera: Camera
    private lateinit var compass: Compass
    private lateinit var position: Position
    private val heading = Heading()

    // Made by the worker
    private lateinit var land: Land
    private var places: List<Place> = emptyList()
    private var trails: List<Trail> = emptyList()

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
    private var whereFor: Pair<Location, Panorama?>? = null
    private var whereText = ""
    private var resumed = false

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION)) goLive() else refused()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))
        setContentView(R.layout.main)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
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
        click(R.id.align) { if (drawn()) toggleFinger() else align(true) }
        click(R.id.align_done) { align(false) }
        click(R.id.align_reset) { resetAlignment() }
        click(R.id.names) { chooseNames() }
        click(R.id.from) { if (from == null) choosePlace() else backToLive() }
        click(R.id.info) { findViewById<View>(R.id.details).let { it.isVisible = !it.isVisible } }
        click(R.id.card_close) { showPlace(null) }
        click(R.id.card_look) { tapped?.let { lookFrom(it.place) } }

        val panel = findViewById<View>(R.id.panel)
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root)) { _, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val gap = (12 * resources.displayMetrics.density).toInt()
            sky.topInset = bars.top
            panel.setPadding(bars.left + gap, gap / 2, bars.right + gap, bars.bottom + gap / 2)
            findViewById<View>(R.id.start).setPadding(bars.left + 2 * gap, bars.top + 2 * gap, bars.right + 2 * gap, bars.bottom + 2 * gap)
            insets
        }
        panel.addOnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ -> sky.bottomInset = bottom - top }
        arrange(resources.configuration)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = when {
                findViewById<View>(R.id.aligning).isVisible -> align(false)
                tapped != null -> showPlace(null)
                from != null -> backToLive()
                else -> finish()
            }
        })

        message(getString(R.string.loading))
        worker.execute {
            land = Land({ assets.open("land/$it").use { f -> f.readBytes() } })
            places = Place.read(assets.open("places.tsv").use { it.readBytes() }.toString(Charsets.UTF_8))
            trails = land.areas.flatMap { it.trails }
            main.post { if (!isDestroyed) loaded() }
        }
    }

    private fun loaded() {
        message(null)
        if (allowed(Manifest.permission.ACCESS_FINE_LOCATION) && prefs.getBoolean("live", false)) goLive() else welcome(true)
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        compass.start()
        if (live) position.start()
        main.post(tick)
    }

    override fun onPause() {
        resumed = false
        compass.stop()
        position.stop()
        main.removeCallbacks(tick)
        super.onPause()
    }

    override fun onDestroy() {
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
    }

    // --- where the user looks from ---

    private fun welcome(show: Boolean) {
        findViewById<View>(R.id.start).isVisible = show
        findViewById<View>(R.id.panel).isVisible = !show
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
            if (resumed) position.start()
        }
        if (!camera.on && allowed(Manifest.permission.CAMERA)) camera.start { askedAt?.let { ask(it.e, it.n) } }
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
        if (from != null || !live || !::land.isInitialized) return
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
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
        val (lat, lon) = Utm.toDegrees(e, n)
        val field = GeomagneticField(lat.toFloat(), lon.toFloat(), 1200f, System.currentTimeMillis())
        heading.toGrid = Math.toRadians(field.declination.toDouble()) - Utm.convergence(lat, lon)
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

    private fun refresh() {
        if (!::land.isInitialized || findViewById<View>(R.id.start).isVisible) return
        val here = from
        val fix = position.fix
        sky.landscape = drawn()
        text(R.id.where, if (here != null) getString(R.string.looking_from, here.name, Words.metres(here.height)) else if (fix == null) "" else where(fix))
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

    private fun where(fix: Location): String {
        if (whereFor?.first !== fix || whereFor?.second !== sky.panorama) {
            whereFor = fix to sky.panorama
            whereText = whereAmI(fix)
        }
        return whereText
    }

    private fun whereAmI(fix: Location): String {
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        if (!land.covers(at.e, at.n)) return getString(R.string.position, Words.metres(fix.altitude.toInt()), fix.accuracy.toInt())
        val height = sky.panorama?.ground ?: fix.altitude
        val first = getString(R.string.position, Words.metres(height.toInt()), fix.accuracy.toInt())
        val near = places.filter { it.kind != Kind.PEAK || it.alone > 150 }.minByOrNull { hypot(it.e - at.e, it.n - at.n) }
        val place = near?.let { it to hypot(it.e - at.e, it.n - at.n) }?.takeIf { it.second < 3000 }
            ?.let { (p, d) -> if (d < 40) p.name else "${p.name} ${Words.distance(d)}" }
        val trail = Trail.nearest(trails, at.e, at.n, 2000.0)?.let { (t, d) ->
            val name = "${Words.color(t.color)}: ${t.name}"
            if (d < maxOf(25f, fix.accuracy * 1.5f)) name else getString(R.string.trail_away, Words.distance(d), name)
        }
        return listOfNotNull(listOfNotNull(first, place).joinToString(" · "), trail).joinToString("\n")
    }

    private fun details(fix: Location?): String = buildString {
        fun signed(v: Double) = String.format(java.util.Locale.ROOT, "%+.1f°", Math.toDegrees(v)).replace('.', ',')
        if (fix != null) appendLine(String.format(java.util.Locale.ROOT, "%.5f, %.5f · GPS výška %.0f m · ±%.0f m", fix.latitude, fix.longitude, fix.altitude, fix.accuracy))
        appendLine("Kompas: " + (compass.error?.let { "±%.0f°".format(it) } ?: "presnosť neudáva") + (if (compass.poor) ", slabý" else "") +
            " · oprava ${signed(heading.correction)}, sklon ${signed(lift)}")
        val f = sky.focal()
        if (f > 0) appendLine("Záber %.0f° · mierka %.2f · výhľad za %d ms · %d miest".format(
            Math.toDegrees(2 * kotlin.math.atan(maxOf(sky.width, sky.height) / 2 / f)), camera.correction, took, sky.panorama?.seen?.size ?: 0))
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
        text(R.id.card_facts, if (s.place.note.isEmpty()) facts else "${s.place.note}\n$facts")
    }

    private fun message(text: String?) {
        findViewById<TextView>(R.id.message).let {
            it.isVisible = text != null
            if (text != null && it.text.toString() != text) it.text = text
        }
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
        if (!::land.isInitialized) return
        val good = places.filter { land.mapped(it.e, it.n) && (it.kind != Kind.PEAK || it.alone > 300) }
            .sortedByDescending { (if (it.note.isEmpty()) 0 else 4000) + (if (it.kind == Kind.PEAK) it.height else 1500) }
        val body = layoutInflater.inflate(R.layout.places, null)
        val adapter = object : ArrayAdapter<String>(this, android.R.layout.simple_list_item_1) {}
        var found = good
        fun fill(text: String) {
            val wanted = Place.plain(text.trim())
            found = good.filter { wanted in it.plain }.sortedByDescending { it.plain.startsWith(wanted) }.take(200)
            adapter.clear()
            adapter.addAll(found.map { "${it.kind.symbol}  ${it.name}, ${Words.metres(it.height)}" })
        }
        fill("")
        val dialog = AlertDialog.Builder(this).setTitle(R.string.look_from).setView(body).setNegativeButton(R.string.close, null).create()
        body.findViewById<ListView>(R.id.list).apply {
            this.adapter = adapter
            setOnItemClickListener { _, _, i, _ ->
                dialog.dismiss()
                lookFrom(found[i])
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
}
