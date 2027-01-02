package io.github.lubod.ahoypeaks

import android.content.SharedPreferences
import androidx.core.content.edit
import java.nio.ByteBuffer
import kotlin.math.hypot

enum class Lift { CABIN, FUNICULAR, CHAIR, DRAG, BELT }

/** A lift or a piste with everything that belongs to it. `color` is its level, or one of the numbers of Ski. */
class Run(
    val ref: String, val name: String, val lift: Lift?, val color: Int,
    /** Minutes of the day when the lift usually runs. */ val hours: IntRange?,
    val edges: IntArray, val metres: Double, val resort: Int, top: Place, bottom: Place, middle: Place,
) {
    /** A piste is gone down whole, to a lift people come from below. */
    val goals: List<Place> get() = if (lift == null) listOf(top, bottom) else listOf(bottom)

    /** "5 Turistická" */
    val title = "$ref $name".trim()
    val key get() = "$ref $name"
    val top = Place(Kind.START, title, top.e, top.n, top.ground, null, 0.0, "")
    val bottom = Place(Kind.START, title, bottom.e, bottom.n, bottom.ground, null, 0.0, "")
    val place = SkiPlace(title, middle.e, middle.n, middle.ground, this)
}

/** A station, or the middle of a lift or a piste. */
class SkiPlace(name: String, e: Double, n: Double, ground: Double, val run: Run? = null) : Place(Kind.START, name, e, n, ground, null, 0.0, "") {
    override val sign get() = if (run == null) "●" else if (run.lift != null) "⇡" else "⇣"
}

/** A part of a route on one lift or piste, in metres from the start. */
class Leg(val run: Run, val from: Double, val to: Double, /** By a lift to its lower station. */ val down: Boolean = false) {
    val metres get() = to - from
}

/** Lifts and pistes of ski resorts. Made by tools/build_ski.py. */
class Ski(data: ByteArray) {
    class Resort(val id: String, val name: String, val page: String, val stations: List<SkiPlace>, val runs: List<Run>, base: String, top: String, val west: Double, val south: Double, val east: Double, val north: Double) {
        /** Where a day usually begins, and the highest place to go to. */
        val base = stations.first { it.name == base }
        val top = stations.first { it.name == top }

        /** Metres from the resort, zero in it. */
        fun away(e: Double, n: Double) = hypot(maxOf(west - e, e - east, 0.0), maxOf(south - n, n - north, 0.0))
    }

    /** The whole width of a piste; points from Network.EAST and NORTH. */
    class Surface(val level: Int, val e: FloatArray, val n: FloatArray) {
        private val west = e.min()
        private val east = e.max()
        private val south = n.min()
        private val north = n.max()
        fun touches(w: Double, s: Double, e: Double, n: Double) = west + Network.EAST <= e && east + Network.EAST >= w && south + Network.NORTH <= n && north + Network.NORTH >= s
    }

    val network: Network
    val resorts: List<Resort>
    /** Of every edge, null for a way on foot. */
    val runs: Array<Run?>
    /** Those with a name. */
    val all: List<Run>
    val surfaces: List<Surface>

    init {
        val b = ByteBuffer.wrap(data)
        network = Network(ByteArray(b.int).also { b.get(it) }, Sport.SKI)
        val heads = ByteArray(b.short.toInt()).also { b.get(it) }.toString(Charsets.UTF_8).lines().map { it.split('\t') }
        surfaces = List(b.int) {
            val level = b.get().toInt()
            val size = b.short.toInt() and 0xFFFF
            var x = b.int - Network.EAST.toInt()
            var y = b.int - Network.NORTH.toInt()
            val e = FloatArray(size)
            val n = FloatArray(size)
            for (i in 0 until size) {
                if (i > 0) {
                    x += b.short
                    y += b.short
                }
                e[i] = x.toFloat()
                n[i] = y.toFloat()
            }
            Surface(level, e, n)
        }
        runs = arrayOfNulls(network.edges)
        for ((text, edges) in (0 until network.edges).groupBy { network.name(it) }) {
            if (text.isEmpty()) continue
            val made = run(text.split('\t'), edges.toIntArray(), heads.indexOfFirst { h -> network.e[network.first[edges[0]]] + Network.EAST in h[7].toDouble()..h[9].toDouble() })
            for (k in edges) runs[k] = made
        }
        all = runs.filterNotNull().distinct().filter { it.title.isNotEmpty() }
        resorts = heads.mapIndexed { i, h ->
            val stations = network.posts.subList(h[5].toInt(), h[6].toInt()).map { SkiPlace(it.name, it.e, it.n, network.nearest(it.e, it.n, 30.0)?.h ?: 0.0) }
            Resort(h[0], h[1], h[4], stations, all.filter { it.resort == i }, h[2], h[3], h[7].toDouble(), h[8].toDouble(), h[9].toDouble(), h[10].toDouble())
        }
    }

