package io.github.lubod.ahoypeaks

import kotlin.math.abs

/** What differs between the languages of the app and cannot be written into strings.xml. */
abstract class Tongue(
    /** As in the addresses of Wikipedia. */
    val code: String,
    /** How the voices of the phone call the language. */
    val voices: List<String>,
    val comma: Char,
    val thousands: Char,
    /** From the north clockwise, shortly and in full. */
    val sides: List<String>,
    val wholeSides: List<String>,
    /** Colours of the marks, numbered as in network.dat. */
    val colors: List<String>,
    /** The colours in the sentence "go along the … trail". */
    val along: List<String>,
    /** For SimpleDateFormat. */
    val date: String,
    private val months: List<String>,
) {
    /** The way behind a turn, as the rest of the sentence "in 100 m …". */
    abstract fun turn(t: Turn): String
    /** The same where a lift or a piste begins. */
    abstract fun ski(t: Turn, run: Run): String
    /** The same for the bike. */
    abstract fun ride(t: Turn, s: Stretch): String
    /** Where the bike goes on: "along the red cycle route 5571". */
    abstract fun riding(s: Stretch): String
    /** Distances and times as the voice should read them, without abbreviations. */
    abstract fun metres(n: Int): String
    abstract fun kilometres(whole: Int): String
    abstract fun kilometres(whole: Int, tenths: Int): String
    abstract fun time(hours: Int, minutes: Int): String
    /** A note of places.tsv, which are in Slovak. */
    open fun note(note: String): String = note

    /** A day of a year, month * 100 + day. */
    fun day(d: Int): String = "${d % 100}${months[d / 100 - 1]}"
}

