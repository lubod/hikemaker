package io.github.lubod.hikemaker

import android.app.AlertDialog
import android.content.SharedPreferences
import android.location.Location
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.core.content.edit
import androidx.core.view.doOnPreDraw
import androidx.core.view.isVisible
import java.text.DateFormat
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
    }

    private val page: View = activity.findViewById(R.id.map_page)
    val map: MapView = activity.findViewById(R.id.map)
    private val profile: ProfileView = activity.findViewById(R.id.profile)
    private val buttons = listOf(R.id.map_first, R.id.map_second, R.id.map_third, R.id.map_fourth).map { activity.findViewById<Button>(it) }
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val hikes = RecordService.hikes(activity)

    val open: Boolean get() = page.isVisible

    private var me: MapView.Me? = null
    /** Whether the phone is on our maps. */
    val covered: Boolean get() = me != null
    private var located = false
    private var chosen: Place? = null
    private var note: String? = null // an answer to the last button
    /** Where the next route begins; null is where the phone is. */
    private var start: Place? = null
    private var origin: Place? = null
    private var goals = emptyList<Place>()
    private var ends = emptyList<Double>() // distances at which the goals are reached
    private var route: Route? = null
    private var routeFacts = ""
    private var stops = emptyList<Route.Stop>() // with both ends
    private var done: Double? = null // metres walked along the route
    private var away = 0.0
    private var asked = 0
    private var viewed: Hikes.Saved? = null
    private var viewedLine: Line? = null
    private var recorded: Line? = null
    private val onRecord: () -> Unit = ::recordedMore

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
        click(R.id.map_me) { host.locate(false, ::follow) }
        click(R.id.map_camera) { host.camera() }
        click(R.id.map_search) { search() }
        click(R.id.map_record) { if (RecordService.recorder == null) record() else askToEnd() }
        click(R.id.map_hikes) { chooseHike() }
        if (prefs.contains("map_mpp")) {
            map.centre(prefs.getFloat("map_e", 0f) + Network.EAST, prefs.getFloat("map_n", 0f) + Network.NORTH, prefs.getFloat("map_mpp", 100f).toDouble())
        } else {
            map.centre(START_E, START_N, 660 / density())
        }
        RecordService.onChange = onRecord
        recordedMore()
        restore()
    }

    fun show(place: Place? = null) {
        page.isVisible = true
        if (place != null) {
            choose(place)
            map.following = false
            map.centre(place.e, place.n, min(map.mpp, NEAR / density()))
        } else if (chosen == null && viewed == null && route == null) {
            follow()
        }
        host.fix?.let(::onFix)
        refresh()
        if (RecordService.recorder == null && hikes.current.exists()) askAboutInterrupted()
    }

    fun hide() {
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
        map.close()
    }

    /** Returns whether there was something to close on the page. */
    fun back(): Boolean {
        when {
            chosen != null -> choose(null)
            viewed != null -> view(null, null)
            else -> return false
        }
        return true
    }

    // --- position ---

    fun onFix(fix: Location) {
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        val first = me == null
        me = if (maps.land.covers(at.e, at.n)) MapView.Me(at.e, at.n, fix.accuracy.toDouble()) else null
        if (first && me != null && map.following) map.centre(at.e, at.n, min(map.mpp, NEAR / density()))
        map.me = me
        if (!located) {
            located = true
            if (route == null || chosen != null) note = if (me == null) host.trouble() else null
        }
        route?.let {
            val (s, d) = it.nearest(at.e, at.n, done ?: 0.0)
            away = d
            if (d < maxOf(ON_ROUTE, fix.accuracy * 1.5)) done = s
        }
        if (open) refresh()
    }

    private fun follow() {
        map.following = true
        val at = me
        if (at != null) map.centre(at.e, at.n, min(map.mpp, NEAR / density())) else note = host.trouble()
        refresh()
    }

    private fun onRoute() = done != null && away < ON_ROUTE * 1.5

    /** What is left of the route, for the view with the camera. */
    fun left(): String? {
        val way = route ?: return null
        val at = done ?: return null
        if (!onRoute()) return activity.getString(R.string.route_off, Words.distance(away))
        if (way.length - at < AT_END) return activity.getString(R.string.route_reached)
        return activity.getString(R.string.route_left_short, goals.last().name, Words.distance(way.length - at), Words.time(way.minutes(at)))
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

    private fun describe(p: Place): String {
        val facts = ArrayList<String>()
        if (p.height > 0) facts.add(activity.getString(R.string.above_sea, Words.metres(p.height)))
        me?.let { facts.add("${Words.distance(hypot(p.e - it.e, p.n - it.n))} ${Words.side(kotlin.math.atan2(p.e - it.e, p.n - it.n))}") }
        if (p.note == POINT) maps.near(p.e, p.n, 3000.0)?.let { (q, d) -> facts.add("${q.name} ${Words.distance(d)}") }
        val trail = maps.network.nearest(p.e, p.n, 40.0)?.let { "${Words.color(maps.network.color(it.edge))}: ${maps.network.name(it.edge)}" }
        return listOfNotNull(p.note.takeIf { it.isNotEmpty() && it != POINT }, facts.joinToString(" · "), trail).filter { it.isNotEmpty() }.joinToString("\n")
    }

    // --- route ---

    private fun here(): Place? = me?.let { Place(Kind.START, activity.getString(R.string.my_place), it.e, it.n, 0.0, null, 0.0, POINT) }

    private fun routeTo(place: Place, further: Boolean) {
        val from = if (further) origin else if (onRoute()) here() else start ?: here()
        if (from == null) {
            note = activity.getString(R.string.no_start)
            return refresh()
        }
        if (!further && from !== start) start = null
        plan(from, if (further) goals + place else listOf(place))
    }

    private fun startAt(place: Place) {
        start = place
        choose(null)
        if (goals.isNotEmpty()) plan(place, goals)
    }

    private fun plan(from: Place, to: List<Place>, look: Boolean = true) {
        val number = ++asked
        note = activity.getString(R.string.route_counting)
        refresh()
        worker.execute {
            var whole: Route? = null
            val reached = ArrayList<Double>()
            var around = 0.0 // minutes that a way around closed trails takes longer
            var last = from
            for (goal in to) {
                val leg = maps.network.route(last.e, last.n, goal.e, goal.n, today())
                maps.network.route(last.e, last.n, goal.e, goal.n)?.let { around += (leg?.minutes() ?: 0.0) - it.minutes() }
                whole = if (leg == null) null else whole?.plus(leg) ?: leg
                if (whole == null) break
                reached.add(whole.length)
                last = goal
            }
            val found = whole
            val named = found?.let { stopsOf(it, from, to.last()) } ?: emptyList()
            main.post {
                if (number != asked) return@post
                if (found == null) {
                    note = activity.getString(R.string.no_route)
                    return@post refresh()
                }
                origin = from
                goals = to
                ends = reached
                setRoute(found, around)
                stops = named
                if (viewed != null) view(null, null)
                choose(null)
                host.fix?.let(::onFix)
                if (look) fit(found)
                keepRoute()
                prefs.edit { putBoolean("planned", true) }
            }
        }
    }

    /** Shows the whole line as soon as the panel under the map has its new height. */
    private fun fit(line: Line) {
        map.following = false
        map.doOnPreDraw { map.fit(line) }
        map.invalidate()
    }

    private fun stopsOf(way: Route, from: Place, to: Place): List<Route.Stop> {
        val inside = way.stops(maps.places, maps.network.posts).filter { it.at > 150 && it.at < way.length - 150 && it.name != from.name && it.name != to.name }
        return listOf(Route.Stop(from.name, 0.0, way.h[0].toInt(), 0.0)) + inside + Route.Stop(to.name, way.length, way.h.last().toInt(), way.minutes())
    }

    /** Colour of the marks behind a place of the route. */
    private fun colorAfter(way: Route, at: Double): String {
        val i = way.at.binarySearch(minOf(at + 40, way.length)).let { if (it >= 0) it else -it - 1 }
        return Words.color(maps.network.color(way.edgeAt(i.coerceIn(1, way.size - 1))))
    }

    private fun setRoute(r: Route?, around: Double = 0.0) {
        route = r
        map.route = r
        done = null
        away = 0.0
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
        fun date(d: Int) = "${d % 100}. ${d / 100}."
        return when {
            now.any { it.key.from == 101 && it.key.to == 1231 } -> activity.getString(R.string.route_closed_always, Words.distance(now.sumOf { it.value }))
            now.isNotEmpty() -> activity.getString(R.string.route_closed, Words.distance(now.sumOf { it.value }), date(now[0].key.to))
            later.isNotEmpty() -> activity.getString(R.string.route_closes, date(later[0].key.from), date(later[0].key.to), Words.distance(later.sumOf { it.value }))
            r.high > HIGH && (day >= 1101 || day <= 531) -> activity.getString(R.string.route_winter)
            else -> null
        }
    }

    private fun turnBack() {
        val from = goals.last()
        start = from
        plan(from, goals.dropLast(1).asReversed() + origin!!)
    }

    /** Takes the walked goals away and leads to the others from where the phone is. */
    private fun again() {
        val from = here() ?: return
        start = null
        plan(from, goals.filterIndexed { i, _ -> ends[i] > (done ?: 0.0) + AT_END }.ifEmpty { listOf(goals.last()) })
    }

    private fun cancelRoute() {
        asked++
        start = null
        origin = null
        goals = emptyList()
        setRoute(null)
        keepRoute()
        note = null
        refresh()
    }

    private fun keepRoute() = prefs.edit {
        val from = origin
        if (from == null || route == null) remove("route") else {
            putString("route", (listOf(from) + goals).joinToString("\n") { "${it.kind.key}\t${it.name}\t${it.e}\t${it.n}\t${it.ground}\t${if (it.note == POINT) POINT else ""}" })
            putBoolean("route_start", start != null)
        }
    }

    private fun restore() {
        val saved = prefs.getString("route", null)?.lines()?.mapNotNull { line ->
            val f = line.split('\t')
            val kind = Kind.entries.firstOrNull { it.key == f[0] }
            if (f.size < 6 || kind == null) null else Place(kind, f[1], f[2].toDouble(), f[3].toDouble(), f[4].toDouble(), null, 0.0, f[5])
        } ?: return
        if (saved.size < 2) return
        if (prefs.getBoolean("route_start", false)) start = saved[0]
        plan(saved[0], saved.drop(1), false)
    }

    private fun itinerary() {
        val way = route ?: return
        val all = stops
        val rows = all.map {
            val far = Words.distance(it.at)
            String.format(Locale.ROOT, "%d:%02d", it.minutes.toInt() / 60, it.minutes.toInt() % 60) + "   ${it.name}, ${Words.metres(it.height)}\n" +
                if (it === all.last()) far else activity.getString(R.string.stop_next, far, colorAfter(way, it.at))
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
        if (open) refresh()
    }

    private fun record() {
        if (hikes.current.exists()) return askAboutInterrupted()
        host.locate(true) {
            if (!prefs.getBoolean("battery_told", false)) {
                prefs.edit { putBoolean("battery_told", true) }
                AlertDialog.Builder(activity).setTitle(R.string.recording).setMessage(R.string.battery)
                    .setPositiveButton(R.string.settings) { _, _ -> host.batterySettings() }.setNegativeButton(R.string.close, null).show()
            }
            begin()
        }
    }

    private fun begin() {
        view(null, null)
        RecordService.start(activity)
        follow()
    }

    private fun askToEnd() {
        AlertDialog.Builder(activity).setMessage(R.string.end_question)
            .setPositiveButton(R.string.record_end) { _, _ -> RecordService.stop(activity, ::finish) }
            .setNegativeButton(R.string.go_on, null).show()
    }

    private fun askAboutInterrupted() {
        AlertDialog.Builder(activity).setMessage(R.string.interrupted)
            .setPositiveButton(R.string.go_on) { _, _ -> host.locate(true, ::begin) }
            .setNegativeButton(R.string.save) { _, _ -> finish() }.show()
    }

    /** Puts the recorded points together and shows the hike. */
    private fun finish() {
        worker.execute {
            val saved = runCatching { hikes.finish { Hikes.title(maps, it) ?: activity.getString(R.string.hike) } }
            main.post {
                recordedMore()
                saved.onFailure { android.util.Log.e("HikeMaker", "The hike stays in the unfinished file", it) }
                val hike = saved.getOrNull()
                if (hike == null) say(if (saved.isFailure) R.string.not_exported else R.string.nothing_recorded) else load(hike)
            }
        }
    }

    private fun chooseHike() {
        val all = hikes.all()
        if (all.isEmpty()) return say(R.string.no_hikes)
        AlertDialog.Builder(activity).setTitle(R.string.my_hikes)
            .setItems(all.map { "${DATE.format(Date(it.start))}   ${it.name}, ${Words.distance(it.metres)}" }.toTypedArray()) { _, i -> load(all[i]) }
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
                    R.string.hike_facts, DATE.format(Date(hike.start)), Words.distance(hike.metres), Words.time(hike.seconds / 60.0), Words.time(hike.moving / 60.0), Words.climb(hike.up, hike.down)))
                profile(viewedLine)
                actions(R.string.export to { host.export(hike) }, R.string.delete to { askToDelete(hike) }, R.string.close to { view(null, null) })
            }
            way != null -> {
                text(R.id.map_title, "${origin!!.name} – ${goals.last().name}")
                text(R.id.map_facts, pointed() ?: note ?: progress(way))
                profile(way, done)
                actions(
                    R.string.plan to ::itinerary,
                    if (done != null && !onRoute() && me != null) R.string.from_here to ::again else null,
                    R.string.turn_back to ::turnBack,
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
                if (start == null) actions() else actions(R.string.cancel to ::cancelRoute)
            }
        }
        val now = RecordService.recorder?.sums()
        text(R.id.map_recording, if (now == null) "" else if (now.points < 2) activity.getString(R.string.recording_waits, host.trouble() ?: "") else activity.getString(R.string.recording_sums, Words.sums(now)))
        text(R.id.map_record, activity.getString(if (now == null) R.string.record else R.string.record_end))
        activity.findViewById<Button>(R.id.map_me).setTextColor(activity.getColor(if (map.following) R.color.gold else R.color.pale))
    }

    private fun progress(way: Route): String {
        val at = done ?: return routeFacts
        if (!onRoute()) return activity.getString(R.string.route_off, Words.distance(away)) + "\n" + routeFacts
        if (way.length - at < AT_END) return activity.getString(R.string.route_reached) + "\n" + routeFacts
        if (at < 30) return routeFacts
        val (up, down) = way.climb(at)
        val minutes = way.minutes(at)
        val arrival = DateFormat.getTimeInstance(DateFormat.SHORT, Locale.forLanguageTag("sk")).format(Date(System.currentTimeMillis() + (minutes * 60_000).toLong()))
        val whole = activity.getString(R.string.route_arrival, activity.getString(R.string.route_left, Words.distance(way.length - at), Words.time(minutes), Words.climb(up, down)), arrival)
        val next = stops.firstOrNull { it.at > at + AT_END } ?: return whole
        return whole + "\n" + activity.getString(R.string.route_next, next.name, Words.distance(next.at - at), Words.time(next.minutes - way.timeAt(at)), colorAfter(way, at))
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

    private fun density() = activity.resources.displayMetrics.density.toDouble()

    private fun today() = Calendar.getInstance().let { (it.get(Calendar.MONTH) + 1) * 100 + it.get(Calendar.DAY_OF_MONTH) }

    private companion object {
        /** Note of a place that is only a point of the map. */
        const val POINT = "."
        const val NEAR = 12.0 // metres in a dp when a place is looked up
        const val ON_ROUTE = 50.0 // metres
        const val AT_END = 40.0
        const val HIGH = 1500 // metres above sea level
        const val START_E = 325000.0 // all the maps together
        const val START_N = 5380000.0
        val DATE = SimpleDateFormat("d. M. yyyy", Locale.ROOT)
    }
}
