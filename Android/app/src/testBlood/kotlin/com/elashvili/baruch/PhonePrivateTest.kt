package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import kotlin.random.Random

/**
 * Private calls made up by chance, with traps anywhere as in PhoneRandomTrapTest: some from the start, some from the middle. Whatever happens, nothing
 * said in private is asked of Claude, every line is saved, and the notes come from the phone, at the latest when nothing traps any more.
 */
class PhonePrivateTest {
    @Before fun needsTraps() = assumeTrue(System.getProperty("hasTraps") == "true")

    @Test fun nothingSaidInPrivateIsAskedOfClaude() {
        var traps = 0; var private = 0; var local = 0
        for (number in 1..20) TestPhone(settings = settings("CHANCE $number")).use { phone ->
            val random = Random(number); val name = "CHANCE $number"
            val said = mutableListOf<String>(); val secret = mutableListOf<String>()
            var seen = 0
            fun isPrivate() = phone.told.lastOrNull { it.kind == "live" }?.json?.optBoolean("isPrivate") == true
            fun rest(milliseconds: Long) {
                val end = phone.ms + milliseconds
                while (phone.ms < end) {
                    phone.rest(minOf(1000, end - phone.ms))
                    val new = phone.told.drop(seen).filter { it.kind == "ask" }
                    seen = phone.told.size
                    for (ask in new) {
                        if (ask.json.optBoolean("isLocal")) local++
                        else for (words in secret) assertTrue("$name asked Claude about: $words", words !in ask.json.toString())
                        phone.answer(ask.id, when {
                            !ask.json.optBoolean("isLocal") -> "- Yes"
                            "points" in ask.json.getString("schema") -> """{"points":["A point."],"decisions":[],"tasks":[]}"""
                            else -> """{"title":"A talk","summary":["From the phone."],"decisions":[],"actionItems":[]}"""
                        })
                    }
                }
            }
            phone.load()
            val fromStart = number % 2 == 0
            phone.perform("start", "start" to JSONObject().put("id", TestPhone.CALL).put("appName", "Zoom").put("participants", org.json.JSONArray()).put("background", "").put("microphoneOnly", false).put("language", "english").put("isPrivate", fromStart))
            repeat(40) { n ->
                if (n == 20 && !fromStart) phone.perform("makePrivate")
                rest(random.nextLong(1, 5000))
                val words = "w${n}a w${n}b w${n}c w${n}d w${n}e " + "and so on ".repeat(30) + "?"
                said += words
                if (isPrivate()) secret += "w${n}a w${n}b w${n}c"
                phone.say(words, voice = 1)
                when (random.nextInt(8)) { 0 -> phone.perform("answerNow", "text" to words); 1 -> phone.perform("updateNotes"); 2 -> phone.perform("lookUp"); 3 -> phone.perform("translate", "text" to "hebrew") }
            }
            phone.perform("stop", "text" to "user")
            rest(200_000)
            traps += phone.warnings.size
            phone.perform("settings", "settings" to settings("Noa"))
            // The step that makes it private can trap each time. Then the call says so, by not being called private.
            if (!phone.saved().optBoolean("isPrivate")) { assertTrue("$name says it is private", secret.isEmpty()); return@use }
            private++
            rest(60_000)
            var tries = 0
            while (!phone.saved().has("final") && tries++ < 5) { phone.perform("writeNotes", "id" to TestPhone.CALL); rest(60_000) }
            assertEquals(name, said.map { it.trim() }, phone.transcript().map { it.trim() })
            assertEquals(name, "From the phone.", phone.saved().getJSONObject("final").getString("summary"))
        }
        println("$private private calls, $local requests to the phone, $traps traps")
        assertTrue("There were traps, and private calls: $traps, $private", traps > 20 && private >= 15)
    }

    private fun settings(name: String) = TestPhone.settings().put("userName", name).put("hasLocalModel", true)
}
