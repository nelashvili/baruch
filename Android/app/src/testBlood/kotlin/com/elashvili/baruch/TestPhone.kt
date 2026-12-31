package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.time.ZoneId

/** The real core and its real files, with a made-up clock, and nobody but the test to answer it. */
class TestPhone(files: Map<String, String> = emptyMap(), settings: JSONObject = settings(), private val zone: String = "Asia/Jerusalem") : AutoCloseable {
    class Told(val kind: String, val id: Int, val json: JSONObject)

    val told = mutableListOf<Told>()
    val warnings = mutableListOf<String>()
    var ms = 1_000_000L
        private set
    private val temporary: File = Files.createTempDirectory("phone").toFile()
    val folder = File(temporary, "shared").apply { mkdirs() }
    val calls = File(folder, "calls")
    private val core: PhoneCore

    init {
        for ((name, text) in files) File(folder, name).apply { parentFile!!.mkdirs() }.writeText(text)
        core = PhoneCore(folder, settings, temporary, { ms }, { 1_790_000_000 + ms / 1000.0 }, { ZoneId.of(zone) }, warnings::add) { kind, id, body -> told += Told(kind, id, JSONObject(String(body))) }
    }

    fun load() { while (core.load()) { /* one after the other */ } }
    fun perform(command: JSONObject) = core.perform(command.toString().toByteArray())
    fun perform(kind: String, vararg values: Pair<String, Any?>) = perform(JSONObject().put("kind", kind).apply { for ((name, value) in values) put(name, value) })
    fun reply(id: Int, reply: JSONObject) = core.reply(id, reply.toString().toByteArray())

    fun until(time: Long, each: () -> Unit = {}) {
        while (true) {
            val wait = core.pass()
            each()
            if (wait == null || ms + wait > time) break
            ms += wait
        }
        ms = time
    }
    fun rest(milliseconds: Long) = until(ms + milliseconds)

    fun start(id: String = CALL, background: String = "", guests: List<String>? = null) = perform("start", "start" to JSONObject().put("id", id).put("appName", "Zoom").put("participants", JSONArray(listOf("Dana Levi"))).put("background", background).put("microphoneOnly", false).put("language", "english").put("guests", guests?.let(::JSONArray)))
    /** `voice` is a number for each person, from 0 to 9. */
    fun say(text: String, isMe: Boolean = false, language: String = "english", voice: Int? = null) {
        val now = 1_790_000_000 + ms / 1000.0
        perform("line", "line" to JSONObject().put("isMe", isMe).put("text", text).put("began", now - 5).put("ended", now).put("language", language)
            .put("voice", voice?.let { JSONArray(List(10) { i -> if (i == it) 1.0 else 0.05 }) }))
    }
    fun answer(id: Int, text: String) = reply(id, JSONObject().put("text", text).put("isEnd", true).put("usd", 0.01).put("inputTokens", 100).put("outputTokens", 10))

    val asks get() = told.filter { it.kind == "ask" }
    fun last(kind: String) = told.last { it.kind == kind }.json
    fun saved(id: String = CALL) = JSONObject(File(calls, "$id.json").readText())
    fun transcript(id: String = CALL) = saved(id).getJSONArray("transcript").let { all -> List(all.length()) { all.getJSONObject(it).getString("text") } }

    override fun close() {
        core.close()
        temporary.deleteRecursively()
    }

    companion object {
        const val CALL = "AAAAAAAA-0000-4000-8000-000000000001"
        fun settings() = JSONObject("""{"accountTools":["mail_search"],"hasKey":true,"isProactive":true,"looksThingsUp":true,"monthlyLimit":20,"searchesWeb":true,"tellsVoicesApart":true,"translatesWithAssistant":true,"userName":"Noa","writesBriefing":true}""")
        fun fixture(name: String) = File(System.getProperty("fixtures")!!, name)
    }
}

/** Maps, lists, texts, numbers and so on, which can be compared. Every number is a Double. */
fun plain(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
    is JSONArray -> List(value.length()) { plain(value.get(it)) }
    is Number -> value.toDouble()
    JSONObject.NULL -> null
    else -> value
}
