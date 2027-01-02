package io.github.lubod.ahoypeaks

import android.app.AlertDialog
import android.content.SharedPreferences
import android.text.Editable
import android.text.TextWatcher
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.Switch
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.core.content.edit
import androidx.core.view.isVisible
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.hypot

/** Lines made by the list as they are needed. */
private class Rows(private val activity: ComponentActivity, private val list: ListView) : ArrayAdapter<Row>(activity, R.layout.row) {
    init {
        list.adapter = this
        list.setOnItemClickListener { _, _, i, _ -> getItem(i)?.go?.invoke() }
    }

    override fun getView(position: Int, old: View?, parent: ViewGroup): View =
        (old ?: activity.layoutInflater.inflate(R.layout.row, parent, false)).also { getItem(position)!!.fill(it) }

    fun show(rows: List<Row>) {
        setNotifyOnChange(false)
        clear()
        addAll(rows)
        notifyDataSetChanged()
        list.setSelection(0)
    }
}

/** Search for a place on a whole page, with its kind, height and distance: many peaks have the same name. */
class SearchPage(private val activity: ComponentActivity, private val maps: Maps) {
    private val page: View = activity.findViewById(R.id.search_page)
    private val field: EditText = activity.findViewById(R.id.search)
    private val rows = Rows(activity, activity.findViewById(R.id.search_list))
    private var chips: List<Button> = emptyList()
    private var resort: Ski.Resort? = null
    private var bike: Bike? = null
    private val ofResort by lazy { maps.ski.resorts.associateWith { r -> r.stations + r.runs.map { it.place } + maps.places.filter { it.kind == Kind.HUT && r.away(it.e, it.n) == 0.0 } } }
    private val all by lazy { (maps.places.filter { maps.land.mapped(it.e, it.n) && (it.kind != Kind.PEAK || it.alone > 150) } + maps.posts) }
    private val known by lazy { all.sortedByDescending { if (it.note == Maps.POST) 0 else (if (it.note.isEmpty()) 0 else 4000) + (if (it.kind == Kind.PEAK) it.height else 1500) } }

    private var chip = 0
    private var extra: List<Row> = emptyList()
    private var near = Utm.Point(0.0, 0.0)
    private var here = false
    private var starts = false
    private var then: (Place) -> Unit = {}
    var found: List<Place> = emptyList()
        private set

    val open: Boolean get() = page.isVisible

    /** Gets thousands of names ready in the background, so that the first letter does not wait for them. */
    fun prepare() = known.forEach { it.plain }