    private fun run(f: List<String>, edges: IntArray, resort: Int): Run {
        val points = edges.flatMap { network.first[it] until network.first[it + 1] }
        fun place(i: Int) = Place(Kind.START, "", network.e[i] + Network.EAST, network.n[i] + Network.NORTH, network.h[i].toDouble(), null, 0.0, "")
        val long = edges.maxBy { k -> network.first[k + 1] - network.first[k] }
        val lift = if (f[0] == "L") Lift.entries[f[3].toInt()] else null
        val hours = if (lift != null && f[4].isNotEmpty()) f[4].toInt()..f[5].toInt() else null
        val top = place(points.maxBy { network.h[it] })
        val bottom = place(points.minBy { network.h[it] })
        // Lifts have few points, their middle may lie between two of them
        val middle = if (lift == null) place((network.first[long] + network.first[long + 1]) / 2) else
            Place(Kind.START, "", (top.e + bottom.e) / 2, (top.n + bottom.n) / 2, (top.ground + bottom.ground) / 2, null, 0.0, "")
        return Run(f[1], f[2], lift, if (lift != null) LIFT else f[3].toInt(), hours, edges, edges.sumOf { length(it) }, resort, top, bottom, middle)
    }

    private fun length(k: Int) = (network.first[k] until network.first[k + 1] - 1).sumOf { hypot(network.e[it + 1] - network.e[it], network.n[it + 1] - network.n[it]).toDouble() }

    /** The lift or piste at a place of the map. */
    fun at(e: Double, n: Double, near: Double): Run? = (0 until network.edges).filter { runs[it]?.title?.isNotEmpty() == true && network.touches(it, e - near, n - near, e + near, n + near) }
        .mapNotNull { k -> network.nearestOn(k, e, n, near)?.let { runs[k]!! to it.away } }.minByOrNull { it.second }?.first

    /** The lifts and pistes of a route. Short pieces that only join them belong to what comes after them. */
    fun legs(r: Route): List<Leg> {
        class Part(val run: Run?, val from: Double, var to: Double, val down: Boolean)
        val parts = ArrayList<Part>()
        for (i in 1 until r.size) {
            val run = runs[r.edgeAt(i)]
            val down = run?.lift != null && r.h[i] < r.h[i - 1]
            if (parts.isNotEmpty() && parts.last().run === run && parts.last().down == down) parts.last().to = r.at[i] else parts.add(Part(run, r.at[i - 1], r.at[i], down))
        }
        val kept = ArrayList<Leg>()
        for (p in parts) {
            val run = p.run ?: continue
            val last = kept.lastOrNull()
            if (last?.run === run && last.down == p.down) kept[kept.size - 1] = Leg(run, last.from, p.to, p.down)
            else if (p.to - p.from > if (run.title.isEmpty()) 150 else if (run.lift != null) 20 else 60) kept.add(Leg(run, p.from, p.to, p.down))
        }
        // No gaps between them: whoever gets off a lift is on the way to the next one
        return kept.mapIndexed { i, l -> Leg(l.run, if (i == 0) 0.0 else kept[i - 1].to, if (i == kept.lastIndex) r.length else l.to, l.down) }
    }

    companion object {
        /** Kinds of edges behind the levels of pistes: very easy, blue, red, black. */
        const val LIFT = 4
        const val WALK = 5
        /** Months with skiing. */
        fun season(day: Int) = day >= 1115 || day <= 430
    }
}

/** What the skier wants: the hardest piste, and the lifts and pistes that are closed today. Nobody publishes that, so they say it themselves. */
class Slopes(private val prefs: SharedPreferences) {
    var hardest: Int
        get() = prefs.getInt(HARDEST, 2)
        set(value) = prefs.edit { putInt(HARDEST, value) }

    /** The resort whose map is open, null on foot. */
    var resort: String?
        get() = prefs.getString(RESORT, null)
        set(value) = prefs.edit { putString(RESORT, value) }

    private fun closed(): Set<String> = if (prefs.getInt(DAY, 0) == MapPage.today()) prefs.getStringSet(SHUT, null) ?: emptySet() else emptySet()

    fun shut(run: Run) = run.key in closed()

    fun turn(run: Run) = prefs.edit {
        val all = closed()
        putStringSet(SHUT, if (run.key in all) all - run.key else all + run.key)
        putInt(DAY, MapPage.today())
    }

    /** How much longer every edge seems. */
    fun dear(ski: Ski, hardest: Int = this.hardest): FloatArray {
        val closed = closed()
        return FloatArray(ski.network.edges) { k ->
            val run = ski.runs[k]
            // A harder piece in an easier piste counts as a hard one
            if (run != null && (run.key in closed || run.lift == null && maxOf(run.color, ski.network.color(k)) > hardest)) Network.CLOSED_TODAY else 1f
        }
    }

    /** Numbers of the edges that are closed today. */
    fun shutEdges(ski: Ski): Set<Int> = closed().let { all -> if (all.isEmpty()) emptySet() else ski.all.filter { it.key in all }.flatMap { it.edges.toList() }.toSet() }

    private companion object {
        const val RESORT = "ski_resort"
        const val HARDEST = "ski_hardest"
        const val SHUT = "ski_shut"
        const val DAY = "ski_shut_day"
    }
}
