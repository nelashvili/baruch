package com.elashvili.baruch

import java.io.File
import kotlin.math.max
import kotlin.math.min

/** The speech models, held in memory from creation until [close]. Use from one thread at a time. Sound is 16 kHz mono. */
class Speech(models: File) : AutoCloseable {
    class Heard(val text: String, val sureness: Float)

    /** Without it, only English is written down. */
    val hasHebrew = File(models, ModelNeeds.HEBREW).exists()
    private var pointer = load(models.path, 6)
    init { check(pointer != 0L) { "The speech models didn't load." } }

    override fun close() { unload(pointer); pointer = 0 }

    /** Seconds of speech. Whisper invents text for noise and silence, so clips without any must not reach it. */
    fun spoken(sound: FloatArray) = spoken(pointer, sound)
    fun likelyEnglish(sound: FloatArray) = likelyEnglish(pointer, sound)
    fun english(sound: FloatArray) = heard(english(pointer, sound)).let { Heard(spaced(it.text), it.sureness) }

    /** `spoken` is how many seconds of speech there are. Empty when Whisper seems to have made it up. */
    fun hebrew(sound: FloatArray, spoken: Float): String {
        val seconds = sound.size.toDouble() / ClipCutter.RATE
        // Whisper always listens to 30 seconds, mostly silence after a short clip. Listening only to the clip and a few
        // seconds more is over twice as fast and just as accurate.
        val window = min(1500, max(500, ((seconds + 4) * 50).toInt()))
        val heard = heard(hebrew(pointer, sound, window))
        // The Mac app listens again, to all 30 seconds, when Whisper is unsure. Here that takes six seconds or more, mostly
        // for replies of one word, and didn't help.
        // Real speech, even noisy, stays above -0.2. Invented phrases are mostly below -0.4.
        return if (heard.sureness < -0.4 && spoken < 0.3) "" else WhisperText.cleaned(heard.text)
    }

    /** Describes the voice in 192 numbers. Null for clips under half a second. */
    fun voice(sound: FloatArray): FloatArray? {
        if (sound.size < ClipCutter.RATE / 2) return null
        // The middle 30 seconds of a longer clip say enough.
        val most = 30 * ClipCutter.RATE
        val from = max(0, (sound.size - most) / 2)
        return voice(pointer, if (from > 0) sound.copyOfRange(from, from + most) else sound)
    }

    private fun heard(parts: Array<Any>?): Heard {
        checkNotNull(parts) { "Whisper could not transcribe a clip." }
        return Heard(String(parts[0] as ByteArray, Charsets.UTF_8).trim(), (parts[1] as FloatArray)[0])
    }

    private external fun load(folder: String, threads: Int): Long
    private external fun unload(pointer: Long)
    private external fun spoken(pointer: Long, sound: FloatArray): Float
    private external fun voice(pointer: Long, sound: FloatArray): FloatArray?
    private external fun likelyEnglish(pointer: Long, sound: FloatArray): Float
    private external fun english(pointer: Long, sound: FloatArray): Array<Any>?
    private external fun hebrew(pointer: Long, sound: FloatArray, window: Int): Array<Any>?

    companion object {
        init { System.loadLibrary("baruch-speech") }
        /** The engines use instructions that phones have since about 2022, and would crash without them. */
        val isSupported by lazy { runCatching { File("/proc/cpuinfo").readText() }.getOrDefault("i8mm asimddp").let { "i8mm" in it && "asimddp" in it } }
        const val TOO_OLD = "This phone's processor is too old for Baruch's speech models."
        /** Makes a Whisper model half its size, and fast enough for a phone. Takes a while. */
        fun shrink(from: File, into: File) = shrink(from.path, into.path)
        @JvmStatic private external fun shrink(from: String, into: String): Boolean
    }
}

/** The same as in the Mac app's WhisperServer.swift: change both. */
object WhisperText {
    fun cleaned(text: String): String {
        val plain = withoutLoops(text.filter { it !in DIRECTION_MARKS })
        return if (isMadeUp(plain)) "" else plain
    }

    /** Whisper sometimes gets stuck saying one word over and over. Keeps two of it. */
    fun withoutLoops(text: String): String {
        val kept = ArrayList<String>()
        var run = 0
        for (word in text.split(' ', '\n').filter(String::isNotEmpty)) {
            run = if (word.trimEnd(*PUNCTUATION) == kept.lastOrNull()?.trimEnd(*PUNCTUATION)) run + 1 else 1
            if (run <= 2) kept.add(word)
        }
        return kept.joinToString(" ")
    }

    /** What Whisper says by itself when it hears only noise: it learned from subtitled videos, which end with thanks. */
    fun isMadeUp(text: String) =
        text.filter { it.isLetter() || it.isWhitespace() }.split(' ').filter(String::isNotEmpty).joinToString(" ") in MADE_UP

    private val PUNCTUATION = charArrayOf(',', '.', '!', '?')
    private const val DIRECTION_MARKS = "\u200E\u200F\u202A\u202B\u202C\u202D\u202E\u2066\u2067\u2068\u2069"
    private val MADE_UP = setOf(
        "תודה רבה", "תודה רבה לכם", "תודה רבה לך", "תודה שצפיתם", "תודה על הצפייה", "תודה רבה על הצפייה",
        "תודה רבה שצפיתם", "תרגום ותזמון", "כתוביות", "Thank you", "Thank you very much", "Thanks for watching",
    )
}

/** Parakeet writes "is$340". */
fun spaced(text: String) = text.replace(Regex("""(?<=[\p{L},.;:?!])(?=[$€£]\d)"""), " ")
