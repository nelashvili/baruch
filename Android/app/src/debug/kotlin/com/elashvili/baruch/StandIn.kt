package com.elashvili.baruch

import android.content.ContentProvider
import android.content.ContentValues
import android.net.Uri
import com.anthropic.client.okhttp.AnthropicOkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Takes the place of the Claude API for whole made-up calls: a server in the app itself, so everything up to the network is real.
 * It answers whoever has the key `KEY`, and nobody else, so that key never gets to Anthropic and a real one never comes here.
 *
 * files/talk.json says what to reply. "kinds" has, for each kind of request, words of its instructions ("asks") and what to reply
 * when nothing else fits ("reply"). "replies" come first: the first of them with the right "kind" and with the words "has" in
 * the prompt, or only in its part "in", such as just_said. Each has a "reply" (text, or JSON) and can have "after" seconds, "times" it is
 * used at most (a failure counts once, though the SDK asks again by itself), a "tool" to call first with its "name" and "input", or "fail" in
 * place of a reply: key (it is refused), limit, overloaded, offline or badJSON. "names" has names with the words each introduces itself with. The file is read
 * for each request, so a push changes what comes next.
 *
 * Every request goes to files/stand-in.jsonl, a line when it comes and one when it ends. Tests/stand-in/check.py reads it.
 */
class StandIn(private val folder: File) {
    private val log = File(folder, "stand-in.jsonl")
    private val count = AtomicInteger()
    private val used = ConcurrentHashMap<String, Int>()
    private val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val address get() = "http://127.0.0.1:${server.localPort}"

    init { thread(isDaemon = true) { while (true) { val socket = server.accept(); thread { runCatching { socket.use(::serve) } } } } }

    /** Before each talk. */
    fun startOver() { used.clear(); count.set(0); synchronized(log) { log.writeText("") } }

    private fun write(line: JSONObject) = synchronized(log) { log.appendText("${line.put("at", System.currentTimeMillis() / 1000.0)}\n") }

    private fun serve(socket: Socket) {
        val from = socket.getInputStream().buffered(); val to = socket.getOutputStream()
        val path = line(from).split(' ').getOrNull(1) ?: return
        val headers = generateSequence { line(from).takeIf(String::isNotEmpty) }.associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val body = if (headers["transfer-encoding"] == "chunked") chunks(from) else exactly(from, headers["content-length"]?.toInt() ?: 0)
        if ("/v1/messages" !in path) return send(to, 200, """{"data":[],"has_more":false,"first_id":null,"last_id":null}""")
        answer(JSONObject(String(body)), to)
    }

    private fun answer(request: JSONObject, to: OutputStream) {
        val number = count.incrementAndGet()
        val system = request.opt("system").let { if (it is JSONArray) it.parts("text") else it?.toString() ?: "" }
        val messages = request.getJSONArray("messages")
        val prompt = messages.getJSONObject(0).get("content").let { if (it is JSONArray) it.parts("text") else it.toString() }
        val tools = request.list("tools") { it.getString("name") }
        val script = JSONObject(File(folder, "talk.json").readText())
        val kinds = script.optJSONObject("kinds") ?: JSONObject()
        val kind = kinds.keys().asSequence().find { kinds.getJSONObject(it).getString("asks") in system } ?: "unknown"
        val rule = script.list("replies") { it }.find { fits(it, kind, prompt) }
        write(JSONObject().put("n", number).put("kind", kind).put("model", request.getString("model")).put("tools", JSONArray(tools)).put("instructions", system).put("prompt", prompt)
            .put("later", JSONArray((1..<messages.length()).map { messages.get(it) })).put("schema", request.optJSONObject("output_config")?.optJSONObject("format") ?: JSONObject.NULL))
        var ended = "answered"
        try {
            rule?.let { Thread.sleep((it.optDouble("after", 0.3) * 1000).toLong()) }
            when (rule?.optString("fail")) {
                "key" -> { ended = "failed: key"; return error(to, 401, "authentication_error") }
                "limit" -> { ended = "failed: limit"; return error(to, 429, "rate_limit_error") }
                "overloaded" -> { ended = "failed: overloaded"; return error(to, 529, "overloaded_error") }
                "offline" -> { ended = "failed: offline"; return }  // The connection just ends.
            }
            val reply = rule?.optJSONObject("names")?.let { introduced(it, prompt) } ?: rule?.opt("reply") ?: kinds.optJSONObject(kind)?.opt("reply") ?: ""
            val events = Events(to, request.getString("model"), system.length + prompt.length)
            val tool = rule?.optJSONObject("tool")?.takeIf { messages.length() == 1 && it.getString("name") in tools }
            if (tool != null) return events.call("tool_use", tool.getString("name"), JSONObject(tool.getJSONObject("input").toString().replace("\$transcript", TRANSCRIPT.find(prompt)?.groupValues?.get(1) ?: ""))).also { events.end("tool_use") }
            if ("web_search" in tools) events.search(part(prompt, "query").trim())
            events.text(if (rule?.optString("fail") == "badJSON") "{\"summary\": \"It stops in the mid" else reply.toString())
            events.end("end_turn")
        } catch (e: Exception) { ended = if (e is java.io.IOException) "cancelled" else "failed: $e" } finally { write(JSONObject().put("n", number).put("kind", kind).put("ended", ended)) }
    }

