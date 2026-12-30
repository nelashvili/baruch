package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import kotlin.random.Random

/**
 * Calls made up by chance, with traps anywhere and at any of the tries (`trap_by_chance` in core/traps/phone_traps.blood). Whatever happens, each line is
 * saved once, and either it was in the request for the final notes once, or the notes count as not written and can be asked for. Others with
 * -PtrapCalls=<first>-<last>. Not more than 100 at once: what a trapped step had allocated is lost until the tests end, and 1500 at once were killed.
 */
class PhoneRandomTrapTest {
    @Before fun needsTraps() = assumeTrue(System.getProperty("hasTraps") == "true")

    @Test fun everyLineIsSavedAndInTheFinalNotesOrTheyAreNotWritten() {
        val counts = IntArray(3)
        val (first, last) = (System.getProperty("trapCalls") ?: "1-15").split("-").map(String::toInt)
        for (number in first..last) Calls(number).use { it.run(counts) }
        println("${counts[0]} calls, ${counts[1]} with final notes at once, ${counts[2]} traps")
        assertTrue("There were traps, and calls that went well: ${counts.toList()}", counts[2] > counts[0] && counts[1] > counts[0] / 4)
    }

    private class Calls(private val number: Int) : AutoCloseable {
        private val random = Random(number)
        private val phone = TestPhone(settings = settings())
        private val said = mutableListOf<MutableList<String>>()
        private val waiting = mutableListOf<TestPhone.Told>()
        private var seen = 0
        private var words = 0
        private var hasKey = true

        fun settings(hasKey: Boolean = true) = TestPhone.settings().put("userName", "CHANCE $number").put("hasKey", hasKey)
        private fun id(call: Int) = "AAAAAAAA-0000-4000-8000-00000000000$call"
        private fun chance(percent: Int) = random.nextInt(100) < percent
        private fun JSONObject.prompt() = getString("prompt")
        override fun close() = phone.close()

        fun run(counts: IntArray) {
            phone.load()
            repeat(2) { call ->
                said += mutableListOf<String>()
                phone.start(id(call))
                repeat(20 + random.nextInt(40)) { something(call) }
                key(true, sure = chance(90))
                phone.perform("stop", "text" to "user")
                if (call == 1 || chance(50)) rest(90_000)
            }
            rest(200_000)
            counts[2] += phone.warnings.size
            // From now on nothing traps, so whatever can be asked for must come.
            phone.perform("settings", "settings" to settings().put("userName", "Noa"))
            for (call in 0..1) check(call, counts)
        }

        private fun key(has: Boolean, sure: Boolean) { if (sure && has != hasKey) { hasKey = has; phone.perform("settings", "settings" to settings(has)) } }

        private fun something(call: Int) {
            when (random.nextInt(20)) {
                in 0..11 -> {
                    val n = ++words
                    val text = "w${n}a w${n}b w${n}c w${n}d w${n}e${if (chance(30)) " what is it?" else "."}"
                    said[call] += text
                    phone.say(text, isMe = chance(40), voice = if (chance(70)) random.nextInt(3) else null)
                }
                12 -> phone.perform("answerNow", "text" to "What about it?")
                13 -> phone.perform("updateNotes")
                14 -> phone.perform("lookUp")
                15 -> phone.perform("renameSpeaker", "id" to id(call), "was" to listOf("Them", "Speaker 2").random(random), "name" to "Rina")
                16 -> phone.perform("translate", "text" to if (chance(50)) "hebrew" else null)
                17 -> key(!hasKey, sure = chance(30))
            }
            rest(random.nextInt(6000).toLong() + 1)
        }

        private fun rest(milliseconds: Long) {
            val end = phone.ms + milliseconds
            while (phone.ms < end) {
                phone.rest(minOf(1000, end - phone.ms))
                phone.told.drop(seen).filterTo(waiting) { it.kind == "ask" }
                seen = phone.told.size
                for (ask in waiting.filter { chance(40) }) { waiting -= ask; reply(ask) }
            }
        }

        private fun reply(ask: TestPhone.Told) {
            val schema = ask.json.optString("schema")
            when {
                chance(10) -> phone.reply(ask.id, JSONObject().put("error", "Overloaded"))
                ask.isFinal() -> phone.answer(ask.id, """{"summary":"Final of ${ask.id}.","decisions":[],"actionItems":[]}""")
                "followUps" in schema -> phone.answer(ask.id, """{"summary":"They talk.","decisions":[],"followUps":["Why?"],"memory":["A fact."]}""")
                "speakers" in schema -> phone.answer(ask.id, """{"speakers":[]}""")
                else -> { phone.reply(ask.id, JSONObject().put("text", "- Yes ")); phone.answer(ask.id, "- Yes and no") }
            }
        }
        private fun TestPhone.Told.isFinal() = kind == "ask" && json.optString("effort") == "high"

        private fun check(call: Int, counts: IntArray) {
            val name = "CHANCE $number, call $call"
            if (said[call].isEmpty()) return
            counts[0]++
            assertEquals(name, said[call], phone.transcript(id(call)))
            val over = phone.told.filter { it.kind == "done" && it.json.getString("id") == id(call) }.map { it.json.getBoolean("isWritten") }
            assertEquals("$name is over once", 1, over.size)
            assertEquals(name, over.single(), phone.saved(id(call)).has("final"))
            if (over.single()) counts[1]++
            var tries = 0
            while (!phone.saved(id(call)).has("final") && tries++ < 5) {
                val calls = phone.last("calls").getJSONArray("calls").let { all -> List(all.length()) { all.getJSONObject(it) } }
                assertEquals(name, "Final notes not written", calls.single { it.getString("id") == id(call) }.getString("status"))
                phone.perform("writeNotes", "id" to id(call))
                rest(60_000)
            }
            assertTrue("$name can be asked for", phone.saved(id(call)).has("final"))
            val request = phone.saved(id(call)).getJSONObject("final").getString("summary").filter(Char::isDigit).toInt()
            val prompt = phone.asks.single { it.id == request }.json.prompt()
            for (line in said[call]) assertEquals("$name: $line", 1, prompt.split(line).size - 1)
            assertTrue("$name: the other call", said[1 - call].none { it in prompt })
        }
    }
}
