package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class LocalNotesTest {
    private val log = CopyOnWriteArrayList<String>()
    private val replies = LinkedBlockingQueue<Pair<Int, JSONObject>>()

    /** Answers with `answer`, or takes until it is stopped when that is null. */
    private inner class Made(private val answer: String?) : LocalModel {
        init { log += "loaded" }
        override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String {
            log += "asked $prompt"
            val stops = LinkedBlockingQueue<Unit>()
            // The first is as one that comes too early.
            var count = 0
            begun { if (count++ > 0) stops.add(Unit) }
            try {
                if (answer != null) return answer
                assertTrue("It was never stopped", stops.poll(10, TimeUnit.SECONDS) != null)
                log += "stopped"
                error("Stopped")
            } finally { ended() }
        }
        override fun close() { log += "closed" }
    }
    private fun ask(prompt: String, seconds: Double = 1800.0) = JSONObject().put("isLocal", true).put("instructions", "I").put("prompt", prompt).put("schema", "{}").put("seconds", seconds)
    private fun LocalNotes.ask(id: Int, prompt: String, seconds: Double = 1800.0) = ask(id, ask(prompt, seconds)) { replies += id to it }
    private fun reply() = replies.poll(10, TimeUnit.SECONDS) ?: throw AssertionError("No reply: $log")
    private fun until(what: String) { repeat(200) { if (what in log) return; Thread.sleep(25) }; throw AssertionError("Never $what: $log") }

    @Test fun anAnswerIsLikeOneFromClaude() {
        val notes = LocalNotes { Made("""{"title":"T"}""") }
        val lengths = CopyOnWriteArrayList<Int>()
        notes.onAnswer = { _, characters -> lengths += characters }
        notes.ask(7, "said")
        val (id, reply) = reply()
        assertEquals(7, id)
        assertEquals("""{"title":"T"}""", reply.getString("text"))
        assertTrue(reply.getBoolean("isEnd")); assertEquals(0.0, reply.getDouble("usd"), 0.0)
        assertEquals(setOf("isEnd", "text", "inputTokens", "outputTokens", "usd", "toolsUsed", "webQueries"), reply.keys().asSequence().toSet())
        assertEquals(listOf(4), lengths)
    }
    @Test fun itIsLoadedOnceForWhatComesTogetherAndClosedSoonAfter() {
        val busy = CopyOnWriteArrayList<Boolean>()
        val notes = LocalNotes(closesAfter = 300) { Made("{}") }.apply { onChange = { busy += isAsking } }
        notes.ask(1, "a"); notes.ask(2, "b"); reply(); reply()
        until("closed")
        assertEquals(listOf("loaded", "asked a", "asked b", "closed"), log)
        assertEquals("Told as over once nothing is left", listOf(true, true, false), busy)
    }
    @Test fun cancellingStopsItAndFreesTheMemoryAtOnce() {
        val notes = LocalNotes(closesAfter = 3_600_000) { Made(null) }
        notes.ask(1, "a"); notes.ask(2, "never")
        until("asked a")
        notes.cancel(2); notes.cancel(1); notes.cancel(99)
        until("closed")
        assertTrue("stopped" in log); assertFalse("asked never" in log)
        assertNull("Nobody waits for it any more", replies.poll(200, TimeUnit.MILLISECONDS))
    }
    @Test fun itMakesRoomForTheSpeechModelsAndWaitsForThemToBeClosed() {
        val notes = LocalNotes(closesAfter = 3_600_000) { Made(if (log.count { it == "loaded" } == 0) null else "{}") }
        notes.ask(1, "a"); until("asked a")
        notes.makeRoom()
        assertEquals("It is closed by the time the speech models load", "closed", log.last())
        notes.ask(2, "b")
        assertNull(replies.poll(300, TimeUnit.MILLISECONDS))
        assertEquals(1, log.count { it == "loaded" })
        notes.goOn()
        assertEquals(2, reply().first)
    }
    @Test fun whatTakesTooLongFails() {
        LocalNotes { Made(null) }.ask(1, "a", seconds = 0.3)
        assertEquals("it took too long.", reply().second.getString("error"))
        assertTrue("stopped" in log)
    }
    @Test fun whatWasCutOffOrDoesNotLoadIsAnError() {
        LocalNotes { Made("""{"title":"T""") }.ask(1, "a")
        assertEquals("its answer couldn't be read.", reply().second.getString("error"))
        // As a library that this phone can't load.
        LocalNotes { throw UnsatisfiedLinkError("the word TALKZEBRA") }.ask(2, "b")
        assertEquals("the model doesn't run on this phone.", reply().second.getString("error"))
    }

    // MARK: Phones it doesn't suit

    private val saved = FakePreferences()
    private fun model(open: (LocalTries.Place) -> LocalModel) = TriedModel(LocalTries(FakePreferences(saved.saved)), open)
    private fun TriedModel.answer() = answer("", "", "", 0, {}, {})

    @Test fun itGoesToTheProcessorWhenTheGraphicsChipRefuses() {
        val places = mutableListOf<LocalTries.Place>()
        val model = model { places += it; if (it == LocalTries.Place.GPU) error("No OpenCL") else Made("{}") }
        model.answer(); model.close()
        assertEquals(LocalTries.Place.entries, places)
        assertEquals("It may only have been short of memory", LocalTries.Place.GPU, LocalTries(saved).place)
    }
    @Test fun aModelThatEndsTheAppIsNotTriedForEver() {
        for (place in listOf(LocalTries.Place.GPU, LocalTries.Place.GPU, LocalTries.Place.CPU, LocalTries.Place.CPU)) {
            assertEquals(place, LocalTries(saved).place)
            model { assertEquals(place, it); Made("{}") }  // It loads, and at the first answer the app is gone.
        }
        assertNull(LocalTries(saved).place)
        assertTrue(runCatching { model { Made("{}") } }.isFailure)
        LocalTries(saved).forget()
        assertEquals(LocalTries.Place.GPU, LocalTries(saved).place)
    }
    @Test fun anAnswerForgetsWhatWasBefore() {
        model { Made("{}") }
        repeat(5) { model { Made("{}") }.apply { answer(); answer(); close() } }
        assertEquals(LocalTries.Place.GPU, LocalTries(saved).place)
    }
    /** Android may have ended it for the user, or for an update. */
    @Test fun anEndThatHadNothingToDoWithItDoesNotCount() {
        repeat(5) { TriedModel(LocalTries(saved, endedByIt = { false })) { Made("{}") } }
        assertEquals(LocalTries.Place.GPU, LocalTries(saved, endedByIt = { false }).place)
    }
    @Test fun afterAWeekEachHasAnotherChance() {
        var now = 1_000_000_000_000
        fun tries() = LocalTries(saved, { now })
        repeat(2) { TriedModel(tries()) { Made("{}") } }
        assertEquals(LocalTries.Place.CPU, tries().place)
        now += LocalTries.WEEK - 1; assertEquals(LocalTries.Place.CPU, tries().place)
        now += 1; assertEquals(LocalTries.Place.GPU, tries().place)
        TriedModel(tries()) { Made("{}") }
        assertEquals("One more end is enough then", LocalTries.Place.CPU, tries().place)
    }
    @Test fun aChipThatLoadsTheModelButCanNotWriteIsNotUsedAgain() {
        class Bad : LocalModel {
            override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String { begun {}; ended(); error("Out of memory") }
            override fun close() { log += "bad closed" }
        }
        val places = mutableListOf<LocalTries.Place>()
        fun made() = model { places += it; if (it == LocalTries.Place.GPU) Bad() else { assertEquals("Never both at once", "bad closed", log.last()); Made("{}") } }
        assertEquals("The same request is answered", "{}", made().answer())
        assertEquals(LocalTries.Place.entries, places)
        assertEquals(LocalTries.Place.CPU, LocalTries(saved).place)
    }
    @Test fun oneThatWasStoppedSaysNothingAboutTheChip() {
        val model = model { Made(null) }
        assertTrue(runCatching { model.answer("", "", "", 0, { stop -> stop(); stop() }, {}) }.isFailure)
        assertEquals(LocalTries.Place.GPU, LocalTries(saved).place)
    }
    @Test fun aSecondTryIsAnotherOne() {
        val attempts = CopyOnWriteArrayList<Int>()
        val notes = LocalNotes { object : LocalModel {
            override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit) = "{}".also { attempts += attempt }
            override fun close() {}
        } }
        notes.ask(1, "a"); reply()
        notes.ask(2, ask("a").put("attempt", 3)) { replies += 2 to it }; reply()
        assertEquals(listOf(0, 3), attempts)
        Sampling.of(0).let { assertEquals(0.0, it.temperature, 0.0); assertEquals(1, it.topK) }
        Sampling.of(3).let { assertEquals(0.4, it.temperature, 0.0); assertEquals(3, it.seed); assertTrue("With one word to choose from it would be the same again", it.topK > 1) }
    }

    // MARK: A call begins meanwhile

    /** Runs it on a thread of its own, as the speech models are loaded. */
    private fun making(room: LocalNotes) = kotlin.concurrent.thread { room.makeRoom(); log += "room" }
    @Test fun roomIsOnlyThereOnceASlowLoadHasEnded() {
        val loads = java.util.concurrent.CountDownLatch(1)
        val notes = LocalNotes { log += "loading"; loads.await(); Made("{}") }
        notes.ask(1, "a"); until("loading")
        val thread = making(notes)
        Thread.sleep(400); assertFalse("Both would be loaded", "room" in log)
        loads.countDown(); thread.join(10_000)
        assertEquals(listOf("loading", "loaded", "closed", "room"), log)
    }
    @Test fun roomIsOnlyThereOnceASlowStopHasEnded() {
        val stops = java.util.concurrent.CountDownLatch(1)
        val notes = LocalNotes(closesAfter = 3_600_000) { object : LocalModel {
            override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String { begun {}; log += "asked"; stops.await(); ended(); error("Stopped") }
            override fun close() { log += "closed" }
        } }
        notes.ask(1, "a"); until("asked")
        val thread = making(notes)
        Thread.sleep(400); assertFalse("room" in log)
        stops.countDown(); thread.join(10_000)
        assertEquals(listOf("asked", "closed", "room"), log)
    }
    @Test fun aModelThatNeverClosesHoldsUpOneCallAndIsNotUsedAgain() {
        val never = java.util.concurrent.CountDownLatch(1); val changes = CopyOnWriteArrayList<Boolean>()
        val notes = LocalNotes(closesAfter = 3_600_000, patience = 500) { object : LocalModel {
            init { log += "loaded" }
            override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit) = "{}"
            override fun close() { log += "closing"; never.await() }
        } }.apply { onChange = { changes += isAsking } }
        try {
            notes.ask(1, "a"); reply()
            val first = making(notes); Thread.sleep(200); assertTrue(first.isAlive); assertFalse(notes.isStuck)
            first.join(5_000); assertFalse("The call would have no transcript", first.isAlive); assertTrue(notes.isStuck)
            notes.goOn()
            notes.ask(2, "b"); assertEquals("the model on this phone stopped.", reply().second.getString("error"))
            assertFalse(notes.isAsking); assertFalse(changes.last())
            val began = System.nanoTime(); making(notes).join(5_000)
            assertTrue("The next call doesn't wait", System.nanoTime() - began < 300_000_000)
            assertEquals(1, log.count { it == "loaded" })
        } finally { never.countDown() }
    }
    @Test fun oneThatNeverStopsWritingDoesNotKeepBaruchBusy() {
        val never = java.util.concurrent.CountDownLatch(1)
        val notes = LocalNotes(patience = 100) { object : LocalModel {
            override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String { begun {}; log += "asked"; never.await(); ended(); return "{}" }
            override fun close() {}
        } }
        try { notes.ask(1, "a"); until("asked"); making(notes).join(5_000); assertTrue(notes.isStuck); assertFalse(notes.isAsking) } finally { never.countDown() }
        assertNull(replies.poll(200, TimeUnit.MILLISECONDS))
    }
    @Test fun nothingBeginsFromTheMomentACallIsWaitedFor() {
        val notes = LocalNotes(closesAfter = 3_600_000) { Made("{}") }
        notes.ask(1, "a"); reply()
        notes.hold(); until("closed")
        notes.ask(2, "b")
        assertNull(replies.poll(300, TimeUnit.MILLISECONDS))
        // One that waits must not be in the way of this.
        making(notes).join(5_000); assertEquals("room", log.last())
        notes.cancel(2); notes.ask(3, "c"); notes.goOn()
        assertEquals(3, reply().first)
    }
    @Test fun aLoadedModelIsClosedAlsoWhenSomethingIsAskedAtThatMoment() {
        repeat(50) {
            log.clear(); replies.clear()
            val notes = LocalNotes(closesAfter = 3_600_000) { Made("{}") }
            notes.ask(1, "a"); reply()
            val asks = kotlin.concurrent.thread { notes.ask(2, "b") }
            val thread = making(notes); thread.join(5_000); asks.join()
            assertFalse("It waits for ever: $log", thread.isAlive)
            assertEquals("$log", log.count { it == "loaded" }, log.count { it == "closed" })
        }
    }
}
