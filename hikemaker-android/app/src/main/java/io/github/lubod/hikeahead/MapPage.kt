package io.github.lubod.hikeahead

import android.app.AlertDialog
import android.content.SharedPreferences
import android.location.Location
import android.os.Handler
import android.os.Looper
import android.view.View
import android.text.format.DateFormat
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.core.content.edit
import androidx.core.view.doOnPreDraw
import androidx.core.view.isInvisible
import androidx.core.view.isVisible
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.hypot
import kotlin.math.min

/** The page with the map: choice of places, the route with its profile and the recording of a hike. */
class MapPage(private val activity: ComponentActivity, private val maps: Maps, private val prefs: SharedPreferences, private val host: Host) {
    interface Host {
        /** The last position, null when it is not known. */
        val fix: Location?
        fun where(fix: Location): String
        /** What stands in the way of knowing the position. */
        fun trouble(): String?
        /** Asks for the position when it is not allowed yet, for the recording also for notifications. */
        fun locate(recording: Boolean, then: () -> Unit)
        fun look(place: Place)
        fun camera()
        fun pick(title: Int, places: List<Place>, then: (Place) -> Unit)
        fun export(hike: Hikes.Saved)
        fun batterySettings()
        fun voiceSettings()
    }

    private val page: View = activity.findViewById(R.id.map_page)
    val map: MapView = activity.findViewById(R.id.map)
    private val profile: ProfileView = activity.findViewById(R.id.profile)
    private val buttons = listOf(R.id.map_first, R.id.map_second, R.id.map_third, R.id.map_fourth).map { activity.findViewById<Button>(it) }
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val hikes = RecordService.hikes(activity)

    val open: Boolean get() = page.isVisible || walk.open

    private var me: MapView.Me? = null
    /** Whether the phone is on our maps. */
    val covered: Boolean get() = me != null
    private var located = false
    private var chosen: Place? = null
    private var note: String? = null // an answer to the last button
    private var trouble: String? = null // the note about the position, until there is one on the maps
    /** Where the next route begins; null is where the phone is. */
    private var start: Place? = null
    /** The chosen route and how far the phone is on it. */
    private var guide: Guide? = null
    private val plan get() = guide?.plan
    private val route get() = plan?.route
    private var routeFacts = ""
    /** Whether the recording leads along the route. */
    private val leading get() = RecordService.guide != null
    private var asked = 0
    private var viewed: Hikes.Saved? = null
    private var viewedLine: Line? = null
    private var recorded: Line? = null
    private val onRecord: () -> Unit = ::recordedMore
    /** The 3D walk over the map. */
    val walk = WalkPage(activity, maps) {
        page.isVisible = true
        refresh()
    }

    init {
        map.maps = maps
        map.onPlace = ::choose
        map.onPoint = { e, n -> if (maps.land.covers(e, n)) choose(point(e, n)) }
        profile.onPoint = {
            map.pointer = it
            refresh()
        }
        click(R.id.map_in) { map.zoom(2.0) }
        click(R.id.map_out) { map.zoom(0.5) }
        click(R.id.map_me) {
            // The second press turns the map by the direction of walking, the next one back
            if (map.following && me != null) turnMap(!map.ahead)
            host.locate(false, ::follow)
        }
        click(R.id.map_camera) { host.camera() }
        click(R.id.map_walk) { walk() }
        click(R.id.walk_look) { host.camera() }
        click(R.id.map_search) { search() }
        click(R.id.map_record) { if (RecordService.recorder == null) record() else askToEnd() }
        click(R.id.map_hikes) { chooseHike() }
        click(R.id.map_story) { chosen?.let { p -> maps.facts[p]?.let { Facts.show(activity, p, it) } } }
        if (prefs.contains("map_mpp")) {
            map.centre(prefs.getFloat("map_e", 0f) + Network.EAST, prefs.getFloat("map_n", 0f) + Network.NORTH, prefs.getFloat("map_mpp", 100f).toDouble())
        } else {
            map.centre(START_E, START_N, 660 / density())
        }
        map.ahead = prefs.getBoolean("map_ahead", false)
        RecordService.onChange = onRecord
        recordedMore()
        if (guide == null) restore()
    }

