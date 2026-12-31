package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

/** A private call never reaches Claude, and no other call ends at the model on the phone. */
class RoutesTest {
    private class Asked : Answers {
        val asks = mutableListOf<Int>(); val cancels = mutableListOf<Int>()
        override fun ask(id: Int, ask: JSONObject, onReply: (JSONObject) -> Unit) { asks += id }
        override fun cancel(id: Int) { cancels += id }
    }
    private fun ask(isLocal: Any? = null) = JSONObject("""{"instructions":"I","prompt":"P","schema":"{}","seconds":1800,"job":"final_notes","model":"main","effort":"low","tools":"none","allowed":[]}""").apply { if (isLocal != null) put("isLocal", isLocal) }

    @Test fun onlyTheMarkDecides() {
        val claude = Asked(); val local = Asked(); val routes = Routes(claude, local)
        routes.ask(1, ask()) {}
        routes.ask(2, ask(true)) {}
        // Whatever stands there: when in doubt, it stays on the phone.
        routes.ask(3, ask("yes")) {}; routes.ask(4, ask(false)) {}; routes.ask(5, ask(JSONObject.NULL)) {}
        assertEquals(listOf(1), claude.asks); assertEquals(listOf(2, 3, 4, 5), local.asks)
        routes.cancel(2)
        assertEquals(listOf(2), local.cancels)
    }

    @Test fun claudeRefusesAPrivateCallWithoutAnyConnection() {
        val connections = AtomicInteger(); val keys = AtomicInteger()
        val claude = Claude({ keys.incrementAndGet(); "sk-ant-made-up" }, Spending(FakePreferences()), { "opus" }) { emptyList() }
        claude.connect = { connections.incrementAndGet(); error("Nobody should connect") }
        for (mark in listOf(true, false, "yes")) {
            val replies = mutableListOf<JSONObject>()
            claude.ask(1, ask(mark), replies::add)
            assertTrue("$replies", replies.single().has("error"))
        }
        Thread.sleep(200)
        assertEquals(0, connections.get()); assertEquals("Not even the key was looked at", 0, keys.get())
    }

    @Test fun theModelOnThePhoneRefusesWhatIsForClaude() {
        val loads = AtomicInteger()
        val replies = mutableListOf<JSONObject>()
        LocalNotes { loads.incrementAndGet(); error("Nobody should load it") }.ask(1, ask(), replies::add)
        assertTrue(replies.single().has("error"))
        Thread.sleep(200)
        assertEquals(0, loads.get())
    }
}
