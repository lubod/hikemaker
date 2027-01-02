package io.github.lubod.ahoypeaks

import android.os.Looper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.time.Instant
import java.time.LocalDate

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = android.app.Application::class)
class WeatherTest {
    @get:Rule val place = TemporaryFolder()
    private val text = File("src/test/resources/chopok.json").readText()
    private val spots = Spot.read(File("src/main/assets/weather.tsv").readText())

    @Test
    fun readsTheForecast() {
        val f = Forecast.read(text)
        assertEquals(Instant.parse("2027-01-02T09:19:29Z"), f.made)
        val now = f.at(Instant.parse("2027-01-02T11:20:00Z"))!!
        assertEquals(-6.2, now.warmth, 0.01)
        assertEquals(-11.1, now.feels, 0.01)
        assertEquals(4.6 * 3.6, now.wind, 0.01)
        assertEquals(Sky.SNOW, now.sky)
        assertNull(f.at(Instant.parse("2027-02-01T00:00:00Z")))
        // Every hour of the next days belongs to one part of a day, in the time of the mountains
        val parts = f.parts(Instant.parse("2027-01-02T12:30:00Z"), 4)
        assertEquals(LocalDate.of(2027, 1, 2), parts[0].day)
        assertEquals("13:30 there is the afternoon", 2, parts[0].part)
        assertEquals(List(18) { (it + 2) / 4 to (it + 2) % 4 }, parts.map { (it.day.toEpochDay() - parts[0].day.toEpochDay()).toInt() to it.part })
        for (p in parts) assertTrue("${p.day} ${p.part}", p.low <= p.high && p.feels <= p.high && p.wind in 0.0..200.0 && p.water in 0.0..60.0)
        // Water is not counted twice where the hours end and the six hours begin
        val hours = f.hours
        for ((a, b) in hours.zipWithNext()) assertEquals("after ${a.time}", b.time, a.time.plusSeconds(a.span * 3600L))
    }

    @Test
    fun knowsTheSky() {
        for ((code, sky) in listOf("clearsky_day" to Sky.CLEAR, "fair_night" to Sky.FAIR, "partlycloudy_day" to Sky.PARTLY, "cloudy" to Sky.CLOUDY, "fog" to Sky.FOG, "lightrainshowers_day" to Sky.RAIN,
            "heavysleet" to Sky.SLEET, "lightsnowshowers_night" to Sky.SNOW, "snowandthunder" to Sky.THUNDER)) assertEquals(code, sky, Sky.of(code))
    }

    @Test
    fun everyRangeHasSummitAndValley() {
        for (r in Range.entries) {
            val here = spots.filter { it.range == r }
            assertTrue("$r", here.size >= 2)
            assertTrue("the highest first in $r", here[0].height == here.maxOf { it.height })
            for (s in here) assertTrue(s.name, Data.places.any { it.name == s.name && kotlin.math.abs(it.height - s.height) < 5 })
        }
        assertEquals(spots.size, spots.map { it.id }.toSet().size)
    }

    @Test
    fun asksTheServerAndKeepsTheAnswer() {
        val folder = place.newFolder()
        File(folder, "chopok.json").writeText(text)
        val server = Served(folder)
        val cache = File(place.root, "cache")
        val weather = Weather(cache, spots, server.address)
        var told = 0
        weather.onChange = { told++ }
        val chopok = spots.first { it.id == "chopok" }
        val now = Instant.parse("2027-01-02T11:20:00Z")
        assertNull(weather.of(chopok, now))
        fun waitFor(ready: () -> Boolean) {
            val end = System.currentTimeMillis() + 10_000
            while (!ready()) {
                assertTrue("no answer", System.currentTimeMillis() < end)
                shadowOf(Looper.getMainLooper()).idle()
                Thread.sleep(5)
            }
        }
        // The page asks with every drawing, the server is asked once
        waitFor {
            weather.ask(Range.NIZKE_TATRY)
            weather.of(chopok, now) != null && server.asked.size >= 4
        }
        repeat(20) {
            weather.ask(Range.NIZKE_TATRY)
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(2)
        }
        assertEquals("only the places of the range, whatever the position", listOf("chopok.json 0", "donovaly.json 0", "jasna.json 0", "kralova_hola.json 0"), server.asked.sorted())
        assertTrue("the files and one answer: $told", told in 5..6)
        assertEquals(Sky.SNOW, weather.of(chopok, now)!!.at(now)!!.sky)
        // Without a signal the last one is there, until it is of no use
        server.close()
        val later = Weather(cache, spots, server.address)
        waitFor { later.of(chopok, now) != null }
        assertEquals(-6.2, later.of(chopok, now)!!.at(now)!!.warmth, 0.01)
        assertNull(later.of(chopok, Instant.parse("2027-01-06T11:20:00Z")))
    }
}