    private fun fits(rule: JSONObject, kind: String, prompt: String): Boolean {
        if (rule.getString("kind") != kind && rule.getString("kind") != "any") return false
        val where = rule.optString("in").let { if (it.isEmpty()) prompt else part(prompt, it) }
        if (!where.contains(rule.optString("has"), ignoreCase = true)) return false
        val most = if (rule.has("times")) rule.getInt("times") * (if (rule.optString("fail") in listOf("limit", "overloaded", "offline")) 2 else 1) else Int.MAX_VALUE
        synchronized(used) { val before = used[rule.toString()] ?: 0; if (before >= most) return false; used[rule.toString()] = before + 1 }
        return true
    }

    private fun introduced(names: JSONObject, prompt: String): JSONObject {
        val found = JSONArray()
        for (name in names.keys()) {
            val (line, label) = Regex("^\\[(\\d+)] (.+?): .*${Regex.escape(names.getString(name))}", setOf(RegexOption.MULTILINE, RegexOption.IGNORE_CASE)).find(prompt)?.destructured ?: continue
            found.put(JSONObject().put("label", label).put("name", name).put("evidence", JSONArray().put(JSONObject().put("kind", "introduced").put("line", line.toInt()).put("said", name))))
        }
        return JSONObject().put("speakers", found)
    }

    /** The events of a streamed answer, as the API sends them. */
    private class Events(private val to: OutputStream, private val model: String, private val read: Int) {
        private var block = 0; private var written = 0
        init {
            to.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n".toByteArray())
            event("message_start", """{"message":{"id":"msg_stand_in","type":"message","role":"assistant","model":"$model","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":${read / 4},"output_tokens":1}}}""")
        }
        private fun event(kind: String, json: String) { to.write("event: $kind\ndata: ${JSONObject(json).put("type", kind)}\n\n".toByteArray()); to.flush() }
        private fun block(start: JSONObject, vararg deltas: JSONObject) {
            event("content_block_start", JSONObject().put("index", block).put("content_block", start).toString())
            for (delta in deltas) { event("content_block_delta", JSONObject().put("index", block).put("delta", delta).toString()); Thread.sleep(25) }
            event("content_block_stop", JSONObject().put("index", block++).toString())
        }
        fun text(text: String) {
            written += text.length
            block(JSONObject().put("type", "text").put("text", ""), *text.chunked(12).map { JSONObject().put("type", "text_delta").put("text", it) }.toTypedArray())
        }
        fun call(type: String, name: String, input: JSONObject, id: String = "toolu_stand_in") =
            block(JSONObject().put("type", type).put("id", id).put("name", name).put("input", JSONObject()), JSONObject().put("type", "input_json_delta").put("partial_json", input.toString()))
        fun search(query: String) {
            call("server_tool_use", "web_search", JSONObject().put("query", query), "srvtoolu_stand_in")
            block(JSONObject("""{"type":"web_search_tool_result","tool_use_id":"srvtoolu_stand_in","content":[]}"""))
        }
        fun end(why: String) {
            event("message_delta", """{"delta":{"stop_reason":"$why","stop_sequence":null},"usage":{"output_tokens":${written / 4 + 1}}}""")
            event("message_stop", "{}")
        }
    }

