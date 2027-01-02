package io.github.lubod.ahoypeaks

import android.content.Context
import android.util.AttributeSet
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.isVisible

/** The panel at the lower edge. It leaves a part of the picture above it free; what does not fit can be scrolled. */
class Sheet @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : LinearLayout(context, attrs) {
    /** The greatest part of the page it may cover. */
    var limit = 0.62f
        set(value) {
            if (field != value) requestLayout()
            field = value
        }

    /** Less than that when the map matters more than the list under it. */
    var part = 1f
        set(value) {
            if (field != value) requestLayout()
            field = value
        }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
        super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec((MeasureSpec.getSize(heightMeasureSpec) * if (limit == 1f) 1f else limit * part).toInt(), MeasureSpec.AT_MOST))
}

/** What is known about a place, with the things to do there. It looks the same on the map and in the camera. */
class PlaceCard(private val view: View) {
    /** A button with its words and what it does. */
    class Act(val words: Int, val go: () -> Unit)

    private fun <T : View> find(id: Int): T = view.findViewById(id)

    var isVisible by view::isVisible

    fun show(place: Place, facts: String, story: Facts.Story?, acts: List<Act>, close: () -> Unit) {
        isVisible = true
        find<TextView>(R.id.card_title).put("${place.sign} ${place.name}".takeIf { place.note != MapPage.POINT } ?: place.name)
        find<TextView>(R.id.card_facts).put(facts)
        find<View>(R.id.card_story).let {
            it.isVisible = story != null
            it.setOnClickListener { _ -> story?.let { s -> Facts.show(view.context, place, s) } }
        }
        find<TextView>(R.id.card_story_text).put(story?.short ?: "")
        find<View>(R.id.card_close).setOnClickListener { close() }
        for ((i, id) in intArrayOf(R.id.card_main, R.id.card_second, R.id.card_third).withIndex()) find<TextView>(id).let { b ->
            val act = acts.getOrNull(i)
            b.isVisible = act != null
            if (act != null) {
                b.put(view.context.getString(act.words))
                b.setOnClickListener { act.go() }
            }
        }
    }

    companion object {
        /** "Hut, 2,015 m a.s.l." */
        fun facts(context: Context, p: Place): String {
            if (p is SkiPlace) return facts(context, p)
            if (p is WayPlace) return listOfNotNull(
                context.resources.getStringArray(R.array.cycle_routes)[p.way.color] + ", " + context.getString(R.string.cycle_long, Words.distance(p.way.metres)), p.way.about.takeIf { it.isNotEmpty() },
            ).joinToString("\n")
            val kind = if (p.note.isEmpty() || p.note == MapPage.POINT) context.resources.getStringArray(R.array.kind_names)[p.kind.ordinal] else Words.tongue.note(p.note)
            return when {
                p.note == MapPage.POINT -> if (p.height > 0) context.getString(R.string.above_sea, Words.metres(p.height)) else ""
                p.height > 0 -> context.getString(R.string.place_facts, kind, Words.metres(p.height))
                else -> kind
            }
        }

        /** "Red piste · 1.6 km · ↓ 420 m" */
        private fun facts(context: Context, p: SkiPlace): String {
            val run = p.run ?: return context.getString(R.string.place_facts, context.getString(R.string.station), Words.metres(p.height))
            val drop = run.top.ground - run.bottom.ground
            return listOfNotNull(
                if (run.lift != null) context.resources.getStringArray(R.array.lifts)[run.lift.ordinal] else context.resources.getStringArray(R.array.pistes)[run.color],
                Words.distance(run.metres), if (run.lift != null) Words.up(drop) else Words.down(drop),
                run.hours?.let { context.getString(R.string.lift_hours, Words.clock(it.first), Words.clock(it.last)) },
            ).joinToString(" · ")
        }
    }
}

/** A line of a list, see layout/row.xml. */
class Row(val sign: String, val name: String, val small: String = "", val right: String = "", val go: () -> Unit) {
    fun fill(view: View) {
        fun put(id: Int, words: String) = view.findViewById<TextView>(id).let {
            it.isVisible = words.isNotEmpty()
            it.put(words)
        }
        put(R.id.row_sign, sign)
        put(R.id.row_name, name)
        put(R.id.row_small, small)
        put(R.id.row_right, right)
    }

    /** The line as a part of a page that is not a long list. */
    fun add(to: ViewGroup): View = View.inflate(to.context, R.layout.row, null).also { v ->
        fill(v)
        v.setOnClickListener { go() }
        to.addView(v, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    }
}

/** The same words again would only cost a new layout. */
fun TextView.put(words: CharSequence) {
    if (text.toString() != words.toString()) text = words
}

/** The yellow strip with what to do next, see layout/turn.xml. */
fun View.turn(words: String?) {
    isVisible = words != null
    if (words == null) return
    val arrow = words.substringBefore(' ').takeIf { it.length == 1 && !it[0].isLetterOrDigit() }
    findViewById<TextView>(R.id.turn_arrow).let {
        it.isVisible = arrow != null
        it.put(arrow ?: "")
    }
    findViewById<TextView>(R.id.turn_words).put(if (arrow == null) words else words.substringAfter(' '))
}

fun ImageView.show(picture: Int) {
    if (tag != picture) setImageResource(picture)
    tag = picture
}