    init {
        activity.findViewById<View>(R.id.search_back).setOnClickListener { close() }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable) = fill()
        })
    }

    private fun chips(names: Int) {
        val row = activity.findViewById<LinearLayout>(R.id.search_chips)
        row.removeAllViews()
        chips = activity.resources.getStringArray(names).mapIndexed { i, words ->
            (activity.layoutInflater.inflate(R.layout.chip, row, false) as Button).also {
                it.text = words
                it.setOnClickListener {
                    chip = i
                    fill()
                }
                row.addView(it)
            }
        }
    }

    /**
     * `near` is where the nearest places are looked for; `here` tells that the person stands there, so the distances make sense.
     * With `starts` it offers trailheads until somebody writes something else, with `resort` only what is in it, with `bike` also cycle routes.
     */
    fun show(hint: Int, near: Utm.Point, here: Boolean, starts: Boolean, resort: Ski.Resort?, bike: Bike?, extra: List<Row>, then: (Place) -> Unit) {
        if (chips.isEmpty() || this.resort !== resort || this.bike !== bike) chips(if (resort != null) R.array.ski_chips else if (bike != null) R.array.bike_chips else R.array.chips)
        this.resort = resort
        this.bike = bike
        this.near = near
        this.here = here
        this.starts = starts
        this.extra = extra.map { r -> Row(r.sign, r.name, r.small, r.right) { close(); r.go() } }
        this.then = then
        chip = 0
        field.setHint(hint)
        field.setText("")
        page.isVisible = true
        fill()
        field.requestFocus()
        field.post { keyboard().showSoftInput(field, 0) }
    }

    fun close() {
        if (!open) return
        keyboard().hideSoftInputFromWindow(field.windowToken, 0)
        field.clearFocus()
        page.isVisible = false
    }

    private fun keyboard() = activity.getSystemService(InputMethodManager::class.java)

    private fun fits(p: Place) = when (if (bike != null && chip > 0) chip - 1 else chip) {
        1 -> p.kind == Kind.PEAK
        2 -> p.kind == Kind.HUT
        3 -> p.kind == Kind.WATER
        4 -> maps.facts.has(p)
        else -> true
    }

    private fun fits(p: Place, run: Run?) = when (chip) {
        1 -> p is SkiPlace && run == null
        2 -> run?.lift != null
        3 -> run != null && run.lift == null
        4 -> p.kind == Kind.HUT
        else -> true
    }

    /** Stations, lifts and pistes by what is written on their boards. */
    private fun inResort(resort: Ski.Resort, wanted: String): List<Place> = ofResort.getValue(resort).filter { fits(it, (it as? SkiPlace)?.run) && (wanted.isEmpty() || wanted in it.plain) }.let { all ->
        if (wanted.isNotEmpty()) all.sortedByDescending { it.plain.startsWith(wanted) }
        else all.sortedWith(compareBy({ (it as? SkiPlace)?.run != null }, { (it as? SkiPlace)?.run?.lift == null }, { if (it is SkiPlace && it.run != null) number(it.run.ref) else far(it) }, { it.name }))
    }

    /** 1, 1a, 2, 10: by the number, lifts by their letter first. */
    private fun number(ref: String): Double = (Regex("\\d+").find(ref)?.value?.toDouble() ?: 999.0) + if (ref.isNotEmpty() && ref[0].isLetter()) (ref[0] - 'A') * 100.0 else 0.0

    /** Cycle routes by what is on their boards or in their names, the nearest first. */
    private fun cycling(bike: Bike, wanted: String): List<Place> = bike.ways.filter { wanted.isEmpty() || wanted in it.places[0].plain || wanted in Place.plain(it.about) }
        .sortedWith(compareBy({ !it.places[0].plain.startsWith(wanted) }, { it.away(near.e, near.n) })).map { it.nearest(near.e, near.n) }

    private fun far(p: Place) = hypot(p.e - near.e, p.n - near.n)

    private fun fill() {
        for ((i, c) in chips.withIndex()) c.isSelected = i == chip
        val wanted = Place.plain(field.text.toString().trim())
        val skiing = resort
        val cycling = bike
        found = if (skiing != null) inResort(skiing, wanted)
        else if (cycling != null && (chip == 1 || chip == 0 && wanted.isNotEmpty() && wanted.all { it.isDigit() })) cycling(cycling, wanted)
        else if (wanted.isEmpty()) all.filter { it.note != Maps.POST && (it.kind != Kind.PEAK || it.alone > 300) && fits(it) && (!starts || chip != 0 || it.kind == Kind.START) }.sortedBy(::far).take(100)
        else known.filter { wanted in it.plain && fits(it) && (cycling == null || it.note != Maps.POST) }.sortedByDescending { it.plain.startsWith(wanted) }.take(200) + if (cycling != null && chip == 0) cycling(cycling, wanted).take(50) else emptyList()
        rows.show((if (wanted.isEmpty() && chip == 0) extra else emptyList()) + found.map { p ->
            Row(if (p.note == Maps.POST) "•" else p.sign, p.name, PlaceCard.facts(activity, p), if (here) Words.distance(far(p)) else "") {
                close()
                then(p)
            }
        })
        activity.findViewById<View>(R.id.search_nothing).isVisible = found.isEmpty()
    }
}

/** The recorded hikes. */
class HikesPage(private val activity: ComponentActivity, private val tracks: Tracks, private val pick: () -> Unit, private val follow: (Track) -> Unit, private val open: (Hikes.Saved) -> Unit) {
    private val page: View = activity.findViewById(R.id.hikes_page)
    private val rows = Rows(activity, activity.findViewById(R.id.hikes_list))
    private val sports = listOf(null, R.string.by_bike, R.string.by_ski) // in the order of Sport