object English : Tongue(
    "en", listOf("en", "eng"), '.', ',',
    listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW"),
    listOf("north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"),
    listOf("red", "blue", "green", "yellow"), listOf("red", "blue", "green", "yellow"),
    "d MMM yyyy", listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec").map { "\u00A0$it" },
) {
    override fun turn(t: Turn): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "left" else "right"
        val trail = "the ${colors[t.color]} trail"
        return when {
            t.fork -> "keep $side on $trail"
            abs(a) < 30 -> "straight on along $trail"
            abs(a) < 55 -> "slightly $side on $trail"
            abs(a) < 130 -> "$side on $trail"
            t.goal != null && abs(a) > 150 -> "back along $trail"
            else -> "sharp $side on $trail"
        }
    }

    override fun ski(t: Turn, run: Run): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "left" else "right"
        val name = run.title
        return when {
            run.lift != null -> "take the ${LIFTS[run.lift.ordinal]} $name" + if (t.down) " down" else ""
            t.fork -> "keep $side and stay on $name"
            else -> (if (t.off) "get off and " else "") + (if (abs(a) < 30) "go straight on to" else if (abs(a) > 150) "turn back onto" else "turn $side onto") + " the ${LEVELS[run.color]} piste $name"
        }.trim()
    }

    private fun cycle(s: Stretch) = "the " + (if (s.color >= 0) "${colors[s.color]} trail" else s.way?.let { "${if (it.color < 4) colors[it.color] + " " else ""}cycle route ${Words.said(it)}".trim() } ?: ROADS[s.kind - Bike.ROAD])

    override fun riding(s: Stretch) = if (s.kind == Bike.NONE) OFF else "along ${cycle(s)}"

    override fun ride(t: Turn, s: Stretch): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "left" else "right"
        val way = if (s.kind == Bike.NONE) ", $OFF" else (if (t.stays) " along " else " onto ") + cycle(s)
        return when {
            t.fork -> "keep $side$way"
            abs(a) < 30 -> "straight on$way"
            abs(a) < 55 -> "slightly $side$way"
            abs(a) < 130 -> "$side$way"
            t.goal != null && abs(a) > 150 -> "back$way"
            else -> "sharp $side$way"
        }
    }

    private const val OFF = "off the ways on the map"
    private val ROADS = listOf("road", "track", "path", "cycleway")
    private val LIFTS = listOf("gondola", "funicular", "chairlift", "drag lift", "moving carpet")
    private val LEVELS = listOf("very easy", "blue", "red", "black")

    private fun count(n: Int, one: String) = if (n == 1) "1 $one" else "$n ${one}s"

    override fun metres(n: Int) = count(n, "metre")
    override fun kilometres(whole: Int) = count(whole, "kilometre")
    override fun kilometres(whole: Int, tenths: Int) = "$whole.$tenths kilometres"
    override fun time(hours: Int, minutes: Int) =
        listOfNotNull(if (hours > 0) count(hours, "hour") else null, if (minutes > 0) count(minutes, "minute") else null).joinToString(" and ")

    override fun note(note: String) = NOTES[note] ?: note

    private val NOTES = mapOf(
        Maps.POST to "Signpost",
        "Obec" to "Village",
        "Mesto" to "Town",
        "Časť mesta" to "Part of a town",
        "Východisko túr" to "Trailhead",
        "Vyhliadka" to "Viewpoint",
        "Rozhľadňa" to "Lookout tower",
        "Vodná plocha" to "Lake or reservoir",
        "Hrad alebo zámok" to "Castle",
        "Zrúcanina" to "Ruin",
        "Kláštor" to "Monastery",
        "Útulňa" to "Shelter",
        "Zaujímavosť" to "Sight",
        "Sprístupnená jaskyňa" to "Cave open to visitors",
        "Chata na hrebeni pod vrcholom Chopku" to "Hut on the ridge below the top of Chopok",
        "Chata pod Ďumbierom" to "Hut below Ďumbier",
        "Chata pri Piatich Spišských plesách" to "Hut at the Five Spiš Tarns",
        "Chata pri ruinách kartuziánskeho kláštora" to "Hut by the ruins of a Carthusian monastery",
        "Druhý najvyšší štít Slovenska" to "Second highest peak of Slovakia",
        "Horský hotel pri Velickom plese" to "Mountain hotel at Velické pleso",
        "Kaňon Hnilca" to "Canyon of the Hnilec",
        "Koniec rokliny, zostup cez Kláštorisko" to "End of the gorge, way down over Kláštorisko",
        "Mostík na konci Prielomu Hornádu" to "Footbridge at the end of the Hornád Canyon",
        "Najnavštevovanejšia roklina, vstup len zdola" to "The most visited gorge, entry only from below",
        "Najstaršia chata vo Vysokých Tatrách" to "The oldest hut of the High Tatras",
        "Najvyššie položená chata na Slovensku" to "The highest hut of Slovakia",
        "Najvyšší vodopád Slovenského raja" to "The highest waterfall of the Slovak Paradise",
        "Najvyšší vrchol Nízkych Tatier" to "Highest peak of the Low Tatras",
        "Najvyšší vrchol Slovenska" to "Highest peak of Slovakia",
        "Najvyšší vrchol so značenou trasou" to "Highest peak with a marked trail",
        "Najväčšie a najhlbšie pleso slovenských Tatier" to "The largest and deepest tarn of the Slovak Tatras",
        "Náhorná planina, sedačková lanovka z Dediniek" to "Plateau, chairlift from Dedinky",
        "Národný vrchol Slovenska" to "National mountain of Slovakia",
        "Pamiatka svetového dedičstva UNESCO" to "UNESCO World Heritage Site",
        "Sedlo s reťazami medzi Studenými dolinami" to "Pass with chains between the Cold Valleys",
        "Skalná vyhliadka nad údolím Hornádu" to "Rock viewpoint above the Hornád valley",
        "Vrchol na hlavnom hrebeni, lanovky z oboch strán" to "Peak on the main ridge, cable cars from both sides",
        "Vrchol s vysielačom, pod ním prameň Hrona" to "Peak with a transmitter, the source of the Hron below it",
        "Vstup do Kláštorskej rokliny" to "Entrance to the Kláštorská gorge",
        "Vstup do Zejmarskej rokliny" to "Entrance to the Zejmarská gorge",
        "Vstup do najdlhšej rokliny" to "Entrance to the longest gorge",
        "Vstup do rokliny Kyseľ" to "Entrance to the Kyseľ gorge",
        "Vstup do rokliny Piecky" to "Entrance to the Piecky gorge",
        "Vstup k Závojovému vodopádu" to "Way to the Veil Waterfall",
        "Vyhliadkový štít nad Poľským hrebeňom" to "Peak with a view above Poľský hrebeň",
        "Východisko do Suchej Belej a Prielomu Hornádu" to "Trailhead for Suchá Belá and the Hornád Canyon",
        "Východisko na východe Slovenského raja" to "Trailhead in the east of the Slovak Paradise",
        "Začiatok Prielomu Hornádu" to "Beginning of the Hornád Canyon",
    )
}

