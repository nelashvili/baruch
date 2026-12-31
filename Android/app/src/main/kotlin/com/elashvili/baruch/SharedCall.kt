package com.elashvili.baruch

import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Who answers what the shared code asks: Claude, or the model on this phone. */
interface Answers {
    /** Gives what comes of it: the last has "isEnd" or "error". */
    fun ask(id: Int, ask: JSONObject, onReply: (JSONObject) -> Unit)
    fun cancel(id: Int)
}

/** Gives each request to one of them. Only `isLocal` decides which: every request of a private call has it, and no other. */
class Routes(private val claude: Answers, private val local: Answers) : Answers {
    override fun ask(id: Int, ask: JSONObject, onReply: (JSONObject) -> Unit) = (if (ask.has("isLocal")) local else claude).ask(id, ask, onReply)
    /** Each knows its own. */
    override fun cancel(id: Int) { claude.cancel(id); local.cancel(id) }
}

/**
 * The code that the Mac app uses for calls too: live notes, answers, lookups, names, final notes and saved calls. It is in Blood (core/phone.md).
 * Commands and what comes back cross as JSON. There is one, for as long as the app runs.
 */
class SharedCall(private val answers: Answers) {
    /** Each kind of news with its JSON, on the main thread. */
    var onNews: (String, JSONObject) -> Unit = { _, _ -> }
    private val main = Handler(Looper.getMainLooper())
    private val core = CallCore(::receive)

    /** On the main thread. */
    fun setUp(folder: File, settings: JSONObject) = core.setUp(folder, settings)

    /** From any thread. Values are text, JSON or lists of text. */
    fun send(kind: String, vararg values: Pair<String, Any?>) {
        val command = JSONObject().put("kind", kind)
        for ((name, value) in values) if (value != null) command.put(name, if (value is List<*>) JSONArray(value) else value)
        core.perform(command.toString().toByteArray())
    }

    /** On any thread. */
    private fun receive(kind: String, id: Int, body: ByteArray) {
        val json = JSONObject(String(body))
        when (kind) {
            "ask" -> answers.ask(id, json) { core.reply(id, it.toString().toByteArray()) }
            "cancel" -> answers.cancel(id)
            "problem" -> Log.w(Helper.TAG, "The shared code didn't understand: ${json.optString("what")}")
            else -> main.post { onNews(kind, json) }
        }
    }
}