    fun show(place: Place? = null) {
        page.isVisible = true
        if (place != null) {
            choose(place)
            val scale = min(map.mpp, NEAR / density())
            map.show(place.e, place.n, scale)
            map.post { if (chosen == place) map.show(place.e, place.n, scale) } // the panel has its new height
        } else if (chosen == null && viewed == null && route == null) {
            follow()
        }
        host.fix?.let(::onFix)
        refresh()
        if (RecordService.recorder == null && hikes.current.exists()) askAboutInterrupted()
    }

    fun hide() {
        walk.close()
        page.isVisible = false
    }

    /** Keeps what has to be there the next time. */
    fun save() = prefs.edit {
        putFloat("map_e", (map.e - Network.EAST).toFloat())
        putFloat("map_n", (map.n - Network.NORTH).toFloat())
        putFloat("map_mpp", map.mpp.toFloat())
    }

    fun close() {
        // The next page may be open already
        if (RecordService.onChange === onRecord) RecordService.onChange = null
        worker.shutdownNow()
        walk.close()
        map.close()
    }

    /** Returns whether there was something to close on the page. */
    fun back(): Boolean {
        when {
            walk.open -> walk.close()
            chosen != null -> choose(null)
            viewed != null -> view(null, null)
            else -> return false
        }
        return true
    }

    // --- position ---

    private val steps = Steps()

    fun onFix(fix: Location) {
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        val first = me == null
        me = if (maps.land.covers(at.e, at.n)) MapView.Me(at.e, at.n, fix.accuracy.toDouble()) else null
        if (first && me != null && map.following) map.centre(at.e, at.n, min(map.mpp, NEAR / density()))
        map.me = me
        if (!located) {
            located = true
            if (route == null || chosen != null) { if (me == null) warn() else note = null }
        }
        if (me != null && trouble != null) {
            if (note == trouble) note = null
            trouble = null
        }
        // While walking the satellites know the direction better than the compass, but not every phone tells it
        val walked = steps.move(at.e, at.n, fix.accuracy.toDouble(), fix.time)
        map.course = if (fix.hasBearing() && fix.hasSpeed() && fix.speed > 0.8) Math.toRadians(fix.bearing.toDouble()) - Utm.convergence(fix.latitude, fix.longitude) else walked
        if (!leading) guide?.move(at.e, at.n, fix.accuracy.toDouble(), fix.time) // otherwise the service does it
        walk.onFix(me, map.course)
        if (open) refresh()
    }

    // --- 3D walk ---

    /** Through the chosen place, the shown hike, the route or what is in the middle of the map. */
    private fun walk() {
        val place = chosen
        val hike = viewed
        val p = plan
        val here = me
        when {
            place != null -> walk.start(place.name, null, null, place.e, place.n, false)
            hike != null && viewedLine != null -> walk.start(hike.name, viewedLine, null, 0.0, 0.0, false)
            // While navigating it shows where the phone is
            p != null -> walk.start("${p.from.name} – ${p.goals.last().name}", p.route, guide, 0.0, 0.0, leading && here != null, map.azimuth ?: 0.0)
            here != null && map.following -> walk.start(activity.getString(R.string.my_place), recorded, null, here.e, here.n, true, map.azimuth ?: 0.0)
            maps.land.covers(map.e, map.n) -> walk.start("", null, null, map.e, map.n, false)
            else -> return say(R.string.walk_outside)
        }
        page.isInvisible = true
    }

    private fun follow() {
        map.following = true
        val at = me
        if (at != null) map.centre(at.e, at.n, min(map.mpp, NEAR / density())) else warn()
        refresh()
    }

    private fun warn() {
        trouble = host.trouble()
        note = trouble
    }

    private fun onRoute() = guide?.let { it.done != null && !it.astray } ?: false

    private fun turnMap(on: Boolean) {
        map.ahead = on
        prefs.edit { putBoolean("map_ahead", on) }
    }

