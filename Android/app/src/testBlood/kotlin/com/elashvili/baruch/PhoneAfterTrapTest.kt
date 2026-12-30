package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test

/** What a step left out because it had trapped twice (core/traps/phone_traps.blood) is made good later, or counts as not done. */
class PhoneAfterTrapTest {
    @Before fun needsTraps() = assumeTrue(System.getProperty("hasTraps") == "true")

    private fun TestPhone.Told.isFinal() = kind == "ask" && json.optString("effort") == "high"
    private fun TestPhone.finals() = told.filter { it.isFinal() }
    private fun TestPhone.liveNotes() = asks.filter { "followUps" in it.json.optString("schema") }
    private fun TestPhone.status() = last("calls").getJSONArray("calls").getJSONObject(0).optString("status")
    private fun TestPhone.stop(text: String = "user") = perform("stop", "text" to text)
    private fun settings(hasKey: Boolean = true) = TestPhone.settings().put("hasKey", hasKey)
    private fun String.count(text: String) = split(text).size - 1

    /** Of a call that is over: its final notes come from every line, each once and in the order they were said. */
    private fun TestPhone.assertFinalNotesCover(vararg lines: String) {
        rest(30_000)
        assertEquals(lines.toList(), transcript())
        val prompt = finals().single().json.getString("prompt")
        for (line in lines) assertEquals(line, 1, prompt.count(line))
        assertEquals(lines.sortedBy(prompt::indexOf), lines.toList())
        answer(finals().single().id, """{"summary":"All agreed.","decisions":[],"actionItems":[]}""")
        rest(1000)
        assertTrue(last("done").getBoolean("isWritten"))
        assertEquals(1, told.count { it.kind == "done" })
        assertEquals("All agreed.", saved().getJSONObject("final").getString("summary"))
    }
    private fun phone(settings: JSONObject = settings(), work: TestPhone.() -> Unit) = TestPhone(settings = settings).use { it.load(); it.work() }

    @Test fun notesBeginAfterAStartThatTrapped() = phone {
        start(background = "BEGIN TRAP2")
        say("We launch in May, and Dana writes the plan for all of it until Friday."); rest(50_000)
        assertTrue("There are live notes", liveNotes().any { "We launch in May" in it.json.getString("prompt") })
        say("And the price stays."); rest(5000)
        stop()
        assertFinalNotesCover("We launch in May, and Dana writes the plan for all of it until Friday.", "And the price stays.")
    }

    @Test fun aLanguagePickedBeforeAStartThatTrappedIsStillTranslatedInto() = phone {
        start(background = "BEGIN TRAP2")
        say("שלום, מדברת דנה מהמשרד.", language = "hebrew"); rest(3000)
        assertTrue(asks.any { "interpreter" in it.json.getString("instructions") })
    }

    @Test fun notesBeginAfterAKeyThatTrapped() = phone(settings(hasKey = false)) {
        start()
        say("We launch in May."); rest(3000)
        perform("settings", "settings" to settings(), "text" to "COMMAND TRAP2"); rest(3000)
        assertEquals("", last("live").optString("error"))
        say("And the price stays."); rest(3000)
        stop()
        assertFinalNotesCover("We launch in May.", "And the price stays.")
    }

    @Test fun whatWasTurnedOffInAStepThatTrappedIsOff() = phone {
        start(); rest(1000)
        perform("settings", "settings" to settings().put("looksThingsUp", false).put("searchesWeb", false), "text" to "COMMAND TRAP2"); rest(500)
        val before = asks.size
        say("What is the dollar rate today, can someone look it up?"); rest(1000)
        perform("lookUp"); rest(5000)
        assertTrue(asks.drop(before).none { it.json.getString("tools") in listOf("web", "accounts") || "just_said" in it.json.getString("prompt") })
    }

