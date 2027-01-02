package io.github.lubod.ahoypeaks

import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.core.view.isVisible
import java.time.Instant
import java.time.LocalDate
import java.time.format.TextStyle
import java.util.Locale

/** A page over the map with a title and lines under it: the menu, the maps of the mountains and the weather. */
class Paper(private val activity: ComponentActivity) {
    private val page: ScrollView = activity.findViewById(R.id.menu_page)
    private val list: LinearLayout = activity.findViewById(R.id.menu_list)
    private var leave: (() -> Unit)? = null
    /** Who has filled the page. */
    var owner: Any? = null
        private set
    val open: Boolean get() = page.isVisible

    init {
        activity.findViewById<View>(R.id.menu_back).setOnClickListener { back() }
    }

    /** `leave` opens the page before this one; without it the map is under it. */
    fun show(owner: Any, title: String, leave: (() -> Unit)? = null, fill: (LinearLayout) -> Unit) {
        this.owner = owner
        this.leave = leave
        activity.findViewById<TextView>(R.id.menu_name).put(title)
        list.removeAllViews()
        fill(list)
        page.scrollTo(0, 0)
        page.isVisible = true
    }

    fun back() = leave?.invoke() ?: close()

    fun close() {
        page.isVisible = false
        owner = null
    }
}

private fun LinearLayout.words(text: String, heading: Boolean = false) = addView(TextView(context).apply {
    this.text = text
    textSize = if (heading) 17f else 14f
    setTextColor(context.getColor(if (heading) R.color.gold else R.color.soft))
    val gap = (4 * resources.displayMetrics.density).toInt()
    setPadding(gap, if (heading) 4 * gap else 2 * gap, gap, gap)
})

/** The detailed maps of the mountains: what is in the phone and what can be downloaded. */
class PacksPage(private val activity: ComponentActivity, private val paper: Paper, private val packs: Packs, private val fetch: (Range) -> Unit) {
    private val rows = HashMap<Range, View>()

    /** What the line says under the name of the range and what a press on it does. */
    private fun row(range: Range): Row {
        val size = packs[range].megabytes
        val trouble = packs.trouble?.takeIf { it.first == range }?.second
        val busy = packs.loading == range || packs.waits(range)
        return Row(
            if (packs.has(range)) "✓" else "↓", activity.getString(range.title),
            when {
                packs.loading == range -> activity.getString(R.string.pack_going, (packs.got / 1_000_000).toInt(), size)
                packs.waits(range) -> activity.getString(R.string.pack_waits)
                trouble != null -> activity.getString(words(trouble))
                packs.old(range) -> activity.getString(R.string.pack_old, size)
                packs.has(range) -> activity.getString(R.string.pack_here, size)
                else -> activity.getString(R.string.pack_size, size)
            },
            activity.getString(if (busy) R.string.stop else if (packs.old(range)) R.string.update else if (packs.has(range)) R.string.delete else R.string.download),
        ) { press(range) }
    }

    private fun press(range: Range) = when {
        packs.loading == range || packs.waits(range) -> packs.stop(range)
        packs.has(range) && !packs.old(range) -> {
            AlertDialog.Builder(activity).setMessage(activity.getString(R.string.pack_delete, activity.getString(range.title)))
                .setPositiveButton(R.string.delete) { _, _ -> packs.delete(range) }.setNegativeButton(R.string.close, null).show()
            Unit
        }
        else -> fetch(range)
    }

    /** The same line as in the list for the panel of the map; null when there is nothing to offer. */
    fun offer(range: Range): Row? {
        val shown = packs.loading ?: range
        if (packs.has(shown) && packs.loading == null) return null
        val row = row(shown)
        return Row(row.sign, activity.getString(R.string.pack_offer, row.name), row.small, row.right, row.go)
    }

    fun show(leave: (() -> Unit)?) = paper.show(this, activity.getString(R.string.packs_title), leave) { list ->
        list.words(activity.getString(R.string.packs_text))
        for (r in Range.entries) rows[r] = row(r).add(list).also { it.findViewById<TextView>(R.id.row_right).setTextColor(activity.getColor(R.color.gold)) }
    }

    fun refresh() {
        // The lines stay the same views, otherwise a finger on one of them would lose it
        if (paper.owner === this) for ((r, view) in rows) row(r).fill(view)
    }

    companion object {
        fun words(trouble: Packs.Trouble): Int = when (trouble) {
            Packs.Trouble.OFFLINE -> R.string.pack_offline
            Packs.Trouble.SERVER -> R.string.pack_server
            Packs.Trouble.SPACE -> R.string.pack_space
        }
    }
}

