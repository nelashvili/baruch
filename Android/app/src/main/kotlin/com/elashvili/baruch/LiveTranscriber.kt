package com.elashvili.baruch

import android.util.Log
import java.util.BitSet
import java.util.concurrent.LinkedBlockingQueue
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.sqrt

/** Something one side said. Times are in seconds since the sound began. */
class Line(val isMe: Boolean, val text: String, val began: Double, val ended: Double, val language: CallLanguage, val voice: FloatArray? = null)

/**
 * Writes down both sides of a call as it goes. Sound stays in memory only. Loads the models at once, so sound added
 * before they are ready waits its turn. English and Hebrew are told apart whichever is `expected`.
 */
class LiveTranscriber(expected: CallLanguage? = null, private val tellsVoices: Boolean = true, private val load: () -> Speech, private val onLine: (Line) -> Unit) {
    private class Side(expected: CallLanguage?) { val cutter = ClipCutter(); val detector = LanguageDetector(expected) }
    /** Which tenths of a second the other side was loud in. */
    private val loud = BitSet()
    private var heardThem = 0L
    private class Work(val isMe: Boolean, val clip: ClipCutter.Clip)

    private val sides = mapOf(true to Side(expected), false to Side(expected))
    private val queue = LinkedBlockingQueue<Work>()
    private val end = Work(true, ClipCutter.Clip(FloatArray(0), 0))
    /** Clips whose words were lost because a model failed. */
    @Volatile var failures = 0
        private set
    /** Clips in Hebrew that couldn't be written down, because its model isn't there, and all clips with speech. */
    @Volatile var missedHebrew = 0
        private set
    @Volatile var spokenClips = 0
        private set
    /** The models didn't load, so nothing will be written down. */
    @Volatile var isBroken = false
        private set
    /** Called when the models are loaded, on another thread. */
    @Volatile var onReady: () -> Unit = {}
    private val worker = thread(name = "transcriber") { work() }

    /** For each side, call from one thread. */
    fun add(isMe: Boolean, sound: ShortArray) {
        if (isBroken) return
        val samples = FloatArray(sound.size) { sound[it] / 32_768f }
        if (!isMe) {
            if (samples.isNotEmpty() && sqrt(samples.sumOf { it.toDouble() * it } / samples.size) > 0.002)
                synchronized(loud) { loud.set((heardThem / TENTH).toInt(), ((heardThem + samples.size) / TENTH).toInt() + 1) }
            heardThem += samples.size
        }
        for (clip in sides[isMe]!!.cutter.add(samples)) queue.add(Work(isMe, clip))
    }

    /** Waits for the last words. */
    fun finish() {
        for ((isMe, side) in sides) side.cutter.finish()?.let { queue.add(Work(isMe, it)) }
        queue.add(end)
        worker.join()
    }

    private fun work() {
        val speech = try { load() } catch (e: Exception) {
            Log.e(Helper.TAG, "No speech models", e)
            isBroken = true
            queue.clear()
            return
        }
        speech.use {
            onReady()
            while (true) {
                val work = queue.take()
                if (work === end) return
                try { transcribe(speech, work)?.let(onLine) } catch (e: Exception) {
                    failures++  // One bad clip should not end the transcript.
                    Log.w(Helper.TAG, "A clip was not transcribed", e)
                }
            }
        }
    }

    private fun transcribe(speech: Speech, work: Work): Line? {
        val sound = evened(work.clip.samples)
        val times = ArrayList<Long>()
        fun <T> timed(work: () -> T): T { val start = System.nanoTime(); return work().also { times.add((System.nanoTime() - start) / 1_000_000) } }
        val spoken = timed { speech.spoken(sound) }
        if (spoken == 0f) return null
        val side = sides[work.isMe]!!
        val english = timed { speech.english(sound) }
        val language = timed {
            side.detector.decide(english.text, english.sureness, hint = sides[!work.isMe]!!.detector.current) { speech.likelyEnglish(sound) }
        }
        spokenClips++
        val text = when {
            language == CallLanguage.ENGLISH -> english.text
            speech.hasHebrew -> timed { speech.hebrew(sound, spoken) }
            // It may be English with an accent, unless Parakeet was at a loss.
            else -> { missedHebrew++; if (english.sureness < LanguageDetector.UNSURE) "" else english.text }
        }
        Log.d(Helper.TAG, "%.1f s of sound: speech, English, then language and Hebrew if needed, took %s ms".format(sound.size / 16_000.0, times))
        if (text.none(Char::isLetterOrDigit)) return null
        val began = work.clip.start.toDouble() / ClipCutter.RATE
        // Loud speakers bring the other side into the microphone, and that isn't the user's voice.
        val voice = if (tellsVoices && !(work.isMe && isMostlyThem(work.clip))) timed { speech.voice(work.clip.samples) } else null
        return Line(work.isMe, text, began, began + sound.size.toDouble() / ClipCutter.RATE, if (speech.hasHebrew) language else CallLanguage.ENGLISH, voice)
    }

    private fun isMostlyThem(clip: ClipCutter.Clip): Boolean {
        val from = (clip.start / TENTH).toInt(); val to = ((clip.start + clip.samples.size) / TENTH).toInt()
        return to > from && synchronized(loud) { loud.get(from, to).cardinality() } > 0.5 * (to - from)
    }

    /** Brings quiet and loud recordings to the same level. */
    private fun evened(sound: FloatArray): FloatArray {
        val peak = sound.maxOf { abs(it) }
        return if (peak > 0) FloatArray(sound.size) { sound[it] * 0.9f / peak } else sound
    }

    companion object {
        private const val TENTH = ClipCutter.RATE / 10L
        /** A few clips in a long call may be English that was misheard. */
        fun wasInHebrew(missed: Int, clips: Int) = missed > 2 && missed * 4 >= clips
    }
}
