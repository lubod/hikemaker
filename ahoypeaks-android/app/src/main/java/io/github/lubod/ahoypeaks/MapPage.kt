package io.github.lubod.ahoypeaks

import android.app.AlertDialog
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.location.Location
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.format.DateFormat
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.ImageButton
import android.widget.LinearLayout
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
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.min

/** The home of the app: the map with tips, a place, the route, the hike on the way and the recorded ones. */
class MapPage(private val activity: ComponentActivity, private val maps: Maps, private val prefs: SharedPreferences, private val packs: Packs, private val host: Host) {
    interface Host {
        /** The last position, null when it is not known. */
        val fix: Location?
        fun where(fix: Location): String
        /** What stands in the way of knowing the position. */
        fun trouble(): String?
        /** Asks for the position when it is not allowed yet, for the recording also for notifications. */
        fun locate(recording: Boolean, then: () -> Unit)
        /** The view from a place. */
        fun look(place: Place)
        fun camera()
        /** Search for a place. For the start of a way to a goal it offers the trailheads near it, after the `extra` lines. */
        fun search(hint: Int, goal: Place? = null, extra: List<Row> = emptyList(), then: (Place) -> Unit)
        /** The page with the recorded hikes. */
        fun hikes()
        fun export(hike: Hikes.Saved)
        /** Downloads the detailed map of a range, after a question when it may cost money. */
        fun fetch(range: Range)
        /** The line that offers the detailed map, null when it is in the phone. */
        fun offer(range: Range): Row?
        /** The line with the weather, null when it is not known. */
        fun weather(range: Range): Row?
        fun batterySettings()
        fun voiceSettings()
        /** The page may look different now, for example without the tabs. */
        fun changed()
    }

    /** What the page is about now. */
    enum class State { FIRST, HOME, PLACE, POINTING, ROUTE, GOING, HIKE }

    private val page: View = activity.findViewById(R.id.map_page)
    val map: MapView = activity.findViewById(R.id.map)
    private val profile: ProfileView = activity.findViewById(R.id.profile)
    private val card = PlaceCard(activity.findViewById(R.id.map_card))
    private val worker = Executors.newSingleThreadExecutor()
    private val thinker = Executors.newSingleThreadExecutor() // the tips must not hold up a route
    private val main = Handler(Looper.getMainLooper())
    private val hikes = RecordService.hikes(activity)
    private val slopes = Slopes(prefs)
    /** The ski resort the map is about; null on foot. */
    var resort: Ski.Resort? = null
        private set
    private val rides = Rides(prefs)
    /** Cycle routes and roads when the map is that for the bike, otherwise null. */
    var bike: Bike? = null
        private set
    private val sport get() = if (resort != null) Sport.SKI else if (bike != null) Sport.BIKE else Sport.FOOT
    /** What routes go on. */
    private val network get() = resort?.let { maps.ski.network } ?: bike?.network ?: maps.network
    private val levels = intArrayOf(R.id.level_blue, R.id.level_red, R.id.level_black).map { activity.findViewById<Button>(it) }

    val open: Boolean get() = page.isVisible || walk.open

    private var me: MapView.Me? = null
    /** Whether the phone is on our maps. */
    val covered: Boolean get() = me != null
    private var wanted = false // the button for the position waits for it
    private var chosen: Place? = null
    private var pointing = false
    private var note: String? = null // what the app is doing with the route
    /** Where the route begins when somebody has chosen it; null is where the phone is or the nearest trailhead. */
    private var start: Place? = null
    /** The chosen route and how far the phone is on it. */
    private var guide: Guide? = null
    private val plan get() = guide?.plan
    private val route get() = plan?.route
    private var warnings = ""
    private var unfolded = false // the itinerary
    /** Whether the hike is led along the route. */
    private val leading get() = RecordService.guide != null
    private val hiking get() = RecordService.recorder != null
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

    val state: State get() = when {
        pointing -> State.POINTING
        chosen != null -> State.PLACE
        viewed != null -> State.HIKE
        leading -> State.GOING
        plan != null -> State.ROUTE
        hiking -> State.GOING
        !prefs.contains(RANGE) -> State.FIRST
        else -> State.HOME
    }

    /** Whether the page leaves the tabs visible: on the way they would only take place. */
    val tabs: Boolean get() = !walk.open && !hiking && !leading && state.let { it == State.HOME || it == State.PLACE || it == State.HIKE }

    init {
        map.maps = maps
        map.onPlace = ::tapped
        map.onPoint = { e, n -> if (maps.land.covers(e, n)) tapped(point(e, n)) }
        profile.onPoint = {
            map.pointer = it
            refresh()
        }
        click(R.id.map_search) { search() }
        click(R.id.map_me) {
            // The second press turns the map by the direction of walking, the next one back
            if (map.following && me != null) turnMap(!map.ahead)
            host.locate(false) {
                wanted = true
                follow()
            }
        }
        click(R.id.map_back) {
            view(null, null)
            host.hikes()
        }
        click(R.id.route_from) { chooseStart() }
        click(R.id.route_to) { host.search(hint) { plan(start, goals(it)) } }
        click(R.id.route_close) { cancelRoute() }
        click(R.id.route_swap) { turnBack() }
        for (id in intArrayOf(R.id.map_offer, R.id.map_weather)) activity.findViewById<View>(id).findViewById<TextView>(R.id.row_right).setTextColor(activity.getColor(R.color.gold))
        click(R.id.map_facts) { if (leading && chosen == null) unfold() }
        if (prefs.contains("map_mpp")) {
            map.centre(prefs.getFloat("map_e", 0f) + Network.EAST, prefs.getFloat("map_n", 0f) + Network.NORTH, prefs.getFloat("map_mpp", 100f).toDouble())
        }
        map.ahead = prefs.getBoolean(AHEAD, false)
        ranges()
        sports()
        RecordService.onChange = onRecord
        recordedMore()
        // The app opens where the phone is, unless there is a route to look at
        map.following = leading || !prefs.contains(ROUTE) && prefs.contains("map_mpp")
        if (guide == null) restore()
        if (!prefs.contains("map_mpp")) settled { map.show(maps.land.areas.toList()) }
        // The app was left skiing, but with the map somewhere else
        resort?.takeIf { !hiking && !prefs.contains(ROUTE) && (it.away(map.e, map.n) > 0 || map.mpp > 2 * RESORT / density()) }?.let {
            val follow = map.following
            show(it)
            map.following = follow
        }
    }

    fun show() {
        page.isVisible = true
        host.fix?.let(::onFix)
        refresh()
        if (!hiking && hikes.current.exists()) askAboutInterrupted()
    }

    /** From the search, the camera or the tips. */
    fun show(place: Place) {
        known()
        choose(place)
        val scale = min(map.mpp, NEAR / density())
        map.show(place.e, place.n, scale)
        map.post { if (chosen == place) map.show(place.e, place.n, scale) } // the panel has its new height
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
        thinker.shutdownNow()
        walk.close()
        map.close()
    }