    /** What is left of the route, for the view with the camera. */
    fun left(): String? {
        val led = guide ?: return null
        val way = led.plan.route
        val at = led.done ?: return null
        if (leading) return RecordService.way(activity, led)
        if (led.astray) return activity.getString(R.string.route_off, Words.distance(led.away))
        if (way.length - at < AT_END) return activity.getString(R.string.route_reached)
        return activity.getString(R.string.route_left_short, led.plan.goals.last().name, Words.distance(way.length - at), Words.time(way.minutes(at)))
    }

    // --- places ---

    private fun point(e: Double, n: Double) =
        Place(Kind.START, activity.getString(R.string.point), e, n, (maps.network.nearest(e, n, 15.0)?.h ?: maps.relief.height(e, n)).let { if (it.isNaN()) 0.0 else it }, null, 0.0, POINT)

    private fun choose(place: Place?) {
        chosen = place
        map.chosen = place
        note = null
        refresh()
    }

    private fun search() {
        val all = maps.places.filter { maps.land.mapped(it.e, it.n) && (it.kind != Kind.PEAK || it.alone > 150) }
        host.pick(R.string.search, all + maps.posts) { show(it) }
    }

    /** Places nearby that have something to tell. */
    private fun around() {
        val here = me?.takeIf { map.following }?.let { Utm.Point(it.e, it.n) } ?: Utm.Point(map.e, map.n)
        val found = maps.places.filter { (it.kind != Kind.PEAK || it.alone > 150) && maps.facts.has(it) }.map { it to hypot(it.e - here.e, it.n - here.n) }
            .filter { it.second < 15_000 }.sortedBy { it.second }.take(40)
        if (found.isEmpty()) return say(R.string.nothing_around)
        AlertDialog.Builder(activity).setTitle(R.string.around)
            .setItems(found.map { (p, far) -> "${p.kind.symbol}  ${p.name}" + if (far < 40) "" else ", ${Words.distance(far)} ${Words.side(kotlin.math.atan2(p.e - here.e, p.n - here.n))}" }.toTypedArray()) { _, i -> show(found[i].first) }
            .setNegativeButton(R.string.close, null).show()
    }

    private fun describe(p: Place): String {
        val facts = ArrayList<String>()
        if (p.height > 0) facts.add(activity.getString(R.string.above_sea, Words.metres(p.height)))
        me?.let { facts.add("${Words.distance(hypot(p.e - it.e, p.n - it.n))} ${Words.side(kotlin.math.atan2(p.e - it.e, p.n - it.n))}") }
        if (p.note == POINT) maps.near(p.e, p.n, 3000.0)?.let { (q, d) -> facts.add("${q.name} ${Words.distance(d)}") }
        val trail = maps.network.nearest(p.e, p.n, 40.0)?.let { "${Words.color(maps.network.color(it.edge))}: ${maps.network.name(it.edge)}" }
        return listOfNotNull(p.note.takeIf { it.isNotEmpty() && it != POINT }?.let(Words.tongue::note), facts.joinToString(" · "), trail).filter { it.isNotEmpty() }.joinToString("\n")
    }

    // --- route ---

    private fun here(): Place? = me?.let { Place(Kind.START, activity.getString(R.string.my_place), it.e, it.n, 0.0, null, 0.0, POINT) }

    private fun routeTo(place: Place, further: Boolean) {
        val from = if (further) plan?.from else if (onRoute()) here() else start ?: here()
        if (from == null) {
            note = activity.getString(R.string.no_start)
            return refresh()
        }
        if (!further && from !== start) start = null
        plan(from, if (further) plan!!.goals + place else listOf(place))
    }

    private fun startAt(place: Place) {
        start = place
        choose(null)
        plan?.let { plan(place, it.goals) }
    }

    private fun plan(from: Place, to: List<Place>, look: Boolean = true) {
        val number = ++asked
        note = activity.getString(R.string.route_counting)
        refresh()
        worker.execute {
            val made = Plan.make(maps, from, to, today())
            main.post {
                if (number != asked) return@post
                if (made == null) {
                    note = activity.getString(R.string.no_route)
                    return@post refresh()
                }
                val new = Guide(made)
                setGuide(new)
                if (viewed != null) view(null, null)
                choose(null)
                keepRoute()
                prefs.edit { putBoolean("planned", true) }
                if (leading) RecordService.lead(activity, new)
                host.fix?.let(::onFix)
                if (look && !leading) fit(made.route)
            }
        }
    }

