package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Tech words in Hebrew calls, through the real bridge. phone_jargon_tests.blood has the rest. */
class PhoneJargonTest {
    private val lines = listOf("אז אתמול עשינו דיפלוי לסטייג'ינג", "ובסוף הכשל נפל לנו", "הילדים בגן עד ארבע", "ועכשיו הכל עובד")
    private val written = listOf("אז אתמול עשינו deploy ל-staging") + lines.drop(1)
    private val cache = """[{"line":2,"heard":"הכשל","meant":"ה-cache"}]"""
    private val right = written.map { it.replace("הכשל", "ה-cache") }

    private fun call(isPrivate: Boolean = false, talk: List<String> = lines, test: (TestPhone) -> Unit) = TestPhone().use { phone ->
        phone.load()
        if (isPrivate) phone.perform("start", "start" to JSONObject().put("id", TestPhone.CALL).put("appName", "Zoom").put("participants", JSONArray()).put("background", "").put("microphoneOnly", false).put("language", "english").put("isPrivate", true)) else phone.start()
        for (text in talk) { phone.say(text, language = "hebrew"); phone.rest(1000) }
        test(phone)
    }
    private fun TestPhone.jargon() = asks.filter { it.json.getString("instructions").startsWith("Speech recognition wrote down") }
    private fun TestPhone.finals() = asks.count { it.json.getString("prompt").endsWith("Write the final notes.") }

    @Test fun aReplyPutsTheLineRight() = call { phone ->
        val ask = phone.jargon().single()
        assertEquals(listOf("small", "none", "[]"), listOf("model", "tools", "allowed").map { ask.json.get(it).toString() })
        assertTrue(ask.json.getString("prompt"), written.withIndex().all { (i, text) -> "${i + 1}. $text\n" in ask.json.getString("prompt") })
        phone.answer(ask.id, cache)
        phone.rest(3000)
        assertEquals(right, phone.transcript())
        assertEquals(right, phone.last("lines").getJSONArray("lines").let { all -> List(all.length()) { all.getJSONObject(it).getString("text") } })
    }

    @Test fun aBadReplyIsRefused() = call { phone ->
        phone.answer(phone.jargon().single().id, """[{"line":2,"heard":"הכשל","meant":"ה-database"},{"line":3,"heard":"הילדים","meant":"the children"}]""")
        phone.rest(3000)
        assertEquals(written, phone.transcript())
    }

    @Test fun aReplyAfterTheCallIsSavedIfItComesSoon() {
        for (soon in listOf(true, false)) call(talk = lines.take(2)) { phone ->
            assertTrue(phone.jargon().isEmpty())
            phone.perform("stop", "text" to "user")
            phone.rest(if (soon) 1000 else 6000)
            assertEquals(if (soon) 0 else 1, phone.finals())
            phone.answer(phone.jargon().single().id, cache)
            phone.rest(100)
            assertEquals((if (soon) right else written).take(2), phone.transcript())
            assertEquals(1, phone.finals())
        }
    }

    @Test fun nothingOfAPrivateCallIsSent() = call(isPrivate = true, talk = lines + lines) { phone ->
        phone.perform("stop", "text" to "user")
        phone.rest(60_000)
        assertEquals(emptyList<JSONObject>(), phone.asks.map { it.json })
        val saved = phone.folder.walk().filter { it.isFile }.map { it.readText() }.first { "deploy" in it }
        assertTrue(saved, "ובסוף הכשל נפל לנו" in saved && "דיפלוי" !in saved)
    }
}
