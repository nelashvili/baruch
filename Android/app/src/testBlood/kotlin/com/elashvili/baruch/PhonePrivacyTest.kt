package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * What reaches which request, over a whole call: WholeCallTests of the Mac, for the phone. Each source has a word of its own that is nowhere else,
 * and every request is checked for all of them, so a new way from one to the other can't open unseen.
 */
class PhonePrivacyTest {
    private enum class Source(val word: String) {
        /** What was said, and what the user wrote for the call. */
        TALK("TALKZEBRA"), BACKGROUND("NOTEWALRUS"),
        BRIEFING("BRIEFOTTER"), ACCOUNTS("MAILHERON"), FILE("FILEBADGER"), WEB("WEBFALCON"),
        /** Someone who was invited, from the calendar. */
        GUEST("GUESTMOLE"),
        /** The notes of an earlier call, and what was said in it. */
        EARLIER_NOTES("PASTLYNX"), EARLIER_TALK("PASTGECKO"),
    }

    /** All that each kind of request may have, and what tools it has. */
    private class Kind(val tools: String, vararg val may: Source)
    private val kinds = Source.entries.let {
        val told = arrayOf(Source.TALK, Source.BACKGROUND, Source.BRIEFING)
        mapOf(
            "briefing" to Kind("accounts", Source.BACKGROUND),
            "notes" to Kind("none", *told), "final notes" to Kind("none", *told),
            "answer" to Kind("none", *told, Source.ACCOUNTS, Source.FILE, Source.WEB), "hints" to Kind("none", *told, Source.ACCOUNTS, Source.FILE, Source.WEB),
            "names" to Kind("none", Source.TALK, Source.GUEST), "translation" to Kind("none", Source.TALK), "jargon" to Kind("none", Source.TALK),
            // They write what is searched for, so nothing that was found or looked up may be in them.
            "choice" to Kind("none", Source.TALK, Source.BACKGROUND), "topic check" to Kind("none", Source.TALK, Source.BACKGROUND),
            "lookup in files" to Kind("none", Source.FILE), "lookup in accounts" to Kind("accounts"), "on the web" to Kind("web"),
            // It reads the user's accounts itself, but gets nothing of what is being said, nor of a file.
            "topic in accounts" to Kind("side", Source.BRIEFING, Source.ACCOUNTS, Source.WEB, Source.EARLIER_NOTES),
        )
    }

    private fun kind(ask: JSONObject): String {
        val instructions = ask.getString("instructions"); val prompt = ask.getString("prompt")
        return when {
            prompt.endsWith("write the briefing.") -> "briefing"
            prompt.endsWith("Update the notes.") -> "notes"
            prompt.endsWith("Write the final notes.") -> "final notes"
            prompt.endsWith("Update the hints.") -> "hints"
            "look up now for just_said" in prompt -> "choice"
            "from before this call to look up now" in prompt -> "topic check"
            "interpreter" in instructions -> "translation"
            instructions.startsWith("Speech recognition wrote down") -> "jargon"
            ask.getString("tools") == "side" -> "topic in accounts"
            ask.getString("tools") == "web" -> "on the web"
            ask.getString("tools") == "accounts" -> "lookup in accounts"
            ask.optString("schema").contains("speakers") -> "names"
            "asks for in the excerpts" in instructions -> "lookup in files"
            "[skip]" in instructions || "[skip]" in prompt || "<question>" in prompt -> "answer"
            else -> "unknown: ${instructions.take(200)} ... ${prompt.takeLast(200)}"
        }
    }

