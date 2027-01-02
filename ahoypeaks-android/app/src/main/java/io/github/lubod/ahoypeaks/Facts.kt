package io.github.lubod.ahoypeaks

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/**
 * What there is to know about places: shortened articles of the Slovak and the English Wikipedia, made by tools/build_facts.py.
 * Only some of the places have an English article; the stories of the others are translated from the Slovak one.
 */
class Facts(read: (String) -> String) {
    /** An article of the Wikipedia in the language [wiki]; its parts have headings, only the first one may be without. */
    class Story(val title: String, val parts: List<Pair<String, String>>, val wiki: Tongue) {
        /** The beginning, for the panel. */
        val short: String get() = parts[0].second
        /** Without headings, to be read aloud. */
        val spoken: String get() = parts.joinToString(" ") { (head, body) -> if (head.isEmpty()) body else "$head. $body" }
        val link: Uri get() = Uri.parse("https://${wiki.code}.wikipedia.org/wiki/" + Uri.encode(title.replace(' ', '_')))
    }

    private val slovak by lazy { lines(read("facts.tsv")) }
    private val english by lazy { lines(read("facts_en.tsv")) }
    private val translated by lazy { lines(read("facts_translated.tsv")) }

    private fun lines(text: String) = HashMap<String, String>().also { lines ->
        for (line in text.lineSequence()) {
            val from = line.indexOf('\t')
            val to = line.indexOf('\t', from + 1)
            if (from > 0 && to > 0) for (place in line.substring(from + 1, to).split(';')) lines[place] = line
        }
    }

    private fun key(p: Place) = "${p.kind.key}|${p.name}|${p.e.toInt()}|${p.n.toInt()}"

    fun has(p: Place): Boolean = key(p).let { if (Words.tongue === English) it in english || it in translated else it in slovak }

    operator fun get(p: Place): Story? = key(p).let { if (Words.tongue === English) story(english[it], English) ?: story(translated[it], Slovak) else story(slovak[it], Slovak) }

    private fun story(line: String?, wiki: Tongue): Story? = line?.split('\t')?.let { (title, _, body) ->
        Story(title, body.split('¶').map { part -> part.split('|', limit = 2).let { if (it.size == 2) it[0] to it[1] else "" to part } }, wiki)
    }

    companion object {
        /** The whole story in a window, with the article it comes from. */
        fun show(context: Context, place: Place, story: Story) {
            val words = SpannableStringBuilder()
            fun put(text: String, vararg spans: Any) {
                val from = words.length
                words.append(text)
                for (s in spans) words.setSpan(s, from, words.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            for ((head, body) in story.parts) {
                if (words.isNotEmpty()) words.append("\n\n")
                if (head.isNotEmpty()) put("$head\n", StyleSpan(Typeface.BOLD), ForegroundColorSpan(context.getColor(R.color.gold)))
                words.append(body)
            }
            words.append("\n\n")
            put(context.getString(if (story.wiki === Words.tongue) R.string.story_source else R.string.story_source_translated, story.title), RelativeSizeSpan(0.8f))
            val gap = (22 * context.resources.displayMetrics.density).toInt()
            val text = TextView(context).apply {
                this.text = words
                textSize = 16f
                setTextColor(context.getColor(R.color.pale))
                setPadding(gap, gap / 2, gap, 0)
                setTextIsSelectable(true)
            }
            var voice: Voice? = null
            val dialog = AlertDialog.Builder(context).setTitle("${place.kind.symbol} ${place.name}").setView(ScrollView(context).apply { addView(text) })
                .setPositiveButton(R.string.close, null).setNeutralButton(R.string.whole_article) { _, _ ->
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, story.link)) }.onFailure { Toast.makeText(context, R.string.no_browser, Toast.LENGTH_LONG).show() }
                }.setNegativeButton(R.string.read_aloud, null).create()
            dialog.setOnDismissListener { voice?.close() }
            dialog.show()
            // This button must not close the window
            dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener {
                val now = voice
                if (now == null) voice = Voice(context, Words.tongue) { Toast.makeText(context, R.string.no_voice, Toast.LENGTH_LONG).show() }.also { it.say(story.spoken) }
                else {
                    now.close()
                    voice = null
                }
            }
        }
    }
}
