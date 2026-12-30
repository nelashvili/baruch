package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Once a call is over nothing more is asked for it but its names, its last translations and its final notes. */
class PhoneEndTest {
    private fun TestPhone.Told.isLive() = kind == "ask" && json.has("schema") && json.optString("effort") != "high" && "followUps" in json.getString("schema")
    private fun TestPhone.liveNotes() = told.count { it.isLive() }
    private fun TestPhone.answers() = last("live").getJSONArray("answers")

    /** A call with enough said for notes, that has asked for nothing but one answer. */
    private fun talking(settings: JSONObject = TestPhone.settings()) = TestPhone(settings = settings).apply {
        load(); start()
        repeat(6) { say("We went through the plan for the launch in May and what is still open for the team.") }
        perform("answerNow", "text" to "When is the launch?")
        rest(1000)
    }

    @Test fun withoutAKeyNoLiveNotesAreAskedForAfterTheCall() {
        talking().use { phone ->
            val answer = phone.asks.last { !it.json.has("schema") && "When is the launch?" in it.json.getString("prompt") }
            phone.perform("settings", "settings" to TestPhone.settings().put("hasKey", false))
            phone.perform("stop", "text" to "user")
            assertEquals(0, phone.liveNotes())
            phone.rest(1000)
            phone.answer(answer.id, "In May.")
            phone.rest(300_000)
            assertEquals("An answer on its way still comes", "In May.", phone.answers().getJSONObject(0).getString("text"))
            assertEquals(0, phone.liveNotes())
            // Nor by hand: there is no call to update them for.
            phone.perform("updateNotes"); phone.rest(1000)
            assertEquals(0, phone.liveNotes())
        }
    }

    @Test fun noneAreAskedForWhenTheFinalNotesAreAlreadyBeingWritten() {
        talking().use { phone ->
            phone.rest(3000)  // Saved, so its final notes can be asked for.
            phone.perform("writeNotes", "id" to TestPhone.CALL); phone.rest(100)
            assertTrue(phone.asks.any { it.json.optString("effort") == "high" })
            phone.perform("stop", "text" to "user")
            phone.rest(300_000)
            assertEquals(0, phone.liveNotes())
        }
    }

    @Test fun anotherKeyIsTriedAtOnce() {
        TestPhone().use { phone ->
            phone.load(); phone.start()
            phone.perform("translate", "text" to "hebrew"); phone.rest(1000)
            fun fail() { for (ask in phone.asks) phone.reply(ask.id, JSONObject().put("error", "key")) }
            phone.say("We went through the plan for the launch in May and what is still open for the team.")
            repeat(3) { phone.perform("answerNow"); phone.rest(500); fail(); phone.rest(500) }
            assertTrue(phone.last("live").has("error"))
            val before = phone.asks.size
            phone.say("And the price stays as it was last year."); phone.rest(1000)
            assertEquals("It is left alone", before, phone.asks.size)
            phone.perform("settings", "settings" to TestPhone.settings().put("keyNumber", 1)); phone.rest(1000)
            assertTrue(!phone.last("live").has("error"))
            assertTrue(phone.asks.size > before)
        }
    }

    @Test fun aRefusedKeyIsToldAsThatAndLeftAlone() {
        TestPhone().use { phone ->
            phone.load(); phone.start()
            phone.say("We went through the plan for the launch in May and what is still open for the team.")
            repeat(3) { phone.perform("answerNow"); phone.rest(500); for (ask in phone.asks) phone.reply(ask.id, JSONObject().put("error", "keyRefused")); phone.rest(500) }
            assertEquals("Anthropic doesn't accept your key. Change it in Settings, then try again.", phone.last("live").getString("error"))
            val before = phone.asks.size
            phone.say("And the price stays as it was last year."); phone.rest(1000)
            assertEquals(before, phone.asks.size)
        }
    }

    @Test fun anUpdateOnItsWayIsCalledOff() {
        talking().use { phone ->
            phone.perform("updateNotes"); phone.rest(100)
            val update = phone.told.last { it.isLive() }
            phone.perform("settings", "settings" to TestPhone.settings().put("hasKey", false))
            phone.perform("stop", "text" to "user")
            assertTrue(phone.told.any { it.kind == "cancel" && it.id == update.id })
            phone.rest(1000)
            assertEquals(false, phone.last("live").getBoolean("isUpdatingNotes"))
        }
    }
}