    /** Shows the whole line as soon as the panel under the map has its new height. */
    private fun fit(line: Line) {
        map.following = false
        map.doOnPreDraw { map.fit(line) }
        map.invalidate()
    }

    private fun setGuide(new: Guide?) {
        guide = new
        val r = new?.plan?.route
        val around = new?.plan?.around ?: 0.0
        map.route = r
        routeFacts = if (r == null) "" else {
            val (up, down) = r.climb()
            val kinds = activity.resources.getStringArray(R.array.aids)
            listOfNotNull(
                activity.getString(R.string.route_facts, Words.distance(r.length), Words.time(r.minutes()), Words.climb(up, down)),
                r.aids.sorted().takeIf { it.isNotEmpty() }?.let { a -> activity.getString(R.string.route_aids, a.joinToString(", ") { kinds[it - 1] }) },
                closures(r),
                if (around >= 5) activity.getString(R.string.route_around, Words.time(around)) else null,
                if (r.before > 50) activity.getString(R.string.route_before, Words.distance(r.before)) else null,
                if (r.after > 50) activity.getString(R.string.route_after, Words.distance(r.after)) else null,
            ).joinToString("\n")
        }
    }

    /** What the map knows about closed trails, or a reminder when it knows nothing about a route high in the mountains. */
    private fun closures(r: Route): String? {
        val day = today()
        val (now, later) = r.closed.entries.filter { it.value > 30 }.sortedByDescending { it.value }.partition { it.key.holds(day) }
        return when {
            now.any { it.key.from == 101 && it.key.to == 1231 } -> activity.getString(R.string.route_closed_always, Words.distance(now.sumOf { it.value }))
            now.isNotEmpty() -> activity.getString(R.string.route_closed, Words.distance(now.sumOf { it.value }), Words.tongue.day(now[0].key.to))
            later.isNotEmpty() -> activity.getString(R.string.route_closes, Words.tongue.day(later[0].key.from), Words.tongue.day(later[0].key.to), Words.distance(later.sumOf { it.value }))
            r.high > HIGH && (day >= 1101 || day <= 531) -> activity.getString(R.string.route_winter)
            else -> null
        }
    }

    private fun turnBack() {
        val old = plan ?: return
        val from = old.goals.last()
        start = from
        plan(from, old.goals.dropLast(1).asReversed() + old.from)
    }

    /** Takes the walked goals away and leads to the others from where the phone is. */
    private fun again() {
        val from = here() ?: return
        val old = guide ?: return
        start = null
        plan(from, old.plan.goals.filterIndexed { i, _ -> old.plan.ends[i] > (old.done ?: 0.0) + AT_END }.ifEmpty { listOf(old.plan.goals.last()) })
    }

    private fun cancelRoute() {
        asked++
        start = null
        setGuide(null)
        keepRoute()
        note = null
        refresh()
    }

    private fun keepRoute() = prefs.edit {
        val p = plan
        if (p == null) remove(ROUTE) else {
            putString(ROUTE, Plan.write(p.from, p.goals))
            putBoolean("route_start", start != null)
        }
    }

    private fun restore() {
        val saved = prefs.getString(ROUTE, null)?.let(Plan::read) ?: return
        if (prefs.getBoolean("route_start", false)) start = saved[0]
        plan(saved[0], saved.drop(1), false)
    }

    // --- navigation ---

    /** Leads along the route by voice and by trembling, also with the screen off; the hike is recorded on the way. */
    private fun navigate() = ready {
        val p = plan ?: return@ready
        val new = Guide(p)
        guide = new
        RecordService.lead(activity, new)
        if (!prefs.contains("map_ahead")) turnMap(true)
        begin()
        me?.let { map.centre(it.e, it.n, min(map.mpp, WALKING / density())) }
        host.fix?.let(::onFix)
    }

    private fun stopLeading() {
        RecordService.lead(activity, null)
        refresh()
    }

