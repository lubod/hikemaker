package io.github.lubod.ahoypeaks

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.concurrent.Executors
import kotlin.math.max

/** What falls from the sky, the worst last: the forecast of a part of a day is called by the worst hour. */
enum class Sky(val sign: String) {
    CLEAR("☀️"), FAIR("🌤️"), PARTLY("⛅"), CLOUDY("☁️"), FOG("🌫️"), RAIN("🌧️"), SLEET("🌨️"), SNOW("❄️"), THUNDER("⛈️");

    companion object {
        /** From the codes of MET Norway, for example "lightrainshowersandthunder_day". */
        fun of(code: String): Sky = when {
            "thunder" in code -> THUNDER
            "snow" in code -> SNOW
            "sleet" in code -> SLEET
            "rain" in code -> RAIN
            "fog" in code -> FOG
            "partly" in code -> PARTLY
            "cloudy" in code -> CLOUDY
            "fair" in code -> FAIR
            else -> CLEAR
        }
    }
}

/** A place with a forecast; the list is weather.tsv, the server knows the same places. */
class Spot(val id: String, val range: Range, val name: String, val height: Int) {
    companion object {
        fun read(list: String): List<Spot> = list.lines().filter { it.isNotBlank() && it[0] != '#' }.map { line -> line.split('\t').let { Spot(it[0], Range.valueOf(it[1].uppercase()), it[2], it[3].toInt()) } }
    }
}

class Forecast(val made: Instant, val hours: List<Hour>) {
    /** Temperatures in °C, wind in km/h, rain or melted snow in mm during `span` hours. */
    class Hour(val time: Instant, val span: Int, val warmth: Double, val feels: Double, val wind: Double, val water: Double, val sky: Sky)

    /** A part of a day: 0 night, 1 morning, 2 afternoon, 3 evening. */
    class Part(val day: LocalDate, val part: Int, val low: Double, val high: Double, val feels: Double, val wind: Double, val water: Double, val sky: Sky)

    fun at(now: Instant): Hour? = hours.lastOrNull { it.time <= now && it.time.plus(it.span.toLong(), ChronoUnit.HOURS) > now } ?: hours.firstOrNull { it.time > now && it.time < now.plus(2, ChronoUnit.HOURS) }

    /** What is left of today and the next `days` days. */
    fun parts(now: Instant, days: Int): List<Part> {
        val today = now.atZone(ZONE).toLocalDate()
        return hours.filter { it.time.plus(it.span.toLong(), ChronoUnit.HOURS) > now }
            .groupBy { h -> h.time.atZone(ZONE).let { it.toLocalDate() to it.hour / 6 } }
            .filter { it.key.first <= today.plusDays(days.toLong()) }
            .map { (key, all) -> Part(key.first, key.second, all.minOf { it.warmth }, all.maxOf { it.warmth }, all.minOf { it.feels }, all.maxOf { it.wind }, all.sumOf { it.water }, all.maxOf { it.sky }) }
    }

    companion object {
        val ZONE: ZoneId = ZoneId.of("Europe/Bratislava")

        fun read(json: String): Forecast {
            val p = JSONObject(json).getJSONObject("properties")
            val series = p.getJSONArray("timeseries")
            val times = (0 until series.length()).map { Instant.parse(series.getJSONObject(it).getString("time")) }
            val hours = times.indices.mapNotNull { i ->
                val data = series.getJSONObject(i).getJSONObject("data")
                val now = data.getJSONObject("instant").getJSONObject("details")
                // Later days have only one line for six hours
                val next = if (i + 1 < times.size && times[i].until(times[i + 1], ChronoUnit.HOURS) == 1L) 1 else 6
                val then = data.optJSONObject("next_${next}_hours") ?: return@mapNotNull null
                val warmth = now.getDouble("air_temperature")
                Hour(times[i], next, warmth, now.optDouble("apparent_air_temperature", warmth), now.getDouble("wind_speed") * 3.6,
                    then.optJSONObject("details")?.optDouble("precipitation_amount", 0.0) ?: 0.0, Sky.of(then.getJSONObject("summary").getString("symbol_code")))
            }
            return Forecast(Instant.parse(p.getJSONObject("meta").getString("updated_at")), hours)
        }
    }
}

/** Forecasts from the server of the app, the same files for everybody. The last ones stay for the time without a signal. Called on the main thread. */
class Weather(private val folder: File, val spots: List<Spot>, private val server: String) {
    private class Kept(val forecast: Forecast, val read: Long)

    private val kept = HashMap<Spot, Kept>()
    private val opened = HashSet<Spot>() // whose files are being read
    private val read = HashSet<Spot>() // and whose have been
    private val asked = HashMap<Spot, Long>()
    private val worker = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    var onChange: () -> Unit = {}

    private fun file(spot: Spot) = File(folder, "${spot.id}.json")

    /** The forecast from the file comes a moment later, by onChange. */
    private fun kept(spot: Spot): Kept? {
        if (opened.add(spot)) worker.execute {
            val old = file(spot).takeIf { it.exists() }?.let { f -> runCatching { Kept(Forecast.read(f.readText()), f.lastModified()) }.getOrNull() }
            main.post {
                read.add(spot)
                if (old != null) kept.putIfAbsent(spot, old)
                onChange()
            }
        }
        return kept[spot]
    }

    /** The last known forecast unless it is too old to be of any use. */
    fun of(spot: Spot, now: Instant = Instant.now()): Forecast? = kept(spot)?.forecast?.takeIf { it.made > now.minus(3, ChronoUnit.DAYS) && it.at(now) != null }

    /** Reads new forecasts when those in the phone are older than an hour. It may be called as often as the page is drawn. */
    fun ask(range: Range) {
        for (spot in spots) {
            if (spot.range != range || System.currentTimeMillis() - (kept(spot)?.read ?: 0) < FRESH || spot !in read) continue
            val last = asked[spot]
            if (last != null && SystemClock.elapsedRealtime() - last < AGAIN) continue
            asked[spot] = SystemClock.elapsedRealtime()
            worker.execute {
                val new = runCatching { load(spot).let { text -> Forecast.read(text).also { file(spot).apply { parentFile!!.mkdirs() }.writeText(text) } } }
                new.onFailure { android.util.Log.i("AhoyPeaks", "No forecast for ${spot.id}: $it") }
                main.post {
                    new.getOrNull()?.let {
                        kept[spot] = Kept(it, System.currentTimeMillis())
                        onChange()
                    }
                }
            }
        }
    }

    private fun load(spot: Spot): String {
        val line = URL("$server/weather/${spot.id}.json").openConnection() as HttpURLConnection
        try {
            line.connectTimeout = 10_000
            line.readTimeout = 15_000
            line.setRequestProperty("User-Agent", Packs.AGENT)
            if (line.responseCode != 200) throw IOException("${line.responseCode}")
            return line.inputStream.use { String(it.readBytes()) }
        } finally {
            line.disconnect()
        }
    }

    companion object {
        private const val FRESH = 3_600_000L
        private const val AGAIN = 120_000L

        @Volatile internal var shared: Weather? = null

        fun of(context: Context): Weather = shared ?: synchronized(this) {
            val app = context.applicationContext
            shared ?: Weather(File(app.cacheDir, "weather"), Spot.read(app.assets.open("weather.tsv").use { String(it.readBytes()) }), BuildConfig.SERVER).also { shared = it }
        }
    }
}
