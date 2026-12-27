package com.elashvili.baruch

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Mac app's ClipCutterTests. Bursts of a buzzy tone, with syllable-like dips, over background noise stand in for speech. */
class ClipCutterTest {
    @Test fun splitsAtPausesWhateverTheLoudness() {
        for (loudness in listOf(0.5f, 0.05f, 0.002f, 0.000_5f)) {
            val clips = cut(voice(2.0, loudness) + noise(1.0, loudness / 100) + voice(3.0, loudness) + noise(1.0, loudness / 100))
            assertEquals(2, clips.size)
            assertTrue(covers(clips, 0.0, 2.0))
            assertTrue(covers(clips, 3.0, 6.0))
        }
    }

    @Test fun splitsAtPausesOverLoudBackground() {
        val background = noise(12.0, 0.02f)
        val speech = noise(3.0, 0f) + voice(3.0, 0.08f) + noise(1.5, 0f) + voice(3.0, 0.08f) + noise(1.5, 0f)
        val clips = cut(FloatArray(speech.size) { speech[it] + background[it] }).filter { it.start > ClipCutter.RATE }
        assertEquals(2, clips.size)
        assertTrue(covers(clips, 3.0, 6.0))
        assertTrue(covers(clips, 7.5, 10.5))
    }

    @Test fun keepsQuietSpeakerAfterLoudOne() {
        val clips = cut(voice(3.0, 0.4f) + noise(1.0, 0.000_5f) + voice(3.0, 0.02f) + noise(1.0, 0.000_5f))
        assertEquals(2, clips.size)
        assertTrue(covers(clips, 4.0, 7.0))
    }

    @Test fun digitalSilenceGivesNoClips() = assertTrue(cut(FloatArray(30 * ClipCutter.RATE)).isEmpty())

    @Test fun steadyNoiseSettles() {
        // The first second has nothing to compare with, so one clip may come out for the speech check to reject.
        for (loudness in listOf(0.000_5f, 0.005f, 0.05f)) assertTrue(cut(noise(60.0, loudness)).all { it.start < ClipCutter.RATE })
    }

    @Test fun nonstopSpeechIsCutWithoutLosingAudio() {
        val audio = voice(50.0, 0.1f)
        val clips = cut(audio)
        assertTrue(clips.size >= 4)
        assertTrue(clips.all { it.samples.size <= 15 * ClipCutter.RATE })
        assertArrayEquals(audio, clips.map { it.samples }.reduce(FloatArray::plus), 0f)
    }

    @Test fun finishReturnsUnfinishedSpeechOnce() {
        val cutter = ClipCutter()
        assertTrue(cutter.add(voice(1.0, 0.1f)).isEmpty())
        assertEquals(ClipCutter.RATE, cutter.finish()?.samples?.size)
        assertNull(cutter.finish())
    }

    @Test fun chunkSizeDoesNotMatter() {
        val audio = voice(2.0, 0.1f) + noise(1.0, 0.001f) + voice(2.0, 0.1f) + noise(1.0, 0.001f)
        assertEquals(cut(audio, 1600).map { it.samples.toList() }, cut(audio, 77).map { it.samples.toList() })
    }

    private fun cut(audio: FloatArray, chunk: Int = 1600): List<ClipCutter.Clip> {
        val cutter = ClipCutter()
        val clips = ArrayList<ClipCutter.Clip>()
        for (i in audio.indices step chunk) clips += cutter.add(audio.copyOfRange(i, minOf(i + chunk, audio.size)))
        cutter.finish()?.let(clips::add)
        return clips
    }

    private fun covers(clips: List<ClipCutter.Clip>, from: Double, to: Double) = clips.any {
        it.start.toDouble() / ClipCutter.RATE <= from + 0.1 && (it.start + it.samples.size).toDouble() / ClipCutter.RATE >= to - 0.1
    }

    /** A 400 Hz sawtooth that dips to a tenth four times a second. */
    private fun voice(seconds: Double, loudness: Float) = FloatArray((seconds * ClipCutter.RATE).toInt()) {
        (it % 40 / 20f - 1) * loudness * if (it % 4000 < 3200) 1f else 0.1f
    }

    private fun noise(seconds: Double, loudness: Float): FloatArray {
        var state = 1u
        return FloatArray((seconds * ClipCutter.RATE).toInt()) {
            state = state * 1_664_525u + 1_013_904_223u
            ((state shr 8).toFloat() / (1 shl 23) - 1) * 1.7f * loudness
        }
    }
}