    private fun aloud() = prefs.getBoolean(RecordService.ALOUD, true)

    private fun switchVoice() {
        prefs.edit { putBoolean(RecordService.ALOUD, !aloud()) }
        refresh()
    }

    /** Once, when the navigation has found out that the phone does not speak the language of the app. */
    private fun tellAboutVoice() {
        if (!leading || Voice.missing != true || !open || prefs.getBoolean("voice_told", false)) return
        prefs.edit { putBoolean("voice_told", true) }
        AlertDialog.Builder(activity).setTitle(R.string.navigate).setMessage(R.string.voice_missing)
            .setPositiveButton(R.string.settings) { _, _ -> host.voiceSettings() }.setNegativeButton(R.string.close, null).show()
    }

    private fun itinerary() {
        val p = plan ?: return
        val way = p.route
        val all = p.stops
        val rows = all.map {
            val far = Words.distance(it.at)
            String.format(Locale.ROOT, "%d:%02d", it.minutes.toInt() / 60, it.minutes.toInt() % 60) + "   ${it.name}, ${Words.metres(it.height)}\n" +
                if (it === all.last()) far else activity.getString(R.string.stop_next, far, Words.color(p.colorAfter(it.at + 40)))
        }
        AlertDialog.Builder(activity).setTitle(R.string.plan).setItems(rows.toTypedArray()) { _, i ->
            val s = way.spot(all[i].at)
            map.following = false
            map.centre(s.e, s.n, min(map.mpp, NEAR / density()))
        }.setNegativeButton(R.string.close, null).show()
    }

    // --- recording ---

    private fun recordedMore() {
        val steps = RecordService.recorder?.steps() ?: emptyList()
        recorded = if (steps.size < 2) null else Hikes.line(steps)
        map.track = viewedLine ?: recorded
        // The service may have found the route again by itself
        RecordService.guide?.let {
            if (it === guide) return@let
            setGuide(it)
            walk.lead(it)
        }
        if (open) refresh()
        tellAboutVoice()
    }

    private fun record() = ready(::begin)

    /** Everything that a recording needs is allowed and known, then it may begin. */
    private fun ready(then: () -> Unit) {
        if (RecordService.recorder != null) return then()
        if (hikes.current.exists()) return askAboutInterrupted(then)
        host.locate(true) {
            if (!prefs.getBoolean("battery_told", false)) {
                prefs.edit { putBoolean("battery_told", true) }
                AlertDialog.Builder(activity).setTitle(R.string.recording).setMessage(R.string.battery)
                    .setPositiveButton(R.string.settings) { _, _ -> host.batterySettings() }.setNegativeButton(R.string.close, null).show()
            }
            then()
        }
    }

    private fun begin() {
        view(null, null)
        if (RecordService.recorder == null) RecordService.start(activity)
        follow()
    }

    private fun askToEnd() {
        AlertDialog.Builder(activity).setMessage(R.string.end_question)
            .setPositiveButton(R.string.record_end) { _, _ -> RecordService.stop(activity, ::finish) }
            .setNegativeButton(R.string.go_on, null).show()
    }

    private fun askAboutInterrupted(then: () -> Unit = ::begin) {
        AlertDialog.Builder(activity).setMessage(R.string.interrupted)
            .setPositiveButton(R.string.go_on) { _, _ -> host.locate(true, then) }
            .setNegativeButton(R.string.save) { _, _ ->
                RecordService.lead(activity, null)
                finish()
            }.show()
    }

    /** Puts the recorded points together and shows the hike. */
    private fun finish() {
        worker.execute {
            val saved = runCatching { hikes.finish { Hikes.title(maps, it) ?: activity.getString(R.string.hike) } }
            main.post {
                recordedMore()
                saved.onFailure { android.util.Log.e("HikeAhead", "The hike stays in the unfinished file", it) }
                val hike = saved.getOrNull()
                if (hike == null) say(if (saved.isFailure) R.string.not_exported else R.string.nothing_recorded) else load(hike)
            }
        }
    }