    @Test fun aLineThatTrappedIsInTheFinalNotes() {
        for (isMe in listOf(false, true)) phone {
            start()
            say("We launch in May."); rest(5000)
            say("HEAR TRAP2 And the price stays.", isMe = isMe, voice = 3); rest(5000)
            say("So that is all for today."); rest(5000)
            // Those are handed on late: the live notes have them too.
            perform("updateNotes"); rest(100)
            assertTrue("HEAR TRAP2" in liveNotes().last().json.getString("prompt"))
            stop()
            assertFinalNotesCover("We launch in May.", "HEAR TRAP2 And the price stays.", "So that is all for today.")
        }
    }

    @Test fun oneThatTrappedRightBeforeTheEndIsToo() = phone {
        start()
        say("We launch in May."); rest(5000)
        for (n in 1..3) { say("HEAR TRAP2 And number $n."); rest(10) }
        stop()
        assertFinalNotesCover("We launch in May.", "HEAR TRAP2 And number 1.", "HEAR TRAP2 And number 2.", "HEAR TRAP2 And number 3.")
    }

    @Test fun aLineThatWaitedAndTrappedHoldsUpNothing() = phone {
        start()
        say("RELEASE TRAP2 I will write the plan.", isMe = true); rest(10_000)
        say("I also call the printer.", isMe = true); rest(20_000)
        perform("updateNotes"); rest(100)
        for (line in listOf("RELEASE TRAP2", "I also call the printer.")) assertTrue(line, line in liveNotes().last().json.getString("prompt"))
        assertTrue("${warnings.size}", warnings.size < 10)
        stop()
        assertFinalNotesCover("RELEASE TRAP2 I will write the plan.", "I also call the printer.")
    }

    @Test fun theirNamesAreThoseTheUserGave() = phone {
        start()
        say("HEAR TRAP2 We launch in May.", voice = 1)
        stop()
        // Before the notes begin the last look for names is still on its way, or none was needed.
        rest(500)
        finals().forEach { reply(it.id, JSONObject().put("error", "Overloaded")) }
        rest(10_000)
        finals().drop(1).forEach { reply(it.id, JSONObject().put("error", "Overloaded")) }
        rest(1000)
        assertFalse(last("done").getBoolean("isWritten"))
        val was = saved().getJSONArray("transcript").getJSONObject(0).optString("name").ifEmpty { "Them" }
        perform("renameSpeaker", "id" to TestPhone.CALL, "was" to was, "name" to "Dana"); rest(500)
        perform("writeNotes", "id" to TestPhone.CALL); rest(30_000)
        assertTrue(Regex("Dana[^\n]*HEAR TRAP2 We launch in May").containsMatchIn(finals().last().json.getString("prompt")))
    }

    @Test fun namesGivenInAStepThatTrappedHold() = phone {
        start()
        say("We launch in May.", voice = 1); rest(3000)
        val was = saved().getJSONArray("transcript").getJSONObject(0).optString("name").ifEmpty { "Them" }
        perform("renameSpeaker", "id" to TestPhone.CALL, "was" to was, "name" to "Dana", "text" to "COMMAND TRAP2"); rest(3000)
        perform("renameCall", "id" to TestPhone.CALL, "name" to "Launch", "text" to "COMMAND TRAP2"); rest(3000)
        assertEquals("Dana", saved().getJSONArray("transcript").getJSONObject(0).getString("name"))
        assertEquals("Launch", saved().getString("title"))
        stop(); rest(1000)
        perform("renameSpeaker", "id" to TestPhone.CALL, "was" to "Dana", "name" to "Rina", "text" to "COMMAND TRAP2"); rest(1000)
        assertEquals("Rina", saved().getJSONArray("transcript").getJSONObject(0).getString("name"))
    }

