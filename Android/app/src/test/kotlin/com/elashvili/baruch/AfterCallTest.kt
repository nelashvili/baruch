package com.elashvili.baruch

import com.elashvili.baruch.AfterCall.Next
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AfterCallTest {
    @Test fun itGoesOnUntilTheNotesAreWrittenAndTheCallIsSaved() {
        val after = AfterCall()
        after.begin()
        assertEquals(Next.WORK, after.next(isRunning = true, hasUnsaved = true, now = 0))
        after.writing += "A"
        assertEquals(Next.WORK, after.next(false, true, 1_000))
        after.writing -= "A"
        assertEquals(Next.SAVE, after.next(false, true, 2_000))
        assertEquals(Next.REST, after.next(false, false, 3_000))
        assertEquals("Only after a call", Next.REST, after.next(false, true, 4_000))
    }
    @Test fun itDoesNotTryForever() {
        val after = AfterCall()
        after.begin()
        assertEquals(Next.SAVE, after.next(false, true, 5_000))
        assertEquals(Next.SAVE, after.next(false, true, 5_000 + AfterCall.LONGEST - 1))
        assertEquals(Next.REST, after.next(false, true, 5_000 + AfterCall.LONGEST))
        after.begin()
        assertEquals("The next call has its own time", Next.SAVE, after.next(false, true, 10 * AfterCall.LONGEST))
    }
    @Test fun aCallGoingOnIsNotSaidToBeSavedEither() {
        assertTrue("being saved" in beforeSummary(hasKey = false, isProactive = true, isUnsaved = false))
        for (hasKey in listOf(true, false)) for (isProactive in listOf(true, false)) assertFalse("saved" in beforeSummary(hasKey, isProactive, isUnsaved = true))
    }
    @Test fun aRecordingThatStoppedInTheMiddleIsToldOf() {
        assertEquals(null, AfterCall.lostSound(isWanted = true, isThere = true, hasFailed = false))
        assertTrue("ends before" in AfterCall.lostSound(isWanted = true, isThere = true, hasFailed = true)!!)
        for (hasFailed in listOf(true, false)) {
            assertTrue("couldn't be saved" in AfterCall.lostSound(isWanted = true, isThere = false, hasFailed)!!)
            assertEquals("It would be deleted anyway", null, AfterCall.lostSound(isWanted = false, isThere = true, hasFailed))
        }
    }
    @Test fun itNeverSaysSavedOfWhatIsNot() {
        fun told(isWritten: Boolean, isUnsaved: Boolean, hasKey: Boolean = true) = AfterCall.told(isWritten, isUnsaved, hasKey, "The recording goes.")
        assertEquals("Your notes are ready" to "The recording goes.", told(true, false))
        assertEquals("The transcript is saved" to "The notes couldn't be written yet. The recording goes.", told(false, false))
        assertEquals("The transcript is saved" to null, AfterCall.told(false, false, false, null))
        for (hasKey in listOf(true, false)) for (isWritten in listOf(true, false)) told(isWritten, true, hasKey).let { (title, text) ->
            assertFalse(title, "is saved" in title)
            assertTrue(text, "saved yet" in "$title $text" && "keeps trying" in text!!)
        }
    }
    @Test fun aNoteNamesItsCall() {
        val at = java.time.Instant.ofEpochSecond(1_800_000_000)
        assertEquals("The launch in March", Over("A", true, true, "The launch in March", isNamed = true, began = at).name)
        assertEquals("Two calls in Zoom differ", "Zoom call, ${time(at)}", Over("A", true, true, "Zoom call", isNamed = false, began = at).name)
        assertEquals(null, Over("A", isSaved = false, isWritten = false).name)
    }
    @Test fun whatBaruchCanNoLongerSaveIsNotSaidToBeTried() {
        for (isThere in listOf(true, false)) AfterCall.lost(isThere).let { (title, text) ->
            assertFalse("$title $text", "keeps trying" in text || "yet" in "$title $text" || "is saved" in title)
        }
        assertTrue("couldn't be saved" in AfterCall.lost(isThere = false).first)
    }
}
