package io.github.lubod.ahoypeaks

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/** Tells the person where to go by voice and by trembling, so that the phone can stay in the pocket. */
class Voice(private val context: Context, private val language: Tongue = Words.tongue, private val onMissing: () -> Unit = {}) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(sound).build()
    private var ready = false
    private var waiting: String? = null
    private val speech: TextToSpeech = TextToSpeech(context) { status -> begin(status == TextToSpeech.SUCCESS) }

    private fun begin(works: Boolean) {
        // Only a voice that is in the phone: what it says would tell others where the person is, and there is no signal in the mountains
        val voice = if (works) runCatching {
            speech.voices?.filter { it.locale.language in language.voices && !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features }?.maxWithOrNull(compareBy({ near(it.locale.country) }, { it.quality }))
        }.getOrNull() else null
        if (language === Words.tongue) missing = voice == null
        if (voice == null) onMissing()
        if (voice != null) {
            speech.voice = voice
            speech.setAudioAttributes(sound)
            speech.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) = Unit
                override fun onDone(id: String?) = quiet()
                override fun onStop(id: String?, interrupted: Boolean) = quiet()
                @Deprecated("Deprecated in Java") override fun onError(id: String?) = quiet()
            })
            ready = true
            waiting?.let(::say)
        }
        waiting = null
    }

    /** English has voices of many countries: first the one of the phone, then the most usual ones. */
    private fun near(country: String) = if (country == Locale.getDefault().country) 2 else if (country == "GB" || country == "US") 1 else 0

    private fun quiet() {
        if (!speech.isSpeaking) audio.abandonAudioFocusRequest(focus)
    }

    fun say(words: String) {
        if (!ready) {
            waiting = words
            return
        }
        audio.requestAudioFocus(focus)
        speech.speak(words, TextToSpeech.QUEUE_FLUSH, null, "guide")
    }

    @Suppress("DEPRECATION") // the newer ways need Android 12 and 13
    fun tremble(signal: Guide.Signal) {
        val pattern = when (signal) {
            Guide.Signal.OFF, Guide.Signal.WRONG -> longArrayOf(0, 600, 250, 600, 250, 600)
            Guide.Signal.NOW, Guide.Signal.GOAL -> longArrayOf(0, 250, 150, 250)
            else -> longArrayOf(0, 200)
        }
        (context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator).vibrate(
            VibrationEffect.createWaveform(pattern, -1), AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
        )
    }

    fun close() {
        ready = false
        speech.shutdown()
        audio.abandonAudioFocusRequest(focus)
    }

    companion object {
        /** Whether the phone has no voice for the language of the app; null until it is known. */
        var missing: Boolean? = null
            private set

        /** What to say. */
        fun words(context: Context, say: Guide.Say, plan: Plan): String {
            fun text(id: Int, vararg a: Any) = context.getString(id, *a)
            val turn = say.turn
            val next = say.next
            return when (say.signal) {
                Guide.Signal.TO_ROUTE -> text(R.string.say_to_route, Words.saidDistance(say.metres), Words.wholeSide(say.side))
                Guide.Signal.START -> if (plan.legs != null) text(R.string.say_start_ski, Words.saidDistance(say.metres), Words.saidTime(say.minutes), plan.legs.last { it.from <= plan.route.length - say.metres }.let { Words.tongue.ski(Turn(0.0, 0.0, 0, down = it.down), it.run) })
                else if (plan.stretches != null) text(R.string.say_start_bike, Words.saidDistance(say.metres), Words.saidTime(say.minutes), Words.wholeSide(say.side), Words.tongue.riding(plan.stretch(plan.route.length - say.metres)))
                else text(R.string.say_start, Words.saidDistance(say.metres), Words.saidTime(say.minutes), Words.wholeSide(say.side), Words.along(say.color))
                Guide.Signal.SOON -> if (turn!!.post == null) text(R.string.say_soon, Words.saidDistance(say.metres), Words.turn(turn))
                else text(R.string.say_soon_at, Words.saidDistance(say.metres), turn.post, Words.turn(turn))
                Guide.Signal.NOW -> text(R.string.say_now, Words.turn(turn!!))
                Guide.Signal.GOAL -> if (!turn!!.last) text(R.string.say_goal, turn.goal!!.name, Words.turn(turn))
                else if (plan.route.after > 50) text(R.string.say_end_near, turn.goal!!.name, Words.saidDistance(plan.route.after))
                else text(R.string.say_end, turn.goal!!.name)
                Guide.Signal.OFF -> text(R.string.say_off, Words.wholeSide(say.side), Words.saidDistance(say.metres))
                Guide.Signal.BACK -> text(R.string.say_back)
                Guide.Signal.WRONG -> text(R.string.say_wrong)
            } + if (next == null || turn == null || next.goal != null) "" else " " + text(R.string.say_then, Words.saidDistance(next.at - turn.at), Words.turn(next))
        }
    }
}
