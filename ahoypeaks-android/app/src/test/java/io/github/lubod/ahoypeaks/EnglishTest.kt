package io.github.lubod.ahoypeaks

import android.Manifest
import android.content.Context
import android.location.LocationManager
import android.view.View
import android.widget.TextView
import androidx.core.view.isVisible
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowDialog
import org.robolectric.shadows.ShadowTextToSpeech
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** The app in English, its main language: nothing may be left in Slovak but names of places and trails. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "en-rUS-w400dp-h880dp-xhdpi")
class EnglishTest : Phone() {
    private fun texts(folder: String): Map<String, String> = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/res/$folder/strings.xml")).documentElement.let { root ->
        (0 until root.childNodes.length).mapNotNull { root.childNodes.item(it) as? Element }.associate { it.getAttribute("name") to it.textContent }
    }

    @Test
    fun bothLanguagesSayTheSame() {
        val english = texts("values")
        val slovak = texts("values-sk")
        assertEquals(slovak.keys, english.keys - setOf("app_name", "privacy_link"))
        val holes = Regex("%\\d\\\$[sd]")
        for ((name, text) in slovak) assertEquals(name, holes.findAll(text).map { it.value }.sorted().toList(), holes.findAll(english.getValue(name)).map { it.value }.sorted().toList())
        // ÚGKK is the office that measures the heights, Jasná a ski resort
        for ((name, text) in english) assertFalse("$name: $text", Regex("[áäčďéíĺľňóôŕšťúýž]").containsMatchIn(text.replace("Jasná", "")))
        Words.use(activity)
        for (note in (Data.maps.places.map { it.note } + Maps.POST).toSet() - "") assertTrue("the note $note", Words.tongue.note(note) != note)
    }

    /** What is told in Slovak is told in English too, without Slovak sentences and with the same numbers. */
    @Test
    fun everyStoryIsInEnglish() {
        val facts = Data.maps.facts
        Words.use(activity.createConfigurationContext(android.content.res.Configuration(activity.resources.configuration).apply { setLocale(java.util.Locale.forLanguageTag("sk")) }))
        assertEquals(Slovak, Words.tongue)
        val slovak = Data.places.filter { facts.has(it) }.associateWith { facts[it]!! }
        Words.use(activity)
        assertTrue("${slovak.size}", slovak.size > 2000)
        val left = Regex("(?<![\\p{L}„“\"])(je|sú|sa|ktor[ýáé]|približne|alebo|nachádza|leží|medzi|staršie|zriedkavo|či|ako|tiež|aj|niekde)(?!\\p{L})")
        for ((p, before) in slovak) {
            val s = facts[p]
            assertTrue("${p.name} is not in English", facts.has(p) && s != null)
            assertTrue("${s!!.title}: ${s.parts}", s.short.length > 10 && s.parts.none { (head, body) -> body.isEmpty() || "|" in head + body || "{{" in body || "[[" in body || "<" in body })
            if (s.wiki === English) continue
            assertEquals(before.title, s.title)
            assertFalse("${s.title}: ${s.spoken}", left.containsMatchIn(s.spoken))
            // Years stay; a turn of centuries becomes "around 1400"
            val years = Regex("(?<![\\d,.])1[2-9]\\d\\d(?![\\d,.]\\d|\\d|s)")
            for (year in years.findAll(s.spoken)) if (!year.value.endsWith("00")) assertTrue("${s.title}: ${year.value}", year.value in before.spoken)
        }
    }

    @Test
    fun numbersAndDirections() {
        Words.use(activity)
        assertEquals("2,655\u00A0m", Words.metres(2655))
        assertEquals("6.3\u00A0km", Words.distance(6310.0))
        assertEquals("SW", Words.side(Math.toRadians(225.0)))
        assertEquals("south-west", Words.wholeSide(Math.toRadians(225.0)))
        assertEquals("200 metres", Words.saidDistance(203.0))
        assertEquals("1 kilometre", Words.saidDistance(1000.0))
        assertEquals("3.4 kilometres", Words.saidDistance(3400.0))
        assertEquals("1 hour and 20 minutes", Words.saidTime(81.0))
        assertEquals("15\u00A0Jun", Words.tongue.day(615))
    }

    @Test
    fun wayThroughTheApp() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(app.getSystemService(Context.LOCATION_SERVICE) as LocationManager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("sk", java.util.Locale.forLanguageTag("sk-SK"), 500, 100, false, emptySet()))
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("in", java.util.Locale.forLanguageTag("en-IN"), 500, 100, false, emptySet()))
        ShadowTextToSpeech.addVoice(android.speech.tts.Voice("us", java.util.Locale.US, 300, 100, false, emptySet()))
        begin(null)
        assertEquals("Where do you go hiking?", title)
        mapPicture("en_start")
        action("Slovak Paradise")
        waitFor("the ideas") { page().tipsShown.isNotEmpty() }
        shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(300))
        mapPicture("en_home")
        click(R.id.map_menu)
        picture("en_menu")
        click(R.id.menu_back)

        val way = RouteTest.route(RouteTest.place("Podlesok"), RouteTest.place("Kláštorisko"))!!
        fun walk(metres: Double) = way.spot(metres).let { Utm.toDegrees(it.e, it.n) }.let { (lat, lon) -> gps(lat, lon, 15_000) }
        walk(0.0)
        waitFor("the position") { map.me != null }
        search("gerlachovsky stit")
        assertTrue("${card(R.id.card_facts).text}", card(R.id.card_facts).text.startsWith("Highest peak of Slovakia, 2,655\u00A0m a.s.l."))
        assertTrue(card(R.id.card_story_text).text.startsWith("Gerlachovský štít (translated into English as Gerlachov Peak"))
        mapPicture("en_peak")
        click(R.id.card_story)
        picture("en_story", ShadowDialog.getLatestDialog().window!!.decorView)
        press(android.app.AlertDialog.BUTTON_POSITIVE)
        // Only the Slovak Wikipedia has this one, it is translated
        search("rainerova chata")
        assertTrue(card(R.id.card_story_text).text.startsWith("Rainerova chata (1,301"))
        mapPicture("en_translated_story")

        search("klastorisko")
        action("Route here")
        waitFor("the route") { text(R.id.route_from_name) == "My position" && title.contains("km") }
        mapPicture("en_route")
        action("Set off")
        press(android.app.AlertDialog.BUTTON_POSITIVE) // the agreement
        press(android.app.AlertDialog.BUTTON_NEGATIVE) // the advice about the battery
        service = Robolectric.buildService(RecordService::class.java).create().startCommand(0, 1)
        waitFor("the service") { RecordService.recorder != null && RecordService.guide != null }
        walk(5.0)
        waitFor("the voice") { ShadowTextToSpeech.getLastTextToSpeechInstance() != null }
        shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).onInitListener?.onInit(android.speech.tts.TextToSpeech.SUCCESS)
        for (i in 1..9) walk(5.0 + i * 15)
        mapPicture("en_navigation")
        val speech = shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance())
        assertTrue(speech.spokenTextList.toString(), speech.spokenTextList.any { it.startsWith("It is ") && it.contains(" kilometres to the goal, about ") && it.endsWith(" trail.") })
        assertEquals("us", ShadowTextToSpeech.getLastTextToSpeechInstance().voice.name)
        val strip = page().next()!!
        assertTrue(strip, Regex(".* (In|Now) .* trail").matches(strip))
        // Ends the hike and looks at the English words of the end
        action("End")
        picture("en_end", ShadowDialog.getLatestDialog().window!!.decorView)
        press(android.app.AlertDialog.BUTTON_NEGATIVE)
    }
}
