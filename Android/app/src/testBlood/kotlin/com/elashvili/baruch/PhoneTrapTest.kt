package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test

/** Real traps in the core (core/traps/phone_traps.blood), in the middle of what it does. No word that was said may be lost by one, and the call goes on. */
class PhoneTrapTest {
    @Before fun needsTraps() = assumeTrue(System.getProperty("hasTraps") == "true")

    /** Where the word that stops it goes in, and everything else as usual. */
    private class Words(val answer: String = "X", val lookup: String = "X", val translation: String = "X", val notes: String = "X", val said: String = "X", val told: String = "X")

    private val asks = mutableListOf<String>()

    /** A call with an answer in pieces, a lookup, a translation and final notes. Gives back all that was told, without what differs each time. */
    private fun call(words: Words): Pair<List<String>, TestPhone> {
        val phone = TestPhone()
        asks.clear()
        phone.load()
        phone.start()
        val answered = mutableSetOf<Int>()
        fun answerAll() {
            for (ask in phone.asks) {
                if (!answered.add(ask.id)) continue
                val instructions = ask.json.getString("instructions"); val tools = ask.json.getString("tools")
                val what = when {
                    "interpreter" in instructions -> "translation"
                    "Write the final notes." in ask.json.getString("prompt") -> "final"
                    tools == "web" -> "web"
                    tools == "accounts" -> "briefing"
                    "something to look up now for just_said" in ask.json.getString("prompt") -> "choice"
                    ask.json.has("schema") -> "notes"
                    "Update the hints" in ask.json.getString("prompt") -> "hints"
                    "from before this call" in ask.json.getString("prompt") -> "topic"
                    else -> "answer"
                }
                asks += what
                when (what) {
                    "translation" -> phone.answer(ask.id, "<line>שורה ${words.translation}</line>")
                    "final" -> phone.answer(ask.id, """{"summary":"All agreed ${words.notes}.","decisions":[],"actionItems":[]}""")
                    "web" -> phone.answer(ask.id, "- The rate is 3.61 ${words.lookup} [example.com]")
                    "choice" -> phone.answer(ask.id, """{"kind":"web","query":"dollar rate"}""")
                    "notes" -> phone.answer(ask.id, """{"summary":"They talk.","decisions":[],"followUps":[],"memory":[]}""")
                    "answer" -> {
                        for (piece in listOf("Say ", "yes ${words.answer}", ", gladly.")) { phone.reply(ask.id, JSONObject().put("text", piece)); phone.rest(100) }
                        phone.answer(ask.id, "Say yes ${words.answer}, gladly.")
                    }
                    else -> phone.answer(ask.id, "[nothing]")
                }
            }
        }
        phone.perform("translate", "text" to "hebrew")
        repeat(40) { second ->
            if (second == 2) phone.say("So what is the dollar rate today, and can you tell us?")
            if (second == 8) phone.say("I will send it ${words.said} ${words.told} 🙂 tomorrow.", isMe = true)
            if (second == 14) phone.say("שלום, מדברת דנה.", language = "hebrew")
            phone.rest(1000)
            answerAll()
        }
        phone.perform("stop", "text" to "user")
        repeat(20) { phone.rest(1000); answerAll() }
        val ids = mutableMapOf<String, String>()
        return phone.told.map { told -> ID.replace("${told.kind} ${told.id} ${plain(told.json)}") { ids.getOrPut(it.value) { "id ${ids.size}" } } } to phone
    }

    private fun assertWhole(phone: TestPhone, said: String = "X", told: String = "X") {
        assertEquals(listOf("So what is the dollar rate today, and can you tell us?", "I will send it $said $told 🙂 tomorrow.", "שלום, מדברת דנה."), phone.transcript())
        assertEquals(1, phone.told.count { it.kind == "done" })
        assertTrue(phone.last("done").getBoolean("isSaved"))
        // The next call is as good as any.
        phone.start("AAAAAAAA-0000-4000-8000-000000000002")
        phone.say("One more."); phone.rest(5000)
        assertEquals(listOf("One more."), phone.transcript("AAAAAAAA-0000-4000-8000-000000000002"))
    }

    private val places: Map<String, (String) -> Words> = mapOf(
        "answer" to { Words(answer = it) }, "lookup" to { Words(lookup = it) }, "translation" to { Words(translation = it) }, "final notes" to { Words(notes = it) },
        "save" to { Words(said = it) }, "screen" to { Words(told = "TELL $it") },
    )

    @Test fun reachesEveryPlace() {
        call(Words()).second.use { phone ->
            assertTrue("$asks", asks.containsAll(listOf("translation", "final", "web", "choice", "answer", "briefing")))
            assertEquals(emptyList<String>(), phone.warnings)
            assertWhole(phone)
            assertEquals("All agreed X.", phone.saved().getJSONObject("final").getString("summary"))
        }
    }

    @Test fun afterOneTrapEverythingIsAsWithout() {
        for ((place, words) in places) {
            val usual = call(words("TRAP0")).let { (told, phone) -> phone.close(); told }
            val (told, phone) = call(words("TRAP1"))
            phone.use {
                assertTrue("$place: ${phone.warnings}", phone.warnings.isNotEmpty() && phone.warnings.all { it.endsWith(", 0") })
                assertEquals(place, usual, told.map { it.replace("TRAP1", "TRAP0") })
            }
        }
    }

    @Test fun afterMoreTrapsTheCallGoesOnAndNothingSaidIsLost() {
        for (trap in listOf("TRAP2", "TRAP3")) for ((place, words) in places) {
            call(words(trap)).second.use { phone ->
                assertTrue("$place, $trap", phone.warnings.any { it.endsWith(", 1") })
                val all = words(trap)
                assertWhole(phone, all.said, all.told)
                if (place != "final notes" && place != "save") assertEquals("$place, $trap", "All agreed X.", phone.saved().getJSONObject("final").getString("summary"))
                // The user can ask for them again.
                else assertEquals("Final notes not written", phone.told.last { it.kind == "calls" && it.json.getJSONArray("calls").length() == 1 }.json.getJSONArray("calls").getJSONObject(0).getString("status"))
            }
        }
    }

    @Test fun whatIsSavedStaysWhenSavingNeverWorksAgain() {
        TestPhone().use { phone ->
            phone.load(); phone.start()
            phone.say("One."); phone.rest(5000)
            phone.say("TRAP4"); phone.rest(20_000)
            assertEquals(listOf("One."), phone.transcript())
            assertTrue("It doesn't try all the time", phone.warnings.size < 60)
        }
    }

    private companion object { val ID = Regex("[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}") }
}