    /** Returns whether there was something to close on the page. */
    fun back(): Boolean {
        when {
            walk.open -> walk.close()
            pointing -> point(false)
            chosen != null -> choose(null)
            viewed != null -> {
                view(null, null)
                host.hikes()
            }
            plan != null && !leading -> cancelRoute()
            else -> return false
        }
        return true
    }

    // --- the first start ---

    private fun ranges() {
        val box = activity.findViewById<LinearLayout>(R.id.map_ranges)
        for (r in Range.entries) Button(activity).apply {
            setText(r.title)
            textSize = 17f
            setOnClickListener {
                val areas = r.of(maps.land)
                map.show(areas) // at once for the tips, and again when the panel is smaller
                known(r)
                if (!packs.has(r)) host.fetch(r)
                refresh()
                settled { map.show(areas) }
            }
            box.addView(this, LinearLayout.LayoutParams.MATCH_PARENT, (54 * density()).toInt())
        }
    }

    /** The question of the first start has been answered. */
    private fun known(r: Range = map.middle.let { Range.at(maps.land, it.e, it.n) }) {
        if (!prefs.contains(RANGE)) prefs.edit { putString(RANGE, r.name) }
    }

    // --- position ---

    private val steps = Steps()

    fun onFix(fix: Location) {
        val at = Utm.fromDegrees(fix.latitude, fix.longitude)
        val first = me == null
        me = if (maps.land.covers(at.e, at.n)) MapView.Me(at.e, at.n, fix.accuracy.toDouble()) else null
        if (first && me != null && map.following) map.centre(at.e, at.n, min(map.mpp, (if (leading) WALKING else NEAR) / density()))
        map.me = me
        if (wanted) {
            wanted = false
            if (me == null) host.trouble()?.let(::say)
        }
        // While walking the satellites know the direction better than the compass, but not every phone tells it
        val walked = steps.move(at.e, at.n, fix.accuracy.toDouble(), fix.time)
        map.course = if (fix.hasBearing() && fix.hasSpeed() && fix.speed > 0.8) Math.toRadians(fix.bearing.toDouble()) - Utm.convergence(fix.latitude, fix.longitude) else walked
        if (!leading) guide?.move(at.e, at.n, fix.accuracy.toDouble(), fix.time) // otherwise the service does it
        walk.onFix(me, map.course)
        if (open) refresh()
    }

    private fun follow() {
        map.following = true
        val at = me
        if (at != null) {
            map.centre(at.e, at.n, min(map.mpp, NEAR / density()))
            known()
            wanted = false
        } else {
            host.trouble()?.let(::say)
            if (host.fix != null) wanted = false
        }
        refresh()
    }

    private fun turnMap(on: Boolean) = prefs.edit { putBoolean(AHEAD, on) }.also { map.ahead = on }

    /** A switch of the menu has been moved. */
    fun switched() {
        map.ahead = prefs.getBoolean(AHEAD, false)
        refresh()
    }

    // --- 3D walk ---

    /** Through the shown hike, the route or from where the phone is. */
    private fun walk() = detailed(viewedLine?.spot(0.0)?.let { Utm.Point(it.e, it.n) } ?: route?.spot(0.0)?.let { Utm.Point(it.e, it.n) } ?: me?.let { Utm.Point(it.e, it.n) } ?: Utm.Point(map.e, map.n)) {
        val hike = viewed
        val p = plan
        val here = me
        when {
            hike != null && viewedLine != null -> walk.start(hike.name, viewedLine, null, 0.0, 0.0, false)
            // While navigating it shows where the phone is
            p != null -> walk.start("${p.from.name} – ${p.goals.last().name}", p.route, guide, 0.0, 0.0, leading && here != null, map.azimuth ?: 0.0)
            here != null -> walk.start(activity.getString(R.string.my_place), recorded, null, here.e, here.n, true, map.azimuth ?: 0.0)
            maps.land.covers(map.e, map.n) -> walk.start("", null, null, map.e, map.n, false)
            else -> {
                say(activity.getString(R.string.walk_outside))
                return@detailed
            }
        }
        walking()
    }

    /** Around a place, without a route. */
    fun walk(place: Place) = detailed(Utm.Point(place.e, place.n)) {
        walk.start(place.name, null, null, place.e, place.n, false)
        walking()
    }

    private val told = HashSet<Range>()

    /** Says once that the land will be smooth without the detailed map, which most people will want to have for the 3D. */
    private fun detailed(at: Utm.Point, then: () -> Unit) {
        val range = Range.at(maps.land, at.e, at.n)
        if (packs.has(range) || !maps.land.mapped(at.e, at.n) || !told.add(range)) return then()
        AlertDialog.Builder(activity).setTitle(R.string.smooth_title).setMessage(activity.getString(R.string.smooth_text, activity.getString(range.title), packs[range].megabytes))
            .setPositiveButton(R.string.download) { _, _ -> host.fetch(range) }.setNegativeButton(R.string.open_anyway) { _, _ -> then() }.show()
    }

    private fun walking() {
        page.isInvisible = true
        host.changed()
    }

    // --- places ---

    private fun point(e: Double, n: Double) =
        Place(Kind.START, activity.getString(R.string.point), e, n, (maps.network.nearest(e, n, 15.0)?.h ?: maps.relief.height(e, n)).let { if (it.isNaN()) 0.0 else it }, null, 0.0, POINT)

    private fun tapped(place: Place?) {
        if (!pointing) {
            if (place != null) known()
            return choose(place)
        }
        if (place == null) return
        pointing = false
        startAt(place)
    }

    private fun choose(place: Place?) {
        chosen = place
        map.chosen = place
        refresh()
    }

    private fun search() = host.search(hint, then = ::show)

    private fun describe(p: Place): String {
        val facts = arrayListOf(PlaceCard.facts(activity, p))
        me?.let { facts.add(activity.getString(R.string.place_away, Words.distance(hypot(p.e - it.e, p.n - it.n)), Words.side(atan2(p.e - it.e, p.n - it.n)))) }
        if (p.note == POINT) maps.near(p.e, p.n, 3000.0)?.let { (q, d) -> facts.add("${q.name} ${Words.distance(d)}") }
        val trail = if (p is SkiPlace || p is WayPlace) null else if (bike != null) bike!!.near(p.e, p.n, 60.0)?.let { (way, _) -> activity.getString(R.string.cycle_route, way.title) } else maps.network.nearest(p.e, p.n, 40.0)?.let { "${Words.color(maps.network.color(it.edge))}: ${maps.network.name(it.edge)}" }
        return listOfNotNull(facts.filter { it.isNotEmpty() }.joinToString(" · "), trail).filter { it.isNotEmpty() }.joinToString("\n")
    }

    // --- tips ---

    private var tips: Tips? = null // used by the thinker and the worker
    private var tipsFor = ""
    var tipsShown: List<Tip> = emptyList()
        private set

    @Synchronized
    private fun tips(): Tips = today().let { day -> tips?.takeIf { it.fits(day, bike != null, rides.mountain) } ?: Tips(maps, day, bike != null, rides.mountain).also { tips = it } }

