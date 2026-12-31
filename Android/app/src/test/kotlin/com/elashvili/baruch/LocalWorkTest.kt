package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** When the model on the phone may write, with a made-up Android and a made-up clock. */
class LocalWorkTest {
    private class Phone : LocalWork.Here {
        override val notes = LocalNotes { error("Nothing is loaded here") }
        var isThere = true; var isStuck = false
        override var isAsking = false
        override fun wait(waitsForCharging: Boolean) = LocalRules.wait(hasMemory = true, isUsable = true, isThere, isWanted = true, waitsForCharging, isStuck)
        override var secondsForPart = 0
        override var isCharging = false
        var stays = 0
        override fun stay() { stays++ }
        val jobs = mutableListOf<LocalWork.Job>()
        override fun plan(job: LocalWork.Job) { if (jobs.lastOrNull() != job) jobs += job }
        private val waiting = mutableListOf<Pair<Long, Runnable>>(); private var now = 0L
        @Synchronized override fun after(milliseconds: Long, what: Runnable) { waiting += now + milliseconds to what }
        @Synchronized override fun not(what: Runnable) { waiting.removeAll { it.second === what } }
        fun rest(seconds: Int) {
            val end = now + seconds * 1000L
            while (true) { val next = synchronized(this) { waiting.filter { it.first <= end }.minByOrNull { it.first }?.also(waiting::remove) } ?: break; now = next.first; next.second.run() }
            now = end
        }
    }
    private val phone = Phone()
    private val work = LocalWork(phone)
    private fun call(id: String, minutes: Int, isWriting: Boolean = false) =
        PastCall(JSONObject().put("id", id).put("title", "T").put("appName", "Zoom").put("began", 1).put("duration", minutes * 60).put("isPrivate", true).apply { if (isWriting) put("status", "Writing the notes…") else put("waitsForModel", true) })
    /** As the shared code asks for something. The model isn't there, so it only counts as asked. */
    private fun asks(isAsked: Boolean) { phone.isAsking = isAsked; phone.notes.onChange(); phone.rest(0) }

    @Test fun nothingIsWrittenBeforeTheSavedCallsAreKnown() {
        work.isInFront = true
        assertFalse(work.mayWrite); assertTrue("A job from before stays", phone.jobs.isEmpty())
        work.saw(emptyList()); assertTrue(work.mayWrite)
    }
    @Test fun nothingIsWrittenFromTheStartOfACallUntilItsEnd() {
        work.isInFront = true; work.saw(listOf(call("A", 5))); assertTrue(work.mayWrite)
        work.callBegins(); assertFalse(work.mayWrite)
        work.hasService = true; work.look(); work.saw(listOf(call("A", 5))); assertFalse("The service begins with a call", work.mayWrite)
        work.ends("B", 60.0); assertFalse(work.mayWrite)
        work.callIsOver(); assertTrue(work.mayWrite)
    }
    @Test fun whatWaitsBeginsAfterACallThatNeverCame() {
        work.hasService = true; work.saw(listOf(call("A", 5)))
        work.callBegins(); assertFalse(work.isBusy)
        work.callIsOver(); assertTrue("The service stops in the same moment if it isn't", work.isBusy)
        phone.rest(19); assertTrue(work.isBusy); phone.rest(2); assertFalse(work.isBusy)
        work.wrote("A"); work.callBegins(); work.callIsOver(); assertFalse("Nothing waits", work.isBusy)
    }
    @Test fun anEndThatIsToldLateDoesNotEndWhatBeganSince() {
        work.hasService = true; work.saw(listOf(call("A", 60)))
        asks(true)
        phone.isAsking = false; phone.notes.onChange()  // On its way to the main thread when the next one is asked.
        phone.isAsking = true; phone.rest(60)
        assertTrue(work.isBusy)
    }
    @Test fun aModelThatIsStuckWaitsForAnotherStart() {
        work.isInFront = true; work.saw(listOf(call("A", 60)))
        phone.isStuck = true; asks(false); phone.rest(30)
        assertFalse(work.mayWrite); assertFalse(work.isBusy); assertEquals(LocalWait.STUCK, work.wait)
        assertEquals("The job may be what starts Baruch anew", LocalWork.Job.LATER, phone.jobs.last())
    }
    @Test fun itNeedsTimeFromAndroid() {
        work.saw(listOf(call("A", 5))); assertFalse(work.mayWrite)
        assertEquals(listOf(LocalWork.Job.LATER), phone.jobs)
        work.hasService = true; assertTrue(work.mayWrite)
        phone.isThere = false; work.look(); assertFalse(work.mayWrite)
        assertEquals("A job couldn't do anything", LocalWork.Job.NONE, phone.jobs.last())
    }

