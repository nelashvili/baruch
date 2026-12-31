package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PrivateCallTest {
    @Test fun whatWasPickedInSettingsBeforeIsStillPicked() {
        for (model in listOf("sonnet", "opus", "haiku")) assertEquals(model, Choices(FakePreferences(mutableMapOf("model" to model))).pick)
        assertEquals("sonnet", Choices(FakePreferences()).pick)
        assertFalse(Choices(FakePreferences()).isPrivate)
    }
    @Test fun thePickIsRememberedAndTheModelStaysForCallsThatAreNotPrivate() {
        val saved = FakePreferences(mutableMapOf("model" to "opus"))
        Choices(saved).pick = Choices.PRIVATE
        Choices(saved).let { assertTrue(it.isPrivate); assertEquals(Choices.PRIVATE, it.pick); assertEquals("Writing the notes of another call again stays with it", "opus", it.model) }
        Choices(saved).pick = "haiku"
        Choices(saved).let { assertFalse(it.isPrivate); assertEquals("haiku", it.pick) }
        assertFalse("Nothing else may be taken for a model", saved.saved.values.any { it == Choices.PRIVATE })
    }
    @Test fun theCodeOfBeforeOffersNoPrivateCalls() {
        assertTrue(Choices.picks(true).any { it.second == Choices.PRIVATE })
        assertEquals(Claude.MODELS, Choices.picks(false))
    }

    // MARK: The model

    private val all = listOf("silero.onnx", ModelNeeds.HEBREW, ModelNeeds.NOTES)
    @Test fun theModelForNotesIsFetchedOnlyWhenWantedAndNeverHoldsUpACall() {
        val without = ModelNeeds(setOf("silero.onnx"), needed = false, wanted = false)
        assertFalse(without.isMissing(ModelNeeds.NOTES))
        assertTrue(without.isReady(all))
        val wanted = ModelNeeds(setOf("silero.onnx"), needed = false, wanted = false, wantsNotes = true)
        assertTrue(wanted.isMissing(ModelNeeds.NOTES))
        assertTrue("Calls go on meanwhile", wanted.isReady(all))
        assertFalse(ModelNeeds(all.toSet(), needed = false, wanted = false, wantsNotes = true).isMissing(ModelNeeds.NOTES))
        assertFalse("It is no speech model", ModelNeeds(setOf(ModelNeeds.NOTES), needed = false, wanted = false, wantsNotes = true).isReady(all))
    }
    @Test fun onlyALongCallOnASlowPhoneWaitsForTheCharger() {
        fun waits(minutes: Int, seconds: Int, isCharging: Boolean = false) = LocalRules.waitsForCharging(minutes * 60.0, seconds, isCharging)
        assertTrue(waits(36, 121))
        assertFalse(waits(36, 121, isCharging = true))
        assertFalse(waits(35, 121)); assertFalse(waits(36, 120))
        assertFalse("Nobody knows yet how slow this phone is", waits(90, 0))
    }
    @Test fun whatIsInTheWayIsToldInTheOrderThatHelps() {
        fun wait(hasMemory: Boolean = true, isUsable: Boolean = true, isThere: Boolean = true, isWanted: Boolean = true, charging: Boolean = false) = LocalRules.wait(hasMemory, isUsable, isThere, isWanted, charging)
        assertEquals(LocalWait.TIME, wait())
        assertEquals(LocalWait.CHARGING, wait(charging = true))
        assertEquals(LocalWait.COMING, wait(isThere = false, charging = true))
        assertEquals(LocalWait.NOT_WANTED, wait(isThere = false, isWanted = false))
        assertEquals("No download is offered to a phone that can't use it", LocalWait.MEMORY, wait(hasMemory = false, isThere = false, isWanted = false))
        assertEquals("Notes come when the model is there", LocalWait.COMING.short)
        for (told in LocalWait.entries.flatMap { listOf(it.told, it.short, privately(it)) }) assertFalse(told, Regex("LLM|inference", RegexOption.IGNORE_CASE).containsMatchIn(told))
    }

    // MARK: After it, and what the shared code tells

    @Test fun baruchStaysUntilTheModelHasWrittenAndTheNextCallGoesFirst() {
        val after = AfterCall().apply { begin() }
        assertEquals(AfterCall.Next.WORK, after.next(isRunning = true, hasUnsaved = false, now = 0, writesHere = true))
        assertEquals(AfterCall.Next.WRITE, after.next(false, true, 1, writesHere = true))
        assertEquals(AfterCall.Next.SAVE, after.next(false, true, 2))
        assertEquals("Also for an older call, without one before it", AfterCall.Next.WRITE, AfterCall().next(false, false, 3, writesHere = true))
        assertEquals(AfterCall.Next.REST, AfterCall().next(false, false, 4))
    }
    @Test fun aPrivateCallIsToldOfWithWhatItWaitsFor() {
        for (wait in LocalWait.entries) for (hasKey in listOf(true, false)) {
            assertEquals("The transcript is saved" to wait.told, AfterCall.told(isWritten = false, isUnsaved = false, hasKey, recording = null, wait = wait.told))
            assertEquals("Your notes are ready" to null, AfterCall.told(isWritten = true, isUnsaved = false, hasKey, recording = null, wait = wait.told))
        }
    }
    @Test fun theNotificationOfACallSaysPrivate() {
        assertEquals("Private: listening to your WhatsApp call", CallService.listeningTo("WhatsApp", true))
        assertEquals("Listening to the room", CallService.listeningTo(null, false))
    }
    @Test fun theMarksOfACallAreRead() {
        fun call(more: String) = PastCall(JSONObject("""{"id":"A","title":"T","appName":"Zoom","began":1,"duration":60$more}"""))
        call("").let { assertFalse(it.isPrivate || it.waitsForModel || it.isWriting) }
        call(""","isPrivate":true,"waitsForModel":true""").let { assertTrue(it.isPrivate && it.waitsForModel) }
        assertTrue(call(""","isPrivate":true,"status":"Writing the notes…"""").isWriting)
        assertFalse(call(""","isPrivate":true,"status":"Final notes not written"""").isWriting)
    }
    /** The list of calls has only what is searched for. */
    @Test fun aSearchDoesNotHideHowItWentOn() {
        fun call(more: String) = PastCall(JSONObject("""{"id":"A","title":"T","appName":"Zoom","began":1,"duration":60$more}"""))
        assertEquals(OverNotes.Rest.FAILED, OverNotes.after(null, mayWrite = true)); assertEquals(OverNotes.Rest.WAITS, OverNotes.after(null, mayWrite = false))
        assertEquals(OverNotes.Rest.WRITES, OverNotes.after(call(""","status":"Writing the notes…""""), true))
        assertEquals(OverNotes.Rest.WAITS, OverNotes.after(call(""","waitsForModel":true,"status":"Final notes not written""""), true))
        assertEquals(OverNotes.Rest.FAILED, OverNotes.after(call(""","status":"Final notes not written""""), false))
        assertEquals(OverNotes.Rest.WRITTEN, OverNotes.after(call(""), true))
    }

    @Test fun notesAreOnlyPromisedWhereThereCanBeAny() {
        for (wait in listOf(LocalWait.MEMORY, LocalWait.UNUSABLE)) { assertFalse("notes" in promised(wait)); assertTrue("without notes" in afterwards(wait)) }
        assertTrue("notes after the call" in promised(LocalWait.NOT_WANTED))
    }

    // MARK: Making a call private

    private val later = mutableListOf<Pair<Long, () -> Unit>>(); private val log = mutableListOf<String>(); private var isPrivate = false
    private val making = MakingPrivate({ log += "sent" }, { isPrivate }, { log += if (it) "held" else "goes on" }) { wait, what -> later += wait to what }
    private fun second() { val (wait, what) = later.removeAt(0); assertEquals(1_000, wait); what() }
    @Test fun itIsHeldUntilTheCallSaysThatItIsPrivate() {
        making.begin(); assertEquals(listOf("held", "sent"), log)
        isPrivate = true; making.isDone()
        assertEquals(listOf("held", "sent", "goes on"), log)
        second(); assertEquals(3, log.size); assertFalse(making.hasFailed); assertTrue(later.isEmpty())
    }
    @Test fun itIsTriedOnceMoreAndThenTheUserIsTold() {
        making.begin(); second()
        assertEquals(listOf("held", "sent", "sent"), log); assertFalse(making.hasFailed)
        second(); assertTrue(making.hasFailed); assertEquals("goes on", log.last())
        making.begin(); assertFalse("Again", making.hasFailed)
        second(); isPrivate = true; second()
        assertFalse(making.hasFailed); assertEquals("goes on", log.last())
    }
}
