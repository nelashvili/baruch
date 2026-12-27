package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class RecordingsTest {
    private val folder = Files.createTempDirectory("recordings").toFile()
    private var now = 1_000_000L; private var minutes = 10; private var next: Long? = null
    private fun recordings() = Recordings(folder, { minutes }, { now }) { next = it }
    private fun Recordings.record(call: String) = apply { newFile(call).writeText("sound") }

    @Test fun staysForAWhileThenGoes() {
        val all = recordings().record("a")
        assertTrue(all.settle("a", isWhole = true))
        assertEquals(1_600_000L, all["a"]!!.until); assertEquals(1_600_000L, next)
        now = 1_599_999; all.sweep(); assertEquals("sound", all["a"]!!.file.readText())
        now = 1_600_000; all.sweep(); assertNull(all["a"]); assertNull(next)
        assertEquals(0, folder.list()!!.size)
    }

    @Test fun keptLaterStaysForGood() {
        val all = recordings().record("a"); all.settle("a", true)
        assertTrue(all.keep("a")); now = Long.MAX_VALUE; all.sweep()
        assertNull(all["a"]!!.until); assertEquals("sound", all["a"]!!.file.readText()); assertNull(next)
    }

    @Test fun askedForDuringTheCallIsKeptAndTheNextIsNot() {
        val all = recordings().record("a").record("b"); all.keepsNext = true
        all.settle("a", true); all.settle("b", true)
        assertNull(all["a"]!!.until); assertEquals(1_600_000L, all["b"]!!.until)
    }

    @Test fun anotherChoiceDoesntChangeEarlierCalls() {
        val all = recordings().record("a").record("b"); all.settle("a", true)
        minutes = 60; all.settle("b", true)
        assertEquals(1_600_000L, all["a"]!!.until); assertEquals(4_600_000L, all["b"]!!.until); assertEquals(1_600_000L, next)
    }

    @Test fun afterARestartTheSameOnesAreThere() {
        val all = recordings().record("a").record("b").record("cut"); all.keepsNext = true
        all.settle("a", true); all.settle("b", true)
        val again = recordings()
        assertNull(again["a"]!!.until); assertEquals(1_600_000L, again["b"]!!.until); assertNull(again["cut"])
        assertEquals(2, folder.list()!!.size)
    }

    @Test fun oneThatFailedIsOnlyMissedWhenItWasWanted() {
        val all = recordings().record("a").record("b")
        assertTrue(all.settle("a", false)); all.keepsNext = true; assertFalse(all.settle("b", false))
        assertEquals(0, folder.list()!!.size)
    }

    @Test fun deletes() { val all = recordings().record("a"); all.settle("a", true); all.delete("a"); assertNull(all["a"]); assertEquals(0, folder.list()!!.size) }
}