    init {
        activity.findViewById<View>(R.id.hikes_gpx).setOnClickListener { pick() }
    }

    fun show(on: Boolean) {
        page.isVisible = on
        if (!on) return
        val kept = tracks.all()
        val all = RecordService.hikes(activity).all()
        val date = SimpleDateFormat(Words.tongue.date, Locale.ENGLISH) // in Slovak it has only numbers
        val sums = activity.findViewById<TextView>(R.id.hikes_sums)
        sums.isVisible = all.isNotEmpty() || kept.isEmpty()
        sums.put(
            if (all.isEmpty()) activity.getString(R.string.no_hikes)
            else activity.getString(R.string.hikes_sums, Words.distance(all.sumOf { it.metres }), Words.time(all.sumOf { it.seconds } / 60.0), Words.up(all.sumOf { if (it.ski) 0.0 else it.up })),
        )
        val ways = kept.map { t -> Row("⚑", t.name, listOfNotNull(date.format(Date(t.time)), R.string.by_bike.takeIf { t.sport == Sport.BIKE }?.let(activity::getString)).joinToString(" · "), Words.distance(t.metres)) { tracks.get(t.id)?.let(follow) } }
        fun title(words: Int) = Row("", "", activity.getString(words)) {}
        rows.show((if (ways.isEmpty()) emptyList() else listOf(title(R.string.tracks)) + ways + if (all.isEmpty()) emptyList() else listOf(title(R.string.tracks_hikes))) + all.map { h -> Row("", h.name, listOfNotNull(date.format(Date(h.start)), Words.time(h.seconds / 60.0), sports[h.sport.ordinal]?.let(activity::getString)).joinToString(" · "), Words.distance(h.metres)) { open(h) } })
    }
}

/** Settings and help. */
class MenuPage(private val activity: ComponentActivity, private val paper: Paper, private val prefs: SharedPreferences, private val host: Host) {
    interface Host {
        /** The detailed maps; `leave` opens the menu again. */
        fun packs(leave: () -> Unit)
        fun weather(leave: () -> Unit)
        fun chooseNames()
        /** How exact the position and the compass are now. */
        fun accuracy(): String
        fun about()
        /** A switch has been moved. */
        fun switched()
    }

    fun show(): Unit = paper.show(this, activity.getString(R.string.menu_title)) { list ->
        list.item(R.string.packs_title, R.string.packs_small) { host.packs(::show) }
        list.item(R.string.weather, R.string.weather_small) { host.weather(::show) }
        list.switch(R.string.voice_switch, R.string.voice_small, RecordService.ALOUD, true)
        list.switch(R.string.turn_switch, R.string.turn_small, MapPage.AHEAD, false)
        list.item(R.string.names_which, R.string.names_small, host::chooseNames)
        list.item(R.string.howto) { tell(R.string.howto, activity.getString(R.string.howto_text)) }
        list.item(R.string.accuracy) { tell(R.string.accuracy, host.accuracy()) }
        list.item(R.string.about, 0, host::about)
    }

    private fun LinearLayout.item(name: Int, small: Int = 0, go: () -> Unit) {
        Row("", activity.getString(name), if (small == 0) "" else activity.getString(small), "›", go).add(this)
    }

    private fun LinearLayout.switch(name: Int, small: Int, key: String, first: Boolean) {
        val button = Switch(activity).apply {
            isChecked = prefs.getBoolean(key, first)
            isClickable = false // the whole line is the switch
            isFocusable = false
        }
        val row = Row("", activity.getString(name), activity.getString(small)) {
            button.toggle()
            prefs.edit { putBoolean(key, button.isChecked) }
            host.switched()
        }.add(this)
        (row as ViewGroup).addView(button)
    }

    private fun tell(title: Int, words: String) {
        AlertDialog.Builder(activity).setTitle(title).setMessage(words).setPositiveButton(R.string.close, null).show()
    }
}