    // MARK: The charger

    @Test fun aSlowPartDoesNotStopTheCallThatItIsOf() {
        work.isInFront = true; work.saw(listOf(call("A", 60, isWriting = true)))
        phone.notes.onAnswer(200.0, 4_900); phone.rest(0)
        assertEquals(200, phone.secondsForPart)
        work.look(); asks(true); asks(false); phone.rest(30); work.saw(listOf(call("A", 60)))
        assertTrue("It goes on", work.mayWrite)
        // The next one waits.
        work.ends("B", 3600.0); assertFalse(work.mayWrite); assertEquals(LocalWait.CHARGING, work.wait)
    }
    @Test fun whatBeganOnTheChargerGoesOnWithoutIt() {
        phone.secondsForPart = 200; work.isInFront = true
        work.saw(listOf(call("A", 60))); assertFalse(work.mayWrite); assertEquals(LocalWork.Job.CHARGING, phone.jobs.last())
        phone.isCharging = true; work.look(); assertTrue(work.mayWrite)
        phone.isCharging = false; work.look(); work.saw(listOf(call("A", 60, isWriting = true))); assertTrue(work.mayWrite)
        phone.rest(60); work.look(); assertTrue(work.mayWrite)
    }
    @Test fun theChargerWakesItForAJobThatUnpluggingDoesNotStop() {
        phone.secondsForPart = 200; work.saw(listOf(call("A", 60)))
        phone.isCharging = true; work.isOnCharger()
        assertEquals(LocalWork.Job.SOON, phone.jobs.last())
        phone.isCharging = false; work.jobBegins {}
        assertTrue(work.mayWrite)
    }
    @Test fun aCallThatWasNotSavedIsForgotten() {
        phone.secondsForPart = 200; work.isInFront = true; work.saw(emptyList())
        work.ends("A", 3600.0); assertFalse(work.mayWrite)
        work.ended(isSaved = false); assertTrue(work.mayWrite)
    }

    // MARK: Jobs

    @Test fun aJobThatAndroidStopsIsFollowedByAnotherWithoutAskingForOne() {
        work.saw(listOf(call("A", 60))); val planned = phone.jobs.size
        var over: Boolean? = null
        repeat(5) {
            work.jobBegins { over = it }; assertTrue(work.mayWrite)
            asks(true); phone.rest(600)
            assertTrue("Android gives the next one after a growing pause", work.jobStops())
            assertFalse(work.mayWrite)
            asks(false); phone.rest(5)
        }
        assertNull(over)
        assertEquals("Nothing else was asked for, or the pause would begin anew", planned, phone.jobs.size)
        work.jobBegins { over = it }; asks(true); work.wrote("A"); asks(false); phone.rest(60)
        assertEquals("All is written", false, over)
        assertEquals(LocalWork.Job.NONE, phone.jobs.last())
    }
    /** Only the user can ask for those again. */
    @Test fun nothingIsPlannedForACallWhoseNotesFailed() {
        work.saw(listOf(call("A", 60))); assertEquals(LocalWork.Job.LATER, phone.jobs.last())
        work.saw(listOf(PastCall(JSONObject("""{"id":"A","title":"T","appName":"Zoom","began":1,"duration":3600,"isPrivate":true,"status":"Final notes not written"}"""))))
        assertEquals(LocalWork.Job.NONE, phone.jobs.last())
        var over: Boolean? = null
        work.jobBegins { over = it }; phone.rest(15); assertEquals("One that runs already ends at once", false, over)
        assertFalse(work.isBusy); assertEquals("No notification", 0, phone.stays)
    }
    @Test fun aJobInWhichNothingBeginsEndsSoonAndIsTriedAgain() {
        var over: Boolean? = null
        work.jobBegins { over = it }; phone.rest(300); assertNull("The calls aren't known yet", over)
        work.saw(listOf(call("A", 5))); work.callBegins(); phone.rest(60)
        assertEquals("As during a call", true, over); assertFalse(work.mayWrite)
    }
    @Test fun itStaysBusyBetweenTwoPartsAndAsksForItsNotificationOnce() {
        val busy = mutableListOf<Boolean>(); work.onBusy = { busy += work.isBusy }
        work.isInFront = true; work.saw(listOf(call("A", 60)))
        asks(true); assertEquals(1, phone.stays); work.hasService = true
        asks(false); phone.rest(10); asks(true); asks(false); phone.rest(19); assertEquals(listOf(true), busy)
        phone.rest(2); assertEquals(listOf(true, false), busy); assertEquals(1, phone.stays)
    }
}