    @Test fun eachSourceReachesOnlyWhatItMay() {
        val earlier = """{"id":"BBBBBBBB-0000-4000-8000-000000000001","title":"PASTLYNX sync","appName":"Zoom","began":800000000,"duration":600,"isHebrew":false,"userName":"","participants":["PASTLYNX"],"background":"","notes":{"summary":"PASTLYNX","decisions":["PASTLYNX"],"followUps":[]},"transcript":[{"id":"BBBBBBBB-0000-4000-8000-000000000002","isMe":false,"time":800000001,"text":"PASTGECKO"}]}"""
        TestPhone(mapOf("calls/BBBBBBBB-0000-4000-8000-000000000001.json" to earlier)).use { phone ->
            phone.load()
            phone.start(background = "I wrote NOTEWALRUS.", guests = listOf("Gila GUESTMOLE"))
            phone.perform("addFile", "name" to "offer.txt", "pages" to JSONArray(listOf("The renewal discount is FILEBADGER percent, for every seat in the building.")), "isPaged" to false, "isMarkdown" to false)
            phone.perform("translate", "text" to "hebrew")
            val reached = mutableMapOf<String, MutableSet<Source>>()
            var answered = 0; var round = 0
            fun answerAll() {
                while (answered < phone.asks.size) {
                    val ask = phone.asks[answered++]; val kind = kind(ask.json)
                    val may = kinds[kind] ?: throw AssertionError("There is a new kind of request, $kind: say above what it may have")
                    val prompt = ask.json.getString("prompt")
                    val found = Source.entries.filter { it.word in prompt }.toSet()
                    assertTrue("$kind got ${found - may.may.toSet()}", may.may.toSet().containsAll(found))
                    assertEquals(kind, may.tools, ask.json.getString("tools"))
                    assertEquals(kind, if (kind in setOf("briefing", "lookup in accounts", "topic in accounts")) "[\"mail_search\"]" else "[]", ask.json.getJSONArray("allowed").toString())
                    assertFalse(kind, Source.entries.any { it.word in ask.json.getString("instructions") || it.word in ask.json.optString("schema") })
                    reached.getOrPut(kind) { mutableSetOf() } += found
                    // The transcripts of earlier calls are only for this one run.
                    val transcripts = Regex("(?<=\nTranscript: )/.*").findAll(prompt).map { File(it.value) }.toList()
                    if (kind == "topic in accounts") assertEquals(listOf("Them: PASTGECKO"), transcripts.map { it.readText() }) else assertEquals(emptyList<File>(), transcripts)
                    phone.answer(ask.id, reply(kind, round++))
                    assertTrue(transcripts.none { it.exists() || it.parentFile!!.exists() })
                }
            }
            // More than once through everything, so that what was found is there when the next one asks.
            repeat(12) { turn ->
                phone.say("What did we agree with Dana about the TALKZEBRA discount for renewal $turn, my name is Maya and I would like to know?", voice = 1 + turn % 2)
                repeat(25) { phone.rest(1000); answerAll() }
                if (turn % 3 == 1) phone.perform("answerNow", "text" to "What about the renewal discount?")
                phone.say("I think the TALKZEBRA discount is one thing we should settle today, whatever happens.", isMe = true, voice = 0)
                phone.perform("updateNotes")
                repeat(5) { phone.rest(1000); answerAll() }
            }
            phone.say("אז ה-TALKZEBRA נפל לנו אתמול", language = "hebrew")
            phone.perform("stop", "text" to "user")
            repeat(20) { phone.rest(1000); answerAll() }
            // Without this the test could pass because nothing was asked or found.
            for ((kind, may) in kinds) assertEquals(kind, may.may.toSet(), reached[kind])
            assertFalse("GUESTMOLE" in phone.saved().toString() || phone.told.any { it.kind != "ask" && "GUESTMOLE" in it.json.toString() })
            assertTrue("FILEBADGER" in phone.saved().getJSONArray("lookups").toString())
        }
    }

    /** As each kind of run would, with the word of the place it looked in. */
    private fun reply(kind: String, round: Int) = when (kind) {
        "jargon" -> "[]"
        "briefing" -> "- BRIEFOTTER was agreed [Mail: Offer]"
        "notes" -> """{"summary":"They talked about TALKZEBRA.","decisions":[],"followUps":[],"memory":["TALKZEBRA came up."]}"""
        "final notes" -> """{"summary":"They talked about TALKZEBRA.","decisions":[],"actionItems":[]}"""
        "names" -> """{"speakers":[]}"""
        "answer", "hints" -> "- Mention the price\n- Ask for a date"
        "choice" -> """{"kind":"${listOf("files", "accounts", "web")[choices++ % 3]}","query":"renewal discount $round"}"""
        "topic check" -> """{"summary":"S","query":"Topic $round","why":"w","importance":"main","cv":false,"web":"Company $round"}"""
        "lookup in files" -> "- The file says FILEBADGER $round [1]"
        "lookup in accounts" -> "- MAILHERON $round was agreed [Mail: Offer]"
        "topic in accounts" -> "WEB: yes\n- The side agent read MAILHERON $round times [Mail: Side]"
        "on the web" -> "- The page says WEBFALCON $round times [example.com]"
        else -> "<line>שלום</line>"
    }
    private var choices = 0
}