    private fun chooseHike() {
        val all = hikes.all()
        if (all.isEmpty()) return say(R.string.no_hikes)
        AlertDialog.Builder(activity).setTitle(R.string.my_hikes)
            .setItems(all.map { "${date().format(Date(it.start))}   ${it.name}, ${Words.distance(it.metres)}" }.toTypedArray()) { _, i -> load(all[i]) }
            .setNegativeButton(R.string.close, null).show()
    }

    private fun load(hike: Hikes.Saved) = worker.execute {
        val line = Hikes.line(hikes.steps(hike.file))
        main.post { view(hike, line) }
    }

    private fun view(hike: Hikes.Saved?, line: Line?) {
        viewed = hike
        viewedLine = line
        chosen = null
        map.chosen = null
        note = null
        map.track = line ?: recorded
        refresh()
        if (line != null) fit(line)
    }

    private fun askToDelete(hike: Hikes.Saved) {
        AlertDialog.Builder(activity).setMessage(activity.getString(R.string.delete_question, hike.name))
            .setPositiveButton(R.string.delete) { _, _ ->
                hike.file.delete()
                view(null, null)
            }.setNegativeButton(R.string.close, null).show()
    }

    // --- panel ---

    fun refresh() {
        if (!open) return
        val place = chosen
        val hike = viewed
        val way = route
        when {
            place != null -> {
                text(R.id.map_title, if (place.kind == Kind.START) place.name else "${place.kind.symbol} ${place.name}")
                text(R.id.map_facts, note ?: describe(place))
                profile(null)
                actions(
                    R.string.route_here to { routeTo(place, false) },
                    if (way != null) R.string.route_on to { routeTo(place, true) } else null,
                    R.string.route_from to { startAt(place) },
                    if (maps.land.mapped(place.e, place.n)) R.string.view_from to { host.look(place) } else null,
                )
            }
            hike != null -> {
                text(R.id.map_title, hike.name)
                text(R.id.map_facts, pointed() ?: activity.getString(
                    R.string.hike_facts, date().format(Date(hike.start)), Words.distance(hike.metres), Words.time(hike.seconds / 60.0), Words.time(hike.moving / 60.0), Words.climb(hike.up, hike.down)))
                profile(viewedLine)
                actions(R.string.export to { host.export(hike) }, R.string.delete to { askToDelete(hike) }, R.string.close to { view(null, null) })
            }
            way != null -> {
                val led = guide!!
                text(R.id.map_title, if (leading) RecordService.way(activity, led) else "${led.plan.from.name} – ${led.plan.goals.last().name}")
                text(R.id.map_facts, pointed() ?: note ?: progress(led))
                profile(way, led.done)
                val lost = (led.done != null || leading) && !onRoute() && me != null
                if (leading) actions(
                    R.string.plan to ::itinerary,
                    if (lost) R.string.from_here to ::again else null,
                    (if (aloud()) R.string.voice_off else R.string.voice_on) to ::switchVoice,
                    R.string.stop to ::stopLeading,
                ) else actions(
                    R.string.navigate to ::navigate,
                    R.string.plan to ::itinerary,
                    if (lost) R.string.from_here to ::again else R.string.turn_back to ::turnBack,
                    R.string.cancel to ::cancelRoute,
                )
            }
            else -> {
                text(R.id.map_title, start?.let { activity.getString(R.string.start_chosen, it.name) } ?: "")
                text(R.id.map_facts, pointed() ?: note ?: listOfNotNull(
                    host.fix?.takeIf { me != null }?.let(host::where),
                    activity.getString(R.string.map_hint).takeIf { me == null || !prefs.getBoolean("planned", false) }, // until the first route
                ).joinToString("\n"))
                profile(recorded)
                actions(R.string.around to ::around, if (start != null) R.string.cancel to ::cancelRoute else null)
            }
        }
        val story = place?.takeIf { note == null }?.let { maps.facts[it] }
        activity.findViewById<View>(R.id.map_story).isVisible = story != null
        text(R.id.map_story_text, story?.brief(activity) ?: "")
        val now = RecordService.recorder?.sums()
        text(R.id.map_recording, if (now == null) "" else if (now.points < 2) activity.getString(R.string.recording_waits, host.trouble() ?: "") else activity.getString(R.string.recording_sums, Words.sums(now)))
        text(R.id.map_record, activity.getString(if (now == null) R.string.record else R.string.record_end))
        map.lead = guide?.takeIf { way != null && it.astray && (leading || it.done != null) && me != null && it.away < 20_000 }?.nearest
        map.turn = guide?.takeIf { leading && !it.astray }?.next()?.first?.let { way?.spot(it.at) }
        text(R.id.map_me, if (map.following && map.ahead) "▲" else "◎")
        activity.findViewById<Button>(R.id.map_me).setTextColor(activity.getColor(if (map.following) R.color.gold else R.color.pale))
    }