    private fun error(to: OutputStream, status: Int, type: String) = send(to, status, """{"type":"error","error":{"type":"$type","message":"Made up by the stand-in."}}""")
    private fun send(to: OutputStream, status: Int, json: String) {
        to.write("HTTP/1.1 $status Stand-in\r\nContent-Type: application/json\r\nContent-Length: ${json.toByteArray().size}\r\nConnection: close\r\n\r\n$json".toByteArray()); to.flush()
    }

    private fun line(from: InputStream) = buildString { while (true) { val byte = from.read(); if (byte < 0 || byte == '\n'.code) break; if (byte != '\r'.code) append(byte.toChar()) } }
    private fun exactly(from: InputStream, size: Int) = ByteArray(size).also { java.io.DataInputStream(from).readFully(it) }
    private fun chunks(from: InputStream): ByteArray {
        var all = ByteArray(0)
        while (true) { val size = line(from).trim().toInt(16); all += exactly(from, size); line(from); if (size == 0) return all }
    }

    companion object {
        /** Not a key: whoever has it gets the stand-in. */
        const val KEY = "stand-in"
        private val TRANSCRIPT = Regex("^Transcript: (/.+\\.txt)$", RegexOption.MULTILINE)
        /** What is between the tags of that name. */
        private fun part(prompt: String, name: String) = prompt.substringAfter("<$name>", "").substringBefore("</$name>")
        private fun JSONArray.parts(name: String) = (0..<length()).joinToString("\n") { optJSONObject(it)?.optString(name) ?: "" }
    }
}

/**
 * Takes the place of the model on the phone, for private calls. files/talk.json says in "local" what it replies: "part" for the notes of a part and
 * "final", and "after" how many seconds. Every request goes to files/stand-in-local.jsonl.
 */
class LocalStandIn(private val folder: File) : LocalModel {
    override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String {
        val talk = JSONObject(File(folder, "talk.json").readText()).getJSONObject("local")
        val kind = if (JSONObject(schema).getJSONObject("properties").has("points")) "part" else "final"
        val stopped = java.util.concurrent.CountDownLatch(1)
        begun(stopped::countDown)
        val isStopped = try { stopped.await((talk.optDouble("after", 0.5) * 1000).toLong(), java.util.concurrent.TimeUnit.MILLISECONDS) } finally { ended() }
        File(folder, LOG).appendText("${JSONObject().put("kind", kind).put("isStopped", isStopped).put("attempt", attempt).put("instructions", instructions).put("prompt", prompt)}\n")
        check(!isStopped)
        return talk.getJSONObject(kind).toString()
    }
    override fun close() {}
    companion object { const val LOG = "stand-in-local.jsonl" }
}

/** Puts the stand-in in its place as soon as the app starts, before anything can be asked. */
class StandInStart : ContentProvider() {
    override fun onCreate(): Boolean {
        val app = context!!.app; val claude = app.baruch.claude; val real = claude.connect
        claude.connect = { key -> if (key == StandIn.KEY) AnthropicOkHttpClient.builder().apiKey(key).baseUrl(app.standIn.address).maxRetries(1).build() else real(key) }
        if (File(app.filesDir, "talk.json").let { it.exists() && JSONObject(it.readText()).has("local") }) app.baruch.localPhone.apply { open = { LocalStandIn(app.filesDir) }; standsIn = true }
        return true
    }
    override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?) = null
    override fun getType(uri: Uri) = null
    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun delete(uri: Uri, selection: String?, args: Array<String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?) = 0
}

private var made: StandIn? = null
val BaruchApp.standIn: StandIn get() = synchronized(StandIn) { made ?: StandIn(filesDir).also { made = it } }