    @Test fun aFileThatTrappedIsToldOfOrGone() = phone {
        perform("addFile", "name" to "Offer.txt", "pages" to org.json.JSONArray(listOf("The price is 40 dollars.")), "text" to "COMMAND TRAP2"); rest(500)
        assertEquals("Offer.txt", last("fileProblem").getString("name"))
        perform("addFile", "name" to "Offer.txt", "pages" to org.json.JSONArray(listOf("The price is 40 dollars."))); rest(500)
        start(); rest(500)
        val id = last("live").getJSONArray("files").getJSONObject(0).getString("id")
        perform("removeFile", "id" to id, "text" to "COMMAND TRAP2"); rest(500)
        assertEquals(0, last("live").getJSONArray("files").length())
        say("What is the price in the offer?"); rest(500)
        perform("answerNow", "text" to "What is the price in the offer?"); rest(500)
        assertTrue(asks.none { "40 dollars" in it.json.getString("prompt") })
    }

    @Test fun aSavedCallThatTrapsIsToldOf() {
        val call = """{"id":"AAAAAAAA-0000-4000-8000-000000000009","title":"READ TRAP2","appName":"Zoom","began":787100000.5,"duration":60,"isHebrew":false,"userName":"","participants":[],"background":"","transcript":[],"notes":{"summary":"A","decisions":[],"followUps":[]}}"""
        TestPhone(mapOf("calls/AAAAAAAA-0000-4000-8000-000000000009.json" to call)).use { phone ->
            phone.load(); phone.rest(500)
            assertTrue(phone.last("calls").getString("problem").startsWith("1 saved call couldn't be read."))
            assertEquals("READ TRAP2", phone.saved("AAAAAAAA-0000-4000-8000-000000000009").getString("title"))
        }
    }

    @Test fun anEndThatTrappedLeavesNothingBehind() = phone {
        start()
        say("We launch in May.", isMe = true)
        perform("answerNow", "text" to "When is the launch?"); rest(500)
        stop("COMMAND TRAP2"); rest(500)
        val asked = asks.size
        assertFalse(last("done").getBoolean("isWritten"))
        assertEquals("idle", last("live").getString("state"))
        assertEquals(0, last("live").getJSONArray("answers").length())
        rest(60_000)
        assertEquals("Nothing is asked after the call", asked, asks.size)
        assertEquals("Final notes not written", status())
        perform("writeNotes", "id" to TestPhone.CALL)
        rest(1000)
        assertTrue("We launch in May." in finals().single().json.getString("prompt"))
    }

    @Test fun aNewStartEndsACallWhoseEndNeverGotThrough() = phone {
        start()
        say("We launch in May."); rest(100)
        stop("COMMAND TRAP4"); rest(100)
        assertEquals("listening", last("live").getString("state"))
        start(OTHER)
        say("Another call."); rest(3000)
        stop(); rest(1000)
        assertEquals(listOf("We launch in May."), transcript())
        assertEquals(listOf("Another call."), transcript(OTHER))
        assertEquals(setOf(TestPhone.CALL, OTHER), finals().map { if ("Another call." in it.json.getString("prompt")) OTHER else TestPhone.CALL }.toSet())
    }

    @Test fun aCallThatCannotBeSavedStillEnds() = phone {
        start()
        say("One."); rest(5000)
        say("TRAP4"); rest(100)
        stop(); rest(5000)
        assertTrue(last("done").getBoolean("isSaved"))
        assertFalse(last("done").getBoolean("isWritten"))
        assertEquals(1, told.count { it.kind == "done" })
        assertEquals(listOf("One."), transcript())
        start(OTHER)
        say("Another call."); rest(3000)
        assertEquals(listOf("Another call."), transcript(OTHER))
    }

    @Test fun aReplyThatCannotEvenFailHoldsUpNoLaterNotes() = phone {
        start()
        say("We went through the plan for the launch in May and what is still open for the team."); rest(500)
        perform("updateNotes"); rest(100)
        answer(liveNotes().last().id, """{"summary":"REPLY TRAP3","decisions":[],"followUps":[],"memory":[]}"""); rest(1000)
        assertFalse(last("live").getBoolean("isUpdatingNotes"))
        val before = liveNotes().size
        perform("updateNotes"); rest(100)
        assertEquals(before + 1, liveNotes().size)
    }

    private companion object { const val OTHER = "AAAAAAAA-0000-4000-8000-000000000002" }
}
