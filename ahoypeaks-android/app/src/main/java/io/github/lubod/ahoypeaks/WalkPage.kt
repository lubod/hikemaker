package io.github.lubod.ahoypeaks

import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.core.view.isVisible
import kotlin.math.hypot

/** The page with the 3D walk: the route can be walked through as in a game, and while navigating it shows where the phone is. */
class WalkPage(private val activity: ComponentActivity, private val maps: Maps, private val onClose: () -> Unit) {
    private val page: View = activity.findViewById(R.id.walk_page)
    private val place: FrameLayout = activity.findViewById(R.id.walk_place)
    val signs: SignsView = activity.findViewById(R.id.walk_signs)
    private val profile: ProfileView = activity.findViewById(R.id.walk_profile)
    private val main = Handler(Looper.getMainLooper())
    private var view: WalkView? = null
    private var guide: Guide? = null
    private var line: Line? = null
    private var title = ""
    private var resumed = true
    private var me: MapView.Me? = null
    private var course: Double? = null
    var walker: Walker? = null
        private set
    val open: Boolean get() = walker != null

    init {
        click(R.id.walk_close) { close() }
        click(R.id.walk_play) { change { it.play(!it.playing) } }
        click(R.id.walk_speed) { change { w -> w.times = Walker.SPEEDS.let { it[(it.indexOf(w.times) + 1) % it.size] } } }
        for ((i, id) in CAMERAS.withIndex()) click(id) { change { it.camera(BACK[i]) } }
        click(R.id.walk_me) { change { w -> if (w.live) line?.let { w.jump(w.at) } ?: w.put(w.e, w.n) else follow(w) } }
        profile.onPoint = { spot -> if (spot != null) change { it.jump(spot.at) } }
        signs.onStick = { x, y ->
            change(false) {
                it.stickX = x
                it.stickY = y
            }
        }
        signs.onDrag = { dx, dy -> change(false) { it.drag(-dx * 1.6 / signs.width.coerceAtLeast(1), -dy * 1.6 / signs.width.coerceAtLeast(1)) } }
        signs.onPinch = { f -> change { it.pinch(1.0 / f) } }
        signs.onPlace = { p ->
            maps.facts[p]?.let { Facts.show(activity, p, it) } ?: Toast.makeText(activity, if (p.height > 0) "${p.name}, ${Words.metres(p.height)}" else p.name, Toast.LENGTH_SHORT).show()
        }
    }

    private fun click(id: Int, action: () -> Unit) = activity.findViewById<View>(id).setOnClickListener { action() }

    private fun change(texts: Boolean = true, what: (Walker) -> Unit) {
        val w = walker ?: return
        synchronized(w) { what(w) }
        view?.touch()
        if (texts) refresh()
    }

    private fun camera(w: Walker) = if (w.wanted < 2) 0 else if (w.wanted < 40) 1 else 2