    /** Looks for new tips when the person or the map has moved far enough. */
    private fun think() {
        val at = me
        val here = if (at != null && network.nearest(at.e, at.n, AT_TRAIL) != null) here() else null
        val range = map.middle.let { Range.at(maps.land, it.e, it.n) }
        val key = "${today()} $sport ${rides.mountain} " + if (here != null) "${(here.e / 700).toInt()} ${(here.n / 700).toInt()}" else range.name
        text(R.id.map_title, if (here != null) activity.getString(R.string.tips_here) else activity.getString(if (bike == null) R.string.tips_range else R.string.tips_bike, activity.getString(range.title)))
        if (key == tipsFor) return
        tipsFor = key
        thinker.execute {
            val found = tips().let { if (here != null) it.from(here) else it.around(range) }
            main.post { if (key == tipsFor) show(found) }
        }
    }

    private fun show(found: List<Tip>) {
        tipsShown = found
        val row = activity.findViewById<LinearLayout>(R.id.map_tips_row)
        row.removeAllViews()
        for (t in found) Button(activity).apply {
            val name = t.way?.let { w -> w.name.ifEmpty { activity.getString(R.string.cycle_route, w.ref) } } ?: t.to.name
            text = SpannableString("$name\n" + activity.getString(R.string.tip_facts, Words.time(t.minutes), Words.distance(t.metres))).apply {
                setSpan(StyleSpan(Typeface.BOLD), 0, name.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                setSpan(ForegroundColorSpan(activity.getColor(R.color.soft)), name.length, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            textSize = 15f
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            setPadding((14 * density()).toInt(), 0, (14 * density()).toInt(), 0)
            setOnClickListener {
                start = t.from.takeIf { t.way != null }
                plan(t.from, listOf(t.to))
            }
            row.addView(this, LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.MATCH_PARENT)
        }
        activity.findViewById<View>(R.id.map_tips).scrollTo(0, 0)
        refresh()
    }

    // --- route ---

    private fun here(): Place? = me?.let { Place(Kind.START, activity.getString(R.string.my_place), it.e, it.n, 0.0, null, 0.0, POINT) }

    /** Where the phone is, when a hike to the place can begin there. */
    private fun hereFor(goal: Place): Place? =
        here()?.takeIf { hypot(it.e - goal.e, it.n - goal.n) < DAY_AWAY * (if (bike == null) 1 else 2) && network.nearest(it.e, it.n, AT_TRAIL) != null }

    fun routeTo(place: Place) = plan(start, goals(place))

    private fun goals(place: Place): List<Place> = (place as? SkiPlace)?.run?.goals ?: listOf(place)

    /** From one end of a cycle route to the other, or from where the phone is on it. */
    private fun ride(way: Way) {
        val at = here()?.takeIf { h -> !way.round && way.edges.any { network.nearestOn(it, h.e, h.n, ON_WAY) != null } }
        start = if (at == null) Plan.end(maps, way, true) else null
        plan(at ?: start, listOf(Plan.end(maps, way, false)))
    }

    // --- ways from files ---

    /** Shows a way from a file as a route; what is led along now is left only when somebody wants it. */
    fun open(track: Track) {
        if (hiking && resort != null) return say(activity.getString(R.string.track_skiing))
        if (leading) return AlertDialog.Builder(activity).setMessage(R.string.track_replace)
            .setPositiveButton(R.string.replace) { _, _ -> follow(track) }.setNegativeButton(R.string.cancel, null).show().let { }
        follow(track)
    }

    private fun follow(track: Track) {
        if (walk.open) walk.close()
        pointing = false
        // While something is being recorded, it stays what it is
        if (!hiking) sport(null, if (resort != null && track.sport == null) false else (track.sport ?: sport) == Sport.BIKE)
        if (plan?.track != null) setGuide(null)
        val first = Plan.end(maps, track, true)
        // Who stands on it goes on from there, unless it is its end
        val at = here()?.takeIf { h -> Line(track.e, track.n, track.h).nearest(h.e, h.n).let { (s, away) -> away < AT_TRACK && (track.length - s > AT_TRACK || track.round) } }
        start = if (at == null) first else null
        plan(at ?: first, listOf(Plan.end(maps, track, false)))
    }

    private fun askToDelete(track: Track) {
        AlertDialog.Builder(activity).setMessage(activity.getString(R.string.delete_track, track.name))
            .setPositiveButton(R.string.delete) { _, _ ->
                maps.tracks?.delete(track.id)
                cancelRoute()
                host.hikes()
            }.setNegativeButton(R.string.close, null).show()
    }

    /** What a route from a file has to be told about besides the rest. */
    private fun doubts(p: Plan): List<String> {
        val track = p.track ?: return emptyList()
        val r = p.route
        fun tell(words: Int, metres: Double, least: Double) = if (metres > least) activity.getString(words, Words.distance(metres)) else null
        return listOfNotNull(
            if (p.sport == Sport.BIKE) tell(R.string.route_unknown, r.length - p.known, 200.0) else tell(R.string.route_unmarked, r.metres { r.edgeAt(it) < 0 && -1 - r.edgeAt(it) != Bike.ROAD }, 200.0),
            if (p.sport == Sport.FOOT) tell(R.string.route_against, r.against, 50.0) else null,
            tell(R.string.route_outside, r.metres { !maps.land.mapped(r.e[it], r.n[it]) }, 200.0),
            tell(R.string.route_straight, track.straight, 500.0),
        )
    }

    private val hint get() = intArrayOf(R.string.search_hint, R.string.search_bike, R.string.search_ski)[sport.ordinal]

    /** Adds a place where it makes the route the least longer. */
    private fun addStop(place: Place) {
        val old = guide ?: return
        plan(if (leading) here() ?: old.plan.from else old.plan.from, old.left(), adding = goals(place))
    }

    private fun startAt(place: Place) {
        val goals = plan?.goals
        val from = goals(place).first()
        start = from
        choose(null)
        if (goals != null) plan(from, goals)
    }

    private fun chooseStart() {
        val goals = plan?.goals ?: return
        host.search(R.string.search_start, goals[0], listOfNotNull(
            here()?.let { h -> Row("◎", h.name) { start = null; plan(h, goals) } },
            plan?.track?.let { t -> Plan.end(maps, t, !plan!!.backwards).let { Row("⚑", activity.getString(R.string.track_start), it.name) { start = it; plan(it, goals) } } },
            Row("✛", activity.getString(R.string.pick_on_map)) { point(true) },
        ), ::startAt)
    }

    private fun point(on: Boolean) {
        pointing = on
        refresh()
    }

    /** Works the route out in the background. Without a start it begins where the phone is, or at the nearest trailhead. */
    private fun plan(from: Place?, to: List<Place>, look: Boolean = true, adding: List<Place> = emptyList()) {
        val number = ++asked
        val ski = resort
        val cycling = bike != null
        val near = if (from != null) null else if (ski != null) skier() else hereFor(to[0])
        note = activity.getString(R.string.route_counting)
        refresh()
        worker.execute {
            val day = today()
            var hardest = slopes.hardest
            fun through(begin: Place, goals: List<Place>) = if (ski != null) Plan.ski(maps, begin, goals, slopes, hardest)
            else if (cycling) Plan.bike(maps, begin, goals, day, rides.mountain) else Plan.make(maps, begin, goals, day)
            fun make(begin: Place): Plan? = if (adding.isEmpty()) through(begin, to) else
                (to.size downTo 0).mapNotNull { i -> through(begin, to.take(i) + adding + to.drop(i)) }.let { all ->
                    // Further on is the first choice, unless it means to come back
                    all.minByOrNull { it.route.minutes() }?.let { best -> all.first { it.route.minutes() < best.route.minutes() * 1.15 } }
                }
            var made: Plan?
            if (ski != null) {
                val begin = from ?: near ?: if (hypot(to[0].e - ski.base.e, to[0].n - ski.base.n) < AT_STATION) ski.top else ski.base
                made = make(begin)
                while (made == null && hardest < Ski.LIFT - 1) {
                    hardest++
                    made = make(begin)
                }
            } else made = (from ?: near)?.let(::make) ?: if (from == null) tips().start(to[0])?.let(::make) else null
            main.post {
                if (number != asked) return@post
                note = null
                if (made != null && ski != null && hardest > slopes.hardest) {
                    refresh()
                    return@post askHarder(hardest) { plan(from, to, look, adding) }
                }
                if (made == null) {
                    say(activity.getString(intArrayOf(R.string.no_route, R.string.no_route_bike, R.string.no_route_ski)[sport.ordinal]))
                    return@post refresh()
                }
                known()
                val new = Guide(made)
                setGuide(new)
                if (viewed != null) view(null, null)
                choose(null)
                keepRoute()
                if (leading) RecordService.lead(activity, new)
                host.fix?.let(::onFix)
                if (look && !leading) fit(made.route)
            }
        }
    }

    private fun fit(line: Line) = settled { map.fit(line) }

    /** Moves the map as soon as the panel under it has its new height. */
    private fun settled(move: () -> Unit) {
        map.following = false
        map.doOnPreDraw { move() }
        map.invalidate()
    }

    private fun setGuide(new: Guide?) {
        if (guide?.plan !== new?.plan) unfolded = new?.plan?.legs != null && !leading
        guide = new
        val r = new?.plan?.route
        val around = new?.plan?.around ?: 0.0
        map.route = r
        val legs = new?.plan?.legs
        warnings = if (r == null) "" else if (legs != null) listOfNotNull(
            late(new.plan, legs),
            if (r.before > 100) activity.getString(R.string.route_before_ski, Words.distance(r.before)) else null,
            if (r.after > 100) activity.getString(R.string.route_after_ski, Words.distance(r.after)) else null,
        ).joinToString("\n") else if (new.plan.sport == Sport.BIKE) listOfNotNull(
            closures(r),
            maps.bike.busy(r).takeIf { it > 300 }?.let { activity.getString(R.string.route_busy, Words.distance(it)) },
            maps.bike.surfaces(r).let { it[Bike.ROUGH] + it[3] }.takeIf { it > 300 && !rides.mountain }?.let { activity.getString(R.string.route_rough, Words.distance(it)) },
            if (r.before > 100) activity.getString(if (new.plan.track != null) R.string.route_before_track else R.string.route_before_bike, Words.distance(r.before)) else null,
            if (r.after > 100) activity.getString(R.string.route_after_bike, Words.distance(r.after)) else null,
        ).plus(doubts(new.plan)).joinToString("\n") else {
            val kinds = activity.resources.getStringArray(R.array.aids)
            listOfNotNull(
                closures(r),
                if (around >= 5) activity.getString(R.string.route_around, Words.time(around)) else null,
                r.aids.sorted().takeIf { it.isNotEmpty() }?.let { a -> activity.getString(R.string.route_aids, a.joinToString(", ") { kinds[it - 1] }) },
                if (r.before > 50) activity.getString(if (new.plan.track != null) R.string.route_before_track else R.string.route_before, Words.distance(r.before)) else null,
                if (r.after > 50) activity.getString(R.string.route_after, Words.distance(r.after)) else null,
            ).plus(doubts(new.plan)).joinToString("\n")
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
            bike != null -> if (r.high > 700 && Tips.winter(day)) activity.getString(R.string.route_winter_bike) else null
            r.high > Tips.HIGH && Tips.winter(day) -> activity.getString(R.string.route_winter)
            else -> null
        }
    }

    private fun turnBack() {
        val old = plan ?: return
        if (old.track != null) {
            // From the middle of it back to its beginning
            val goal = Plan.end(maps, old.track, !old.backwards)
            val begin = if (old.from.note == POINT) old.from else Plan.end(maps, old.track, old.backwards)
            start = begin.takeIf { it !== old.from }
            return plan(begin, listOf(goal))
        }
        val from = old.goals.last()
        start = from
        plan(from, old.goals.dropLast(1).asReversed() + old.from)
    }

    /** Leads to the goals that are left from where the phone is. */
    private fun again() {
        val from = here() ?: return
        start = null
        plan(from, (guide ?: return).left())
    }

    private fun cancelRoute() {
        asked++
        start = null
        note = null
        setGuide(null)
        keepRoute()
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

    // --- the hike ---

    /** Sets off: leads along the route by voice and by trembling, also with the screen off, and records the hike. */
    private fun setOff() = ready {
        val p = plan
        if (p != null) {
            val new = Guide(p)
            guide = new
            unfolded = false
            RecordService.lead(activity, new)
            if (!prefs.contains(AHEAD)) turnMap(true)
        }
        begin()
        me?.let { map.centre(it.e, it.n, min(map.mpp, doubleArrayOf(WALKING, RIDING, SKIING)[sport.ordinal] / density())) }
        host.fix?.let(::onFix)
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
        AlertDialog.Builder(activity).setTitle(R.string.voice_switch).setMessage(R.string.voice_missing)
            .setPositiveButton(R.string.settings) { _, _ -> host.voiceSettings() }.setNegativeButton(R.string.close, null).show()
    }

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

    /** Everything that a recording needs is allowed and known, then it may begin. */
    private fun ready(then: () -> Unit) {
        if (hiking) return then()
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
        known()
        if (!hiking) RecordService.start(activity)
        follow()
    }

    private fun askToEnd() {
        val sums = RecordService.recorder?.sums() ?: return
        val led = guide?.takeIf { leading }
        val words = listOfNotNull(
            activity.getString(R.string.end_text, Words.distance(sums.metres), Words.time(sums.seconds / 60.0)),
            led?.done?.takeIf { !led.reached }?.let { activity.getString(R.string.end_left, Words.distance(led.plan.route.length - it)) },
        ).joinToString(" ")
        AlertDialog.Builder(activity).setTitle(intArrayOf(R.string.end_title, R.string.end_title_bike, R.string.end_title_ski)[sport.ordinal]).setMessage(words)
            .setPositiveButton(R.string.end_save) { _, _ -> RecordService.stop(activity, ::finish) }
            .setNegativeButton(R.string.go_on, null)
            .apply {
                if (led != null) setNeutralButton(R.string.go_free) { _, _ ->
                    RecordService.lead(activity, null)
                    cancelRoute()
                }
            }.show()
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
        cancelRoute()
        val ski = resort
        val sport = sport
        worker.execute {
            val saved = runCatching { hikes.finish(sport) { if (ski != null) activity.getString(R.string.ski_day, ski.name) else Hikes.title(maps, it) ?: activity.getString(if (sport == Sport.BIKE) R.string.ride else R.string.hike) } }
            main.post {
                recordedMore()
                saved.onFailure { android.util.Log.e("AhoyPeaks", "The hike stays in the unfinished file", it) }
                val hike = saved.getOrNull()
                if (hike == null) say(activity.getString(if (saved.isFailure) R.string.not_exported else R.string.nothing_recorded)) else load(hike)
            }
        }
    }

    /** Shows a recorded hike. */
    fun load(hike: Hikes.Saved) = worker.execute {
        val line = Hikes.line(hikes.steps(hike.file))
        main.post { view(hike, line) }
    }

    private fun view(hike: Hikes.Saved?, line: Line?) {
        viewed = hike
        viewedLine = line
        chosen = null
        map.chosen = null
        map.track = line ?: recorded
        refresh()
        if (line != null) fit(line)
    }

    /** Closes an opened hike and stays on the map. */
    fun leaveHike() {
        if (viewed != null) view(null, null)
    }

    private fun askToDelete(hike: Hikes.Saved) {
        AlertDialog.Builder(activity).setMessage(activity.getString(R.string.delete_question, hike.name))
            .setPositiveButton(R.string.delete) { _, _ ->
                hike.file.delete()
                view(null, null)
                host.hikes()
            }.setNegativeButton(R.string.close, null).show()
    }

    // --- what is seen ---

    /** What to do next, for the strip on the map and in the camera; null when nobody is led. */
    fun next(): String? = guide?.takeIf { leading }?.let { RecordService.way(activity, it) }

    /** Distance and time of the hike that is being recorded. */
    private fun sums(): String? = RecordService.recorder?.sums()?.let { now ->
        if (now.points < 2) activity.getString(R.string.recording_waits, host.trouble() ?: "") else activity.getString(intArrayOf(R.string.hike_going, R.string.bike_going, R.string.ski_going)[sport.ordinal], "${Words.distance(now.metres)}, ${Words.time(now.seconds / 60.0)}")
    }

    fun refresh() {
        if (!open) return
        val now = state
        val place = chosen
        val hike = viewed
        val led = guide
        shown(R.id.map_box, now == State.HOME || (now == State.PLACE || now == State.GOING) && !leading)
        shown(R.id.map_ends, now == State.ROUTE)
        shown(R.id.map_back, now == State.HIKE)
        activity.findViewById<View>(R.id.map_turn).turn(if (now == State.GOING || now == State.PLACE) next() else null)
        shown(R.id.map_ranges, now == State.FIRST)
        val ski = resort
        val range = if (now == State.HOME) (ski?.base?.let { Utm.Point(it.e, it.n) } ?: map.middle).let { Range.at(maps.land, it.e, it.n) } else null
        activity.findViewById<Sheet>(R.id.map_panel).part = if (ski != null && now == State.ROUTE) 0.84f else 1f
        // A file often does not say what its route is for
        shown(R.id.map_sports, now == State.HOME || now == State.ROUTE && led?.plan?.track != null && !hiking)
        shown(R.id.sport_ski, now == State.HOME && (ski != null || Ski.season(today())))
        for ((i, id) in intArrayOf(R.id.sport_walk, R.id.sport_bike, R.id.sport_ski).withIndex()) activity.findViewById<View>(id).isSelected = sport.ordinal == i
        shown(R.id.map_bikes, bike != null && (now == State.HOME || now == State.ROUTE))
        shown(R.id.bike_note, now == State.HOME)
        activity.findViewById<View>(R.id.bike_trekking).isSelected = !rides.mountain
        activity.findViewById<View>(R.id.bike_mountain).isSelected = rides.mountain
        shown(R.id.map_levels, ski != null && (now == State.HOME || now == State.ROUTE))
        shown(R.id.levels_title, now == State.HOME)
        for ((i, b) in levels.withIndex()) b.isSelected = slopes.hardest == i + 1
        row(R.id.map_running, ski?.takeIf { now == State.HOME }?.let { r -> Row("", activity.getString(R.string.running), activity.getString(R.string.running_small), "${Uri.parse(r.page).host!!.removePrefix("www.")} ›") { browse(r.page) } })
        row(R.id.map_weather, range?.let(host::weather))
        row(R.id.map_offer, range?.takeIf { ski == null }?.let(host::offer)) // on skis the map needs the place
        shown(R.id.map_tips, now == State.HOME && ski == null && tipsShown.isNotEmpty())
        shown(R.id.map_stops, unfolded && (now == State.ROUTE || now == State.GOING) && led != null)
        text(R.id.map_warning, if (now == State.ROUTE) warnings else "")
        text(R.id.map_recording, if (now == State.GOING || hiking && now != State.HIKE) sums() ?: "" else "")
        text(R.id.map_search, if (now == State.PLACE && place!!.note != POINT) place.name else activity.getString(hint))
        activity.findViewById<TextView>(R.id.map_search).setTextColor(activity.getColor(if (now == State.PLACE) R.color.pale else R.color.soft))
        if (now != State.PLACE) card.isVisible = false
        when (now) {
            State.FIRST -> {
                text(R.id.map_title, activity.getString(R.string.first_title))
                text(R.id.map_facts, activity.getString(R.string.first_text))
                profile(null)
                actions(listOf(Action(R.string.my_range) { host.locate(false) { wanted = true; known(); follow() } }))
            }
            State.HOME -> {
                if (ski == null) think() else text(R.id.map_title, ski.name)
                text(R.id.map_facts, note ?: host.fix?.takeIf { me != null }?.let(host::where) ?: "")
                profile(null)
                actions(listOfNotNull(
                    ski?.let { Action(R.string.ski_top, MAIN, name = it.top.name) { toTop(it) } },
                    Action(R.string.set_off_free, go = ::setOff),
                ))
            }
            State.POINTING -> {
                text(R.id.map_title, activity.getString(R.string.pointing_title))
                text(R.id.map_facts, activity.getString(R.string.pointing_text))
                profile(null)
                actions(listOf(Action(R.string.cancel) { point(false) }))
            }
            State.PLACE -> {
                text(R.id.map_title, "")
                text(R.id.map_facts, note ?: "")
                profile(null)
                val run = (place as? SkiPlace)?.run
                val way = (place as? WayPlace)?.way
                card.show(place!!, describe(place), maps.facts[place], listOfNotNull(
                    way?.takeIf { it.line.isNotEmpty() }?.let { PlaceCard.Act(R.string.whole_way) { ride(it) } },
                    PlaceCard.Act(R.string.route_here) { routeTo(place) }.takeIf { run == null || !slopes.shut(run) },
                    run?.let { PlaceCard.Act(if (slopes.shut(it)) R.string.is_open else R.string.is_shut) { shut(it) } },
                    PlaceCard.Act(R.string.view_from) { host.look(place) }.takeIf { run == null && way == null && maps.land.mapped(place.e, place.n) },
                    PlaceCard.Act(R.string.add_stop) { addStop(place) }.takeIf { plan != null && plan?.track == null },
                )) { choose(null) }
                actions(emptyList())
            }
            State.HIKE -> {
                hike!!
                text(R.id.map_title, hike.name)
                text(R.id.map_facts, pointed() ?: activity.getString(
                    R.string.hike_facts, date().format(Date(hike.start)), Words.distance(hike.metres), Words.time(hike.seconds / 60.0), Words.time(hike.moving / 60.0), if (hike.ski) Words.down(hike.down) else Words.climb(hike.up, hike.down)))
                profile(viewedLine)
                actions(listOfNotNull(Action(R.string.walk, MAIN, go = ::walk).takeIf { !hike.ski }, Action(R.string.export) { host.export(hike) }, Action(R.string.delete) { askToDelete(hike) }))
            }
            State.ROUTE -> {
                val p = led!!.plan
                text(R.id.route_from_name, p.from.name)
                shown(R.id.route_from_note, start == null && p.from.note != POINT && ski == null)
                text(R.id.route_to_name, p.goals.map { it.name }.let { all -> all.filterIndexed { i, name -> i == 0 || all[i - 1] != name } }.joinToString(" › "))
                val down = p.down
                text(R.id.map_title, big(Words.time(p.route.minutes()), if (down.first > 0) activity.getString(R.string.ski_sums, Words.distance(down.first), Words.down(down.second)) else activity.getString(R.string.route_sums, Words.distance(p.route.length), Words.up(p.route.climb().first))))
                text(R.id.map_facts, pointed() ?: note ?: if (p.stretches == null) "" else listOfNotNull(p.track?.name, p.whole?.title, if (p.sport == Sport.BIKE) surfaces(p.route) else marked(p)).joinToString("\n"))
                profile(p.route.takeIf { p.legs == null }, led.done) // on skis the list of lifts and pistes says more
                // On the trail people want to go, at home to look
                val there = hiking || me?.let { hypot(it.e - p.route.e[0], it.n - p.route.n[0]) < AT_START } == true || led.done != null && !led.astray
                val go = Action(R.string.set_off, if (there) MAIN else PLAIN, go = ::setOff)
                val see = Action(R.string.walk, if (there) PLAIN else MAIN, go = ::walk)
                // The land in 3D has no snow and no lifts yet
                actions(if (p.legs != null) listOf(Action(R.string.set_off, MAIN, go = ::setOff)) else if (there) listOf(go, see) else listOf(see, go), listOf(
                    Action(if (unfolded) R.string.plan_hide else R.string.plan, go = ::unfold),
                    p.track?.let { Action(R.string.delete) { askToDelete(it) } } ?: Action(R.string.add_stop) { host.search(R.string.search_stop, then = ::addStop) },
                ))
            }
            State.GOING -> {
                if (leading && led != null) {
                    text(R.id.map_title, ahead(led))
                    text(R.id.map_facts, pointed() ?: note ?: nextStop(led))
                    profile(led.plan.route, led.done)
                } else {
                    text(R.id.map_title, "")
                    text(R.id.map_facts, pointed() ?: note ?: host.fix?.takeIf { me != null }?.let(host::where) ?: "")
                    profile(recorded)
                }
                val lost = leading && led != null && me != null && (led.done == null || led.astray)
                actions(listOfNotNull(
                    Action(R.string.camera, sign = R.drawable.sign_camera, go = host::camera),
                    Action(R.string.in_3d, sign = R.drawable.sign_land, go = ::walk).takeIf { ski == null },
                    if (leading) Action(R.string.voice, sign = if (aloud()) R.drawable.sign_voice else R.drawable.sign_quiet, go = ::switchVoice) else null,
                    Action(R.string.end, STOP, R.drawable.sign_end, go = ::askToEnd),
                ), if (lost) listOf(Action(R.string.new_route, go = ::again)) else emptyList())
            }
        }
        if (unfolded && led != null) stops(led.plan)
        val way = route
        map.lead = led?.takeIf { way != null && it.astray && (leading || it.done != null) && me != null && it.away < 20_000 }?.nearest
        map.turn = led?.takeIf { leading && !it.astray }?.next()?.first?.let { way?.spot(it.at) }
        activity.findViewById<ImageButton>(R.id.map_me).let {
            it.show(if (map.following && map.ahead) R.drawable.sign_ahead else R.drawable.sign_me)
            it.setColorFilter(activity.getColor(if (map.following && me != null) R.color.gold else R.color.pale))
        }
        host.changed()
    }

    /** The first number is what people look for. */
    private fun big(first: String, rest: String): CharSequence = SpannableString("$first · $rest").apply {
        setSpan(RelativeSizeSpan(1.3f), 0, first.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        setSpan(ForegroundColorSpan(activity.getColor(android.R.color.white)), first.length, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        setSpan(StyleSpan(Typeface.NORMAL), first.length, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
    }

    /** What is left of the route and when it ends. */
    private fun ahead(led: Guide): CharSequence {
        val way = led.plan.route
        val at = led.done ?: 0.0
        if (led.reached || way.length - at < AT_END) return activity.getString(R.string.route_reached)
        val minutes = way.minutes(at)
        val arrival = DateFormat.getTimeFormat(activity).format(Date(System.currentTimeMillis() + (minutes * 60_000).toLong()))
        return big(Words.time(minutes), activity.getString(R.string.route_arrival, Words.distance(way.length - at), arrival))
    }

    private fun nextStop(led: Guide): String {
        val way = led.plan.route
        val at = led.done ?: 0.0
        val next = led.plan.stops.drop(1).firstOrNull { it.at > at + AT_END } ?: return ""
        return activity.getString(R.string.route_next, next.name, Words.distance(next.at - at), Words.time(next.minutes - way.timeAt(at)))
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

    private fun unfold() {
        unfolded = !unfolded
        refresh()
        if (!unfolded) activity.findViewById<View>(R.id.map_scroll).scrollTo(0, 0)
    }

    private var stopsFor: Plan? = null

    private fun stops(p: Plan) {
        if (stopsFor === p) return
        stopsFor = p
        val box = activity.findViewById<LinearLayout>(R.id.map_stops)
        box.removeAllViews()
        if (p.legs != null) return steps(p, p.legs, box)
        // What a ride leads on stands between the places where it changes
        val changes = ArrayDeque(p.stretches ?: emptyList())
        for (s in p.stops) {
            while (s !== p.stops[0] && changes.isNotEmpty() && changes[0].from <= s.at) ride(p, changes.removeFirst(), box)
            val far = Words.distance(s.at)
            Row(String.format(Locale.ROOT, "%d:%02d", s.minutes.toInt() / 60, s.minutes.toInt() % 60), s.name, if (s === p.stops.last() || p.stretches != null) far else activity.getString(R.string.stop_next, far, Words.color(p.colorAfter(s.at + 40))), Words.metres(s.height)) { show(p, s.at) }
                .add(box).findViewById<View>(R.id.row_sign).let { it.layoutParams = it.layoutParams.apply { width = (52 * density()).toInt() } }
        }
    }

    // --- skiing ---

    private fun sports() {
        click(R.id.sport_walk) { sport(null, false) }
        click(R.id.sport_bike) { sport(null, true) }
        click(R.id.sport_ski) { sport(maps.ski.resorts.minBy { it.away(map.e, map.n) }, false) }
        for ((id, mountain) in listOf(R.id.bike_trekking to false, R.id.bike_mountain to true)) click(id) {
            if (rides.mountain == mountain) return@click
            rides.mountain = mountain
            refresh()
            plan?.let { plan(start, it.goals) }
        }
        for ((i, b) in levels.withIndex()) {
            b.background = level(i + 1)
            b.setOnClickListener {
                if (slopes.hardest == i + 1) return@setOnClickListener
                slopes.hardest = i + 1
                refresh()
                plan?.let { plan(start, it.goals) }
            }
        }
        if (rides.on) {
            bike = maps.bike
            map.bike = bike
        }
        val kept = slopes.resort ?: return
        // In the summer the app begins on foot again
        resort = maps.ski.resorts.firstOrNull { it.id == kept && (hiking || Ski.season(today())) }
        if (resort == null) {
            slopes.resort = null
            prefs.edit { remove(ROUTE) }
        }
        map.ski(resort, slopes.shutEdges(maps.ski))
    }

    /** Skiing in a resort, or cycling or hiking without one. */
    private fun sport(new: Ski.Resort?, cycling: Boolean) {
        if (new === resort && cycling == (bike != null)) return
        known()
        val track = plan?.takeIf { it.track != null }
        bike = if (cycling) maps.bike else null
        rides.on = cycling
        map.bike = bike
        if (track == null) start = null
        tipsShown = emptyList() // those of the other sport
        tipsFor = ""
        if (new !== resort) {
            resort = new
            slopes.resort = new?.id
            map.ski(new, slopes.shutEdges(maps.ski))
        }
        refresh()
        if (new != null) show(new) else if (track != null) plan(track.from, track.goals)
    }

    private fun show(ski: Ski.Resort) = settled {
        map.frame(ski.west, ski.south, ski.east, ski.north)
        // On a small screen rather the part where the day begins, with names that can be read
        if (map.mpp > RESORT / density()) map.show((ski.base.e + ski.top.e) / 2, (ski.base.n + ski.top.n) / 2, RESORT / density())
    }

    /** Where the phone is, when that is in the resort. */
    private fun skier(): Place? = here()?.takeIf { maps.ski.network.nearest(it.e, it.n, AT_RESORT) != null }

    /** To the highest station and back to where the day began. */
    private fun toTop(ski: Ski.Resort) {
        val at = skier()?.let { h -> ski.stations.minBy { hypot(it.e - h.e, it.n - h.n) }.takeIf { hypot(it.e - h.e, it.n - h.n) < AT_STATION } }
        start = null
        plan(null, if (at === ski.top) listOf(ski.base) else listOf(ski.top, at ?: ski.base))
    }

    /** The way needs a harder piste than the skier wants. */
    private fun askHarder(level: Int, then: () -> Unit) {
        AlertDialog.Builder(activity).setMessage(activity.resources.getStringArray(R.array.harder)[level - 2])
            .setPositiveButton(activity.resources.getStringArray(R.array.allow)[level - 2]) { _, _ ->
                slopes.hardest = level
                then()
            }.setNegativeButton(R.string.cancel, null).show()
    }

    /** The skier has seen that a lift or a piste is closed, or that it is open again. */
    private fun shut(run: Run) {
        slopes.turn(run)
        map.ski(resort, slopes.shutEdges(maps.ski))
        refresh()
        val led = guide ?: return
        if (slopes.shut(run) && led.plan.legs?.none { it.run.key == run.key } != false) return
        plan(if (leading) here() ?: led.plan.from else start, led.left())
    }

    /** Warns when a lift of the route usually does not run at the time when the skier gets to it. */
    private fun late(p: Plan, legs: List<Leg>): String? {
        if (skier() == null) return null // at home people plan another day
        val now = Calendar.getInstance().let { it.get(Calendar.HOUR_OF_DAY) * 60 + it.get(Calendar.MINUTE) }
        val leg = legs.firstOrNull { l -> l.run.hours?.let { now + p.route.timeAt(l.from) !in it.first.toDouble()..it.last.toDouble() } == true } ?: return null
        return activity.getString(R.string.lift_late, leg.run.title, Words.clock(leg.run.hours!!.first), Words.clock(leg.run.hours.last))
    }

    private fun browse(page: String) {
        runCatching { activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(page))) }.onFailure { say(activity.getString(R.string.no_browser)) }
    }

    /** The colour of a piste with a light edge, when it is chosen with a gold one. */
    private fun level(color: Int) = android.graphics.drawable.StateListDrawable().apply {
        fun shape(edge: Int, width: Double) = android.graphics.drawable.InsetDrawable(board(MapPainter.PISTES[color], edge, width, 20.0), (3 * density()).toInt())
        addState(intArrayOf(android.R.attr.state_selected), shape(activity.getColor(R.color.gold), 3.0))
        addState(intArrayOf(), shape(0x50FFFFFF, 1.0))
    }

    private fun board(color: Int, edge: Int, width: Double, corner: Double) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = (corner * density()).toFloat()
        setStroke((width * density()).toInt().coerceAtLeast(1), edge)
    }

    /** One line of the itinerary with the number on its board. */
    private fun board(row: Row, color: Int, wide: Int, box: LinearLayout) = row.add(box).findViewById<TextView>(R.id.row_sign).let {
        it.layoutParams = (it.layoutParams as LinearLayout.LayoutParams).apply {
            width = (wide * density()).toInt()
            marginEnd = (10 * density()).toInt()
        }
        it.background = board(color, 0xFFFFFFFF.toInt(), 1.2, 6.0)
        it.gravity = Gravity.CENTER
        it.maxLines = 1
        it.textSize = 14f
        it.setTypeface(null, Typeface.BOLD)
        it.setPadding(0, (3 * density()).toInt(), 0, (3 * density()).toInt())
        it.setTextColor(if (color == MapPainter.TRAILS[3]) 0xFF202020.toInt() else 0xFFFFFFFF.toInt())
    }

    private fun show(p: Plan, at: Double) {
        val spot = p.route.spot(at)
        map.following = false
        map.show(spot.e, spot.n, min(map.mpp, NEAR / density()))
    }

    /** What a part of a ride leads on, with the number of the cycle route as on its boards. */
    private fun ride(p: Plan, s: Stretch, box: LinearLayout) {
        val (up, down) = p.route.climb(s.from, s.to)
        val kind = if (s.color >= 0) activity.getString(R.string.marked_trail, Words.color(s.color)).replaceFirstChar { it.uppercase() } else if (s.way != null) activity.resources.getStringArray(R.array.cycle_routes)[s.way.color] else activity.resources.getStringArray(R.array.roads)[s.kind - Bike.ROAD]
        board(Row(s.way?.ref?.takeIf { it.length < 7 } ?: " ", s.way?.name?.ifEmpty { null } ?: kind, listOfNotNull(
            kind.takeIf { s.way?.name?.isNotEmpty() == true }, Words.distance(s.metres), Words.climb(up, down).takeIf { up + down > 20 },
        ).joinToString(" · "), Words.time(p.route.timeAt(s.to) - p.route.timeAt(s.from))) { show(p, (s.from + s.to) / 2) }, MapPainter.CYCLING[if (s.color >= 0) s.color else s.way?.color ?: s.kind], 52, box)
    }

    /** "on marked trails 6 km · elsewhere 1.2 km" */
    private fun marked(p: Plan): String = listOfNotNull(
        p.known.takeIf { it > 50 }?.let { activity.getString(R.string.on_marks, Words.distance(it)) },
        (p.route.length - p.known).takeIf { it > 50 }?.let { activity.getString(R.string.off_marks, Words.distance(it)) },
    ).joinToString(" · ")

    /** "asphalt 12 km · rough surface 3 km" */
    private fun surfaces(r: Route): String = maps.bike.surfaces(r).zip(activity.resources.getStringArray(R.array.surfaces)).filter { it.first > 50 }.joinToString(" · ") { (metres, name) -> "$name ${Words.distance(metres)}" }

    /** Lifts and pistes one after another, with their numbers as on the boards. */
    private fun steps(p: Plan, legs: List<Leg>, box: LinearLayout) {
        for (l in legs) {
            val run = l.run
            val kind = if (run.lift != null) activity.resources.getStringArray(R.array.lifts)[run.lift.ordinal] else activity.resources.getStringArray(R.array.pistes)[run.color]
            val (up, down) = p.route.climb(l.from, l.to)
            board(Row(run.ref.ifEmpty { if (run.lift != null) "⇡" else "⇣" }, run.name.ifEmpty { kind }, listOfNotNull(
                kind.takeIf { run.name.isNotEmpty() }, Words.distance(l.metres), if (run.lift != null && !l.down) Words.up(up) else Words.down(down),
            ).joinToString(" · "), Words.time(p.route.timeAt(l.to) - p.route.timeAt(l.from))) { show(p, (l.from + l.to) / 2) }, MapPainter.PISTES[run.color], 42, box)
        }
    }

    /** A button under the panel; `name` is filled into its words. */
    private class Action(val words: Int, val look: Int = PLAIN, val sign: Int = 0, val name: String = "", val go: () -> Unit)

    private fun actions(first: List<Action>, more: List<Action> = emptyList()) {
        fill(activity.findViewById(R.id.map_actions), first)
        fill(activity.findViewById(R.id.map_more), more)
    }

    private fun fill(row: LinearLayout, all: List<Action>) {
        row.isVisible = all.isNotEmpty()
        while (row.childCount < all.size) row.addView(Button(activity), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        for (i in 0 until row.childCount) (row.getChildAt(i) as Button).let { b ->
            val a = all.getOrNull(i)
            b.isVisible = a != null
            if (a == null) return@let
            b.setOnClickListener { a.go() }
            val key = listOf(a.words, a.look, a.sign, a.name)
            if (b.tag == key) return@let
            b.tag = key
            b.text = activity.getString(a.words, a.name)
            b.textSize = if (a.sign != 0) 13f else 16f
            b.setTypeface(null, if (a.look == MAIN) Typeface.BOLD else Typeface.NORMAL)
            b.setTextColor(activity.getColor(if (a.look == MAIN) R.color.night else android.R.color.white))
            b.setBackgroundResource(if (a.look == MAIN) R.drawable.button_main else if (a.look == STOP) R.drawable.button_stop else R.drawable.button)
            b.setCompoundDrawablesRelativeWithIntrinsicBounds(0, a.sign, 0, 0)
            val gap = (8 * density()).toInt()
            b.setPaddingRelative(gap, if (a.sign != 0) gap else 0, gap, if (a.sign != 0) gap / 2 else 0)
        }
    }

    private fun row(id: Int, row: Row?) = activity.findViewById<View>(id).let { v ->
        if (v.isVisible != (row != null)) v.isVisible = row != null
        row?.fill(v)
        v.setOnClickListener { row?.go?.invoke() }
    }

    private fun shown(id: Int, on: Boolean) = activity.findViewById<View>(id).let { if (it.isVisible != on) it.isVisible = on }

    private fun text(id: Int, words: CharSequence) = activity.findViewById<TextView>(id).let {
        if (it.isVisible != words.isNotEmpty()) it.isVisible = words.isNotEmpty()
        it.put(words)
    }

    private fun say(words: String) = Toast.makeText(activity, words, Toast.LENGTH_LONG).show()

    private fun click(id: Int, action: () -> Unit) = activity.findViewById<View>(id).setOnClickListener { action() }

    private fun date() = SimpleDateFormat(Words.tongue.date, Locale.ENGLISH) // in Slovak it has only numbers

    private fun density() = activity.resources.displayMetrics.density.toDouble()

    companion object {
        /** Note of a place that is only a point of the map. */
        const val POINT = "."
        /** Where the places of the route are kept. */
        const val ROUTE = "route"
        /** Whether the map turns by the direction of walking. */
        const val AHEAD = "map_ahead"
        /** The mountains chosen at the first start. */
        const val RANGE = "range"

        /** Month * 100 + day. */
        fun today() = day ?: Calendar.getInstance().let { (it.get(Calendar.MONTH) + 1) * 100 + it.get(Calendar.DAY_OF_MONTH) }

        /** Another day for the tests. */
        @Volatile internal var day: Int? = null

        private const val PLAIN = 0
        private const val MAIN = 1
        private const val STOP = 2

        private const val NEAR = 12.0 // metres in a dp when a place is looked up
        private const val WALKING = 5.0 // and when the route is walked
        private const val RIDING = 7.0
        private const val SKIING = 9.0
        private const val ON_WAY = 300.0
        private const val AT_TRACK = 150.0
        private const val AT_END = 40.0 // metres
        private const val AT_START = 3000.0
        private const val AT_TRAIL = 1500.0
        private const val DAY_AWAY = 25_000.0
        private const val AT_RESORT = 400.0
        private const val RESORT = 23.0 // metres in a dp when the whole resort is shown, the numbers of pistes need it
        private const val AT_STATION = 300.0
    }
}