/** The weather on the summits and under them for the next days. */
class WeatherPage(private val activity: ComponentActivity, private val paper: Paper, private val weather: Weather) {
    private var range = Range.TATRY
    private var spot: Spot? = null
    private var leave: (() -> Unit)? = null

    private fun sky(sky: Sky) = activity.resources.getStringArray(R.array.skies)[sky.ordinal]

    private fun wind(v: Double) = activity.getString(R.string.wind, Words.tens(v))

    /** The weather now for the panel of the map: on the first summit of the range. */
    fun now(range: Range, go: () -> Unit): Row? {
        weather.ask(range)
        val now = Instant.now()
        val spot = weather.spots.first { it.range == range }
        val hour = weather.of(spot, now)?.at(now) ?: return null
        return Row(hour.sky.sign, "${spot.name} ${Words.warmth(hour.warmth)}", "${sky(hour.sky)}, ${wind(hour.wind)}", activity.getString(R.string.forecast), go)
    }

    fun show(range: Range, leave: (() -> Unit)?) {
        this.leave = leave
        if (this.range != range) spot = null
        this.range = range
        fill()
    }

    fun refresh() {
        if (paper.owner === this) fill()
    }

    private fun fill() {
        weather.ask(range)
        val here = weather.spots.filter { it.range == range }
        val spot = spot ?: here.first().also { spot = it }
        paper.show(this, activity.getString(R.string.weather_title, activity.getString(range.title)), leave) { list ->
            list.addView(HorizontalScrollView(activity).apply {
                isHorizontalScrollBarEnabled = false
                addView(LinearLayout(activity).also { row ->
                    for (s in here) row.addView((activity.layoutInflater.inflate(R.layout.chip, row, false) as Button).apply {
                        text = s.name
                        isSelected = s == spot
                        setOnClickListener {
                            this@WeatherPage.spot = s
                            fill()
                        }
                    })
                })
            })
            val now = Instant.now()
            val forecast = weather.of(spot, now)
            list.words("${spot.name}, ${activity.getString(R.string.above_sea, Words.metres(spot.height))}")
            if (forecast == null) list.words(activity.getString(R.string.weather_none))
            else {
                val today = now.atZone(Forecast.ZONE).toLocalDate()
                for ((day, parts) in forecast.parts(now, DAYS).groupBy { it.day }) {
                    list.words(name(day, today), true)
                    for (p in parts) row(p).add(list).let {
                        it.isClickable = false
                        it.background = null
                    }
                }
                val made = forecast.made.atZone(Forecast.ZONE)
                list.words(activity.getString(R.string.weather_source, name(made.toLocalDate(), today).lowercase(), "%d:%02d".format(Locale.ROOT, made.hour, made.minute)))
            }
            Row("△", activity.getString(R.string.avalanches), activity.getString(R.string.avalanches_small), "›") { browse(activity, AVALANCHES) }.add(list)
            for (r in Range.entries) if (r != range) Row("", activity.getString(R.string.weather_title, activity.getString(r.title)), "", "›") { show(r, leave) }.add(list)
        }
    }

    private fun name(day: LocalDate, today: LocalDate): String = when (day) {
        today -> activity.getString(R.string.today)
        today.plusDays(1) -> activity.getString(R.string.tomorrow)
        else -> day.dayOfWeek.getDisplayName(TextStyle.FULL_STANDALONE, Locale.forLanguageTag(activity.getString(R.string.language))).replaceFirstChar { it.uppercase() }
    }

    private fun row(p: Forecast.Part): Row {
        val low = Words.warmth(p.low)
        val high = Words.warmth(p.high)
        val water = when {
            p.water < 0.1 -> null
            p.water < 1 -> activity.getString(R.string.little_water)
            else -> activity.getString(R.string.water, Math.round(p.water).toInt())
        }
        return Row(
            // The sun does not shine at night
            if (p.part == 0 && p.sky <= Sky.PARTLY) "🌙" else p.sky.sign, "${p.part * 6}–${p.part * 6 + 6}${Words.GAP}h · ${sky(p.sky)}",
            listOfNotNull(water, wind(p.wind), activity.getString(R.string.feels, Words.warmth(p.feels).replace("${Words.GAP}°C", "°")).takeIf { p.feels < p.low - 2 }).joinToString(" · "),
            if (low == high) low else activity.getString(R.string.from_to, low.substringBefore(Words.GAP), high),
        ) {}
    }

    companion object {
        private const val DAYS = 4
        private const val AVALANCHES = "https://www.laviny.sk/"

        fun browse(activity: ComponentActivity, address: String) {
            runCatching { activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address))) }
                .onFailure { android.widget.Toast.makeText(activity, R.string.no_browser, android.widget.Toast.LENGTH_LONG).show() }
        }
    }
}