object Slovak : Tongue(
    "sk", listOf("sk", "slk"), ',', '\u00A0',
    listOf("S", "SV", "V", "JV", "J", "JZ", "Z", "SZ"),
    listOf("sever", "severovýchod", "východ", "juhovýchod", "juh", "juhozápad", "západ", "severozápad"),
    listOf("červená", "modrá", "zelená", "žltá"), listOf("červenej", "modrej", "zelenej", "žltej"),
    "d. M. yyyy", (1..12).map { ". $it." },
) {
    /** "vľavo po modrej" */
    override fun turn(t: Turn): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "vľavo" else "vpravo"
        val way = "po ${along[t.color]}"
        return when {
            t.fork -> "drž sa $side, $way"
            abs(a) < 30 -> "rovno $way"
            abs(a) < 55 -> "mierne $side $way"
            abs(a) < 130 -> "$side $way"
            t.goal != null && abs(a) > 150 -> "späť $way"
            else -> "ostro $side $way"
        }
    }

    /** "vľavo na modrú zjazdovku 5 Turistická" */
    override fun ski(t: Turn, run: Run): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "vľavo" else "vpravo"
        val name = run.title
        return when {
            run.lift != null -> "nastúp na ${LIFTS[run.lift.ordinal]} $name" + if (t.down) " smerom dole" else ""
            t.fork -> "drž sa $side, zostaň na $name"
            else -> (if (t.off) "vystúp a choď " else "") + (if (abs(a) < 30) "rovno" else if (abs(a) > 150) "späť" else side) + " na ${LEVELS[run.color]} zjazdovku $name"
        }.trim()
    }

    override fun riding(s: Stretch) = if (s.kind == Bike.NONE) OFF else "po " + (if (s.color >= 0) along[s.color] else s.way?.let { "${if (it.color < 4) along[it.color] + " " else ""}cyklotrase ${Words.said(it)}".trim() } ?: ALONG[s.kind - Bike.ROAD])

    /** "vľavo na červenú cyklotrasu 5571" */
    override fun ride(t: Turn, s: Stretch): String {
        val a = Math.toDegrees(t.angle)
        val side = if (a < 0) "vľavo" else "vpravo"
        val way = if (t.stays || t.fork || s.kind == Bike.NONE) riding(s) else "na " + (s.way?.let { "${if (it.color < 4) ONTO[it.color] + " " else ""}cyklotrasu ${Words.said(it)}".trim() } ?: ROADS[s.kind - Bike.ROAD])
        return when {
            t.fork -> "drž sa $side, $way"
            abs(a) < 30 -> "rovno $way"
            abs(a) < 55 -> "mierne $side $way"
            abs(a) < 130 -> "$side $way"
            t.goal != null && abs(a) > 150 -> "späť $way"
            else -> "ostro $side $way"
        }
    }

    private const val OFF = "mimo ciest na mape"
    private val ONTO = listOf("červenú", "modrú", "zelenú", "žltú")
    private val ROADS = listOf("cestu", "lesnú či poľnú cestu", "chodník", "cyklochodník")
    private val ALONG = listOf("ceste", "lesnej či poľnej ceste", "chodníku", "cyklochodníku")
    private val LIFTS = listOf("kabínku", "pozemnú lanovku", "sedačku", "vlek", "pás")
    private val LEVELS = listOf("ľahkú", "modrú", "červenú", "čiernu")

    private fun count(n: Int, one: String, few: String, many: String) = "$n " + if (n == 1) one else if (n in 2..4) few else many

    override fun metres(n: Int) = "$n metrov"
    override fun kilometres(whole: Int) = count(whole, "kilometer", "kilometre", "kilometrov")
    override fun kilometres(whole: Int, tenths: Int) = "$whole,$tenths kilometra"
    override fun time(hours: Int, minutes: Int) = listOfNotNull(
        if (hours > 0) count(hours, "hodinu", "hodiny", "hodín") else null,
        if (minutes > 0) count(minutes, "minútu", "minúty", "minút") else null,
    ).joinToString(" a ")
}