    /** Along a route or a recorded hike from its start, or freely from a place. With `live` the person is where the phone is. */
    fun start(name: String, along: Line?, led: Guide?, e: Double, n: Double, live: Boolean, facing: Double = 0.0) {
        close(false)
        title = name
        line = along
        guide = led
        val w = Walker(along, e, n) { x, y -> maps.land.covers(x, y) }
        if (along == null) w.camera(Walker.DRONE)
        walker = w
        w.face(if (live) facing else w.view)
        if (live) follow(w) else w.playing = along != null
        page.isVisible = true
        profile.line = along
        profile.isVisible = along != null
        signs.show(emptyList())
        view = WalkView(activity, maps, w, along).also {
            it.onMarks = { marks, person -> signs.show(marks, person) }
            it.onTrouble = {
                close()
                Toast.makeText(activity, R.string.walk_trouble, Toast.LENGTH_LONG).show()
            }
            place.addView(it, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            if (resumed) it.onResume()
        }
        main.post(tick)
    }

    private fun follow(w: Walker) {
        val at = me ?: return
        w.follow(at.e, at.n, course)
    }

    fun onFix(at: MapView.Me?, course: Double?) {
        me = at
        this.course = course
        val w = walker ?: return
        if (w.live) synchronized(w) { follow(w) }
        refresh()
    }

    /** The route has changed while the page was open, for example after the way was lost. */
    fun lead(led: Guide?) {
        val w = walker ?: return
        if (led != null && guide != null && led.plan !== guide!!.plan && w.live) start(title, led.plan.route, led, w.e, w.n, true, w.view)
    }

    fun close(told: Boolean = true) {
        if (!open) return
        main.removeCallbacks(tick)
        view?.close()
        place.removeAllViews()
        view = null
        walker = null
        line = null
        guide = null
        page.isVisible = false
        if (told) onClose()
    }

    fun pause() {
        resumed = false
        view?.onPause()
        main.removeCallbacks(tick)
    }

    fun resume() {
        resumed = true
        view?.onResume()
        if (open) main.post(tick)
    }

    private val tick = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            if (!open) return
            refresh()
            main.postDelayed(this, 200)
        }
    }

    private fun refresh() {
        val w = walker ?: return
        val panel = activity.findViewById<View>(R.id.walk_panel)
        val beside = panel.width < page.width * 0.9
        val height = page.height.coerceAtLeast(1)
        view?.covered = if (beside) 0.0 else panel.height / height.toDouble()
        signs.bottomInset = if (beside) 0 else panel.height
        signs.leftInset = if (beside) panel.width else 0
        activity.findViewById<View>(R.id.walk_close).let { signs.buttons.set(it.left.toFloat(), it.top.toFloat(), it.right.toFloat(), it.bottom.toFloat()) }
        val l = line
        val h = w.h // not from the maps, this must not wait for them
        val high = if (h.isNaN()) null else activity.getString(R.string.above_sea, Words.metres(h.toInt()))
        text(R.id.walk_title, when {
            view?.ready == false -> activity.getString(R.string.walk_loading)
            w.free || l == null -> maps.near(w.e, w.n, 3000.0)?.let { (p, d) -> if (d < 40) p.name else "${p.name} ${Words.distance(d)}" } ?: title
            w.live && guide != null && guide!!.done != null -> RecordService.way(activity, guide!!)
            w.finished -> activity.getString(R.string.walk_end)
            else -> guide?.plan?.turns?.firstOrNull { it.at > w.at + 1 }?.let { t ->
                if (t.last) "⚑ ${title}" else RecordService.way(activity, t, t.at - w.at)
            } ?: title
        })
        text(R.id.walk_facts, listOfNotNull(
            if (l != null && !w.free) activity.getString(R.string.walk_done, Words.distance(w.at), Words.distance(l.length)) else null,
            high,
            (l as? Route)?.takeIf { !w.free }?.let { activity.getString(R.string.walk_left, Words.time(it.minutes(w.at))) },
        ).joinToString(" · "))
        profile.done = if (l == null || w.free) null else w.at
        activity.findViewById<View>(R.id.walk_play).isVisible = l != null
        activity.findViewById<View>(R.id.walk_speed).isVisible = l != null && !w.live
        activity.findViewById<View>(R.id.walk_me).isVisible = me != null
        text(R.id.walk_play, activity.getString(if (w.playing) R.string.walk_pause else if (w.free) R.string.walk_back else R.string.walk_play))
        text(R.id.walk_speed, activity.getString(R.string.walk_speed, w.times))
        text(R.id.walk_close, activity.getString(if (l == null) R.string.back_to_map else if (RecordService.recorder != null) R.string.back_to_hike else if (l is Route) R.string.back_to_route else R.string.back))
        for ((i, id) in CAMERAS.withIndex()) activity.findViewById<Button>(id).isSelected = i == camera(w)
        activity.findViewById<Button>(R.id.walk_me).isSelected = w.live
    }

    private fun text(id: Int, value: String) = activity.findViewById<TextView>(id).let { if (it.text.toString() != value) it.text = value }

    private companion object {
        val CAMERAS = intArrayOf(R.id.walk_eyes, R.id.walk_behind, R.id.walk_drone)
        val BACK = listOf(0.0, Walker.CHASE, Walker.DRONE)
    }
}
