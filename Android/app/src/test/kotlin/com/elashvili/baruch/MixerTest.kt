package com.elashvili.baruch

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class MixerTest {
    private fun sound(value: Int, size: Int) = ShortArray(size) { value.toShort() }

    @Test fun addsBothSidesAtTheSameMoment() {
        val mixer = Mixer(2)
        assertEquals(0, mixer.add(true, sound(1, 4)).size)
        assertArrayEquals(shortArrayOf(11, 11), mixer.add(false, sound(10, 2)))
        assertArrayEquals(shortArrayOf(11, 11), mixer.add(false, sound(10, 4)))
        assertArrayEquals(shortArrayOf(10, 10), mixer.rest())
    }

    @Test fun loudSidesDontWrapAround() {
        val mixer = Mixer(2)
        mixer.add(true, sound(30_000, 1))
        assertArrayEquals(shortArrayOf(32_767), mixer.add(false, sound(30_000, 1)))
    }

    @Test fun aSilentSideDoesntHoldUpTheOther() {
        val mixer = Mixer(2); val second = ClipCutter.RATE; var given = 0
        repeat(20) { given += mixer.add(true, sound(1, second)).size }
        assertEquals(15 * second, given)
        // What comes too late is left out, and the rest is at its right time.
        assertEquals(0, mixer.add(false, sound(5, 15 * second)).size)
        assertArrayEquals(sound(6, second), mixer.add(false, sound(5, second)))
    }

    @Test fun theMicrophoneAloneIsGivenAtOnce() = assertEquals(3, Mixer(1).add(true, sound(1, 3)).size)
}