    private fun progress(led: Guide): String {
        val way = led.plan.route
        val at = led.done ?: return routeFacts
        if (led.astray) return if (leading) routeFacts else activity.getString(R.string.route_off, Words.distance(led.away)) + "\n" + routeFacts
        if (way.length - at < AT_END) return activity.getString(R.string.route_reached) + "\n" + routeFacts
        if (at < 30 && !leading) return routeFacts
        val (up, down) = way.climb(at)
        val minutes = way.minutes(at)
        val arrival = DateFormat.getTimeFormat(activity).format(Date(System.currentTimeMillis() + (minutes * 60_000).toLong()))
        val whole = activity.getString(R.string.route_arrival, activity.getString(R.string.route_left, Words.distance(way.length - at), Words.time(minutes), Words.climb(up, down)), arrival)
        val next = led.plan.stops.firstOrNull { it.at > at + AT_END } ?: return whole
        return whole + "\n" + activity.getString(R.string.route_next, next.name, Words.distance(next.at - at), Words.time(next.minutes - way.timeAt(at)), Words.color(led.plan.colorAfter(at + 40)))
    }

    /** What the finger on the profile points at. */
    private fun pointed(): String? = profile.pointed?.let { p ->
        val at = activity.getString(R.string.profile_point, activity.getString(R.string.above_sea, Words.metres(p.h.toInt())), Words.distance(p.at))
        (profile.line as? Route)?.let { "$at · ${Words.time(it.timeAt(p.at))}" } ?: at
    }

    private fun profile(line: Line?, walked: Double? = null) {
        profile.isVisible = line != null
        if (profile.line !== line) map.pointer = null
        profile.line = line
        profile.done = walked
    }

    private fun actions(vararg all: Pair<Int, () -> Unit>?) {
        activity.findViewById<View>(R.id.map_actions).isVisible = all.isNotEmpty()
        val shown = all.filterNotNull()
        for ((i, b) in buttons.withIndex()) {
            b.isVisible = i < shown.size
            val (name, action) = shown.getOrNull(i) ?: continue
            val words = activity.getString(name)
            if (b.text.toString() != words) b.text = words
            b.setOnClickListener { action() }
        }
    }

    private fun text(id: Int, words: String) = activity.findViewById<TextView>(id).let {
        it.isVisible = words.isNotEmpty()
        if (it.text.toString() != words) it.text = words
    }

    private fun say(words: Int) = Toast.makeText(activity, words, Toast.LENGTH_LONG).show()

    private fun click(id: Int, action: () -> Unit) = activity.findViewById<View>(id).setOnClickListener { action() }

    private fun date() = SimpleDateFormat(Words.tongue.date, Locale.ENGLISH) // in Slovak it has only numbers

    private fun density() = activity.resources.displayMetrics.density.toDouble()

    companion object {
        /** Note of a place that is only a point of the map. */
        const val POINT = "."
        /** Where the places of the route are kept. */
        const val ROUTE = "route"

        /** Month * 100 + day. */
        fun today() = Calendar.getInstance().let { (it.get(Calendar.MONTH) + 1) * 100 + it.get(Calendar.DAY_OF_MONTH) }

        private const val NEAR = 12.0 // metres in a dp when a place is looked up
        private const val WALKING = 5.0 // and when the route is walked
        private const val AT_END = 40.0 // metres
        private const val HIGH = 1500 // metres above sea level
        private const val START_E = 325000.0 // all the maps together
        private const val START_N = 5380000.0
    }
}
