package com.elashvili.baruch

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Cuts a stream of 16 kHz mono audio into clips at pauses. The same as the Mac app's ClipCutter.swift: change both.
 *
 * Recordings differ a thousandfold in loudness, so nothing here is a fixed speech level: each 20 ms frame is
 * compared with the quietest and loudest audio of the last few seconds. It errs on the side of keeping audio;
 * [Speech.spoken] drops the clips that turn out to hold no speech.
 */
class ClipCutter {
    /** `start` is the position of the first sample, counted from the start of the stream. */
    class Clip(val samples: FloatArray, val start: Long)

    /** Not scanned yet, or part of the clip being built: `size` samples of it. `levels` has one entry per scanned frame. */
    private var samples = FloatArray(RATE * 20)
    private var size = 0
    private var levels = ArrayList<Float>()
    private var start = 0L
    private var quiet = 0
    var hasSpeech = false
        private set

    private val filter = HighPass()
    private val recent = ArrayDeque<Float>()
    private val seconds = ArrayDeque<Pair<Float, Float>>()
    private var low = Float.POSITIVE_INFINITY
    private var high = 0f
    private var counted = 0

    fun add(new: FloatArray): List<Clip> {
        if (size + new.size > samples.size) samples = samples.copyOf(max(samples.size * 2, size + new.size))
        new.copyInto(samples, size)
        size += new.size
        val clips = ArrayList<Clip>()
        while ((levels.size + 1) * FRAME <= size) scanFrame()?.let(clips::add)
        return clips
    }

    /** The clip still being built, if it has any speech. */
    fun finish(): Clip? {
        val last = if (hasSpeech) Clip(samples.copyOf(size), start) else null
        drop(size)
        levels.clear()
        hasSpeech = false
        return last
    }

    private fun scanFrame(): Clip? {
        val level = nextLevel()
        levels.add(level)
        if (level > threshold()) { hasSpeech = true; quiet = 0 } else quiet++

        if (!hasSpeech) {
            val extra = levels.size - LEAD_IN
            if (extra > 0) { drop(extra * FRAME); levels.subList(0, extra).clear() }
            return null
        }
        if (quiet >= pause()) return cut(levels.size)
        if (levels.size >= LONGEST) return cut(quietestFrame())
        return null
    }

    /**
     * Frames of quiet that end a clip. Whisper does better with whole sentences, so a short clip waits longer;
     * a long one settles for a brief pause rather than a cut inside a word.
     */
    private fun pause() = when (levels.size / SECOND) {
        in 0..<4 -> 40  // 0.8 s
        in 4..<10 -> 25
        else -> 15
    }

    /** Above this is speech. It sits between the background and the loudest recent sound, nearer the background. */
    private fun threshold(): Float {
        // Until a second has passed there is nothing to compare with, so anything audible counts.
        if (seconds.isEmpty()) return SILENCE * 2
        val low = max(SILENCE, seconds.fold(low) { least, second -> min(least, second.first) })
        val high = max(low, seconds.fold(high) { most, second -> max(most, second.second) })
        return low * max(1.5f, (high / low).pow(0.35f))
    }

    /** Loudness of the next frame, averaged with the two before it and without low rumble and hum. */
    private fun nextLevel(): Float {
        val first = levels.size * FRAME
        var sum = 0f
        for (i in first..<first + FRAME) { val s = filter.next(samples[i]); sum += s * s }
        recent.addLast(sum / FRAME)
        if (recent.size > 3) recent.removeFirst()
        val level = sqrt(recent.sum() / recent.size)

        low = min(low, level)
        high = max(high, level)
        if (++counted == SECOND) {
            seconds.addLast(low to high)
            if (seconds.size > HISTORY) seconds.removeFirst()
            low = Float.POSITIVE_INFINITY
            high = 0f
            counted = 0
        }
        return level
    }

    private fun quietestFrame() = (levels.size - SEARCH_BACK..<levels.size).minBy { levels[it] }

    private fun cut(frames: Int): Clip {
        val clip = Clip(samples.copyOf(frames * FRAME), start)
        drop(frames * FRAME)
        levels = ArrayList(levels.subList(frames, levels.size))
        // What is left after a forced cut is the middle of someone talking.
        hasSpeech = levels.isNotEmpty()
        quiet = 0
        return clip
    }

    private fun drop(count: Int) {
        samples.copyInto(samples, 0, count, size)
        size -= count
        start += count
    }

    /** Second-order Butterworth high-pass filter at 200 Hz for 16 kHz audio. */
    private class HighPass {
        private var x1 = 0f; private var x2 = 0f; private var y1 = 0f; private var y2 = 0f
        fun next(x: Float): Float {
            val y = 0.945_976f * (x - 2 * x1 + x2) + 1.889_033f * y1 - 0.894_874f * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    companion object {
        const val RATE = 16_000
        private const val FRAME = RATE / 50              // 20 ms
        private const val LONGEST = RATE * 15 / FRAME
        private const val SEARCH_BACK = RATE * 4 / FRAME  // where to look for a cut when nobody pauses
        private const val LEAD_IN = RATE * 4 / 10 / FRAME // audio kept before speech starts
        private const val SECOND = RATE / FRAME
        private const val HISTORY = 10                    // seconds of loudness to compare with
        private const val SILENCE = 0.000_03f             // -90 dBFS, close to what 16-bit audio can hold
    }
}
