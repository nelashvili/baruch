package com.elashvili.baruch

import com.anthropic.client.okhttp.AnthropicOkHttpClient
import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** What is cancelled isn't sent any more, as when a call becomes private. With the real library and a server on this computer. */
class ClaudeSendTest {
    private val sent = AtomicInteger()
    private val replies = CopyOnWriteArrayList<JSONObject>()
    @Volatile private var status = 200
    private val threads = Executors.newCachedThreadPool()
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        executor = threads
        createContext("/") { exchange ->
            exchange.requestBody.readBytes()
            val body = (if (status != 200) """{"type":"error","error":{"type":"overloaded_error","message":"M"}}""" else if (sent.get() == 0) USES_A_TOOL else SAYS_YES).toByteArray()
            exchange.responseHeaders.add("content-type", if (status == 200) "text/event-stream" else "application/json")
            exchange.sendResponseHeaders(status, body.size.toLong())
            sent.incrementAndGet()
            exchange.responseBody.use { it.write(body) }
        }
        start()
    }
    @After fun stop() { server.stop(0); threads.shutdownNow() }

    private var tool: () -> String = { "Nothing" }
    private var key: () -> String? = { "sk-ant-made-up" }
    private val claude = Claude({ key() }, Spending(FakePreferences()), { "sonnet" }) { listOf(ReadTool("mail", "Reads mail.", JSONObject("""{"properties":{}}""")) { tool() }) }
        .apply { connect = { AnthropicOkHttpClient.builder().apiKey(it).baseUrl("http://127.0.0.1:${server.address.port}").maxRetries(1).build() } }
    private fun ask(id: Int = 1) = claude.ask(id, JSONObject("""{"instructions":"I","prompt":"P","seconds":60,"model":"main","effort":"low","tools":"accounts","allowed":["mail"]}"""), replies::add)
    private fun CountDownLatch.waits() = assertTrue(await(10, TimeUnit.SECONDS))
    private fun until(what: () -> Boolean) { repeat(400) { if (what()) return; Thread.sleep(25) }; throw AssertionError("${sent.get()} sent, $replies") }
    private fun nothingMore(count: Int) { Thread.sleep(1500); assertEquals(count, sent.get()); assertFalse("$replies", replies.any { it.has("isEnd") || it.has("error") }) }

    @Test fun withoutThatAllOfItIsSent() { ask(); until { replies.any { it.has("isEnd") } }; assertEquals(2, sent.get()); assertEquals("Yes", replies.last().getString("text")) }
    @Test fun nothingIsSentWhenItIsCancelledBefore() {
        val begun = CountDownLatch(1); val goOn = CountDownLatch(1)
        key = { begun.countDown(); runCatching { goOn.await() }; "sk-ant-made-up" }
        ask(); begun.waits(); claude.cancel(1); goOn.countDown()
        nothingMore(0)
    }
    @Test fun nothingIsSentAfterATool() {
        val begun = CountDownLatch(1); val goOn = CountDownLatch(1)
        tool = { begun.countDown(); runCatching { goOn.await() }; "The mail" }
        ask(); begun.waits(); claude.cancel(1); goOn.countDown()
        nothingMore(1)
    }
    @Test fun oneThatFailedIsNotSentOnceMore() {
        status = 529
        ask(); until { sent.get() == 1 }; Thread.sleep(50); claude.cancel(1)
        nothingMore(1)
    }
    @Test fun whatIsHeldGoesOnUnlessItIsCancelled() {
        claude.hold()
        ask(1); ask(2); nothingMore(0)
        claude.cancel(1); claude.goOn()
        until { replies.any { it.has("isEnd") } }
        Thread.sleep(500); assertEquals("Only the other one, with its two", 2, sent.get()); assertEquals(1, replies.count { it.has("isEnd") })
    }
    /** The thread is used again, and must not come with the end of another one. */
    @Test fun aCancelledOneLeavesNothingBehind() {
        repeat(5) {
            val begun = CountDownLatch(1); val goOn = java.util.concurrent.atomic.AtomicBoolean()
            key = { begun.countDown(); while (!goOn.get()) Thread.onSpinWait(); "sk-ant-made-up" }
            ask(it); begun.waits(); claude.cancel(it); goOn.set(true); Thread.sleep(50)
        }
        key = { "sk-ant-made-up" }
        ask(99); until { replies.any { it.has("isEnd") } }
        assertFalse(replies.any { it.has("error") })
    }

    private companion object {
        fun events(vararg all: String) = all.joinToString("") { "event: ${JSONObject(it).getString("type")}\ndata: $it\n\n" }
        const val START = """{"type":"message_start","message":{"id":"m","type":"message","role":"assistant","model":"claude-sonnet-5-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":1,"output_tokens":1}}}"""
        fun end(why: String) = arrayOf("""{"type":"content_block_stop","index":0}""", """{"type":"message_delta","delta":{"stop_reason":"$why","stop_sequence":null},"usage":{"output_tokens":2}}""", """{"type":"message_stop"}""")
        val USES_A_TOOL = events(START, """{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"mail","input":{}}}""", """{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{}"}}""", *end("tool_use"))
        val SAYS_YES = events(START, """{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}""", """{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Yes"}}""", *end("end_turn"))
    }
}
