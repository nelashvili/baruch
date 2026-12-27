package com.elashvili.baruch

import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * The Mac app's own code for calls: live notes, answers, lookups, names, final notes and saved calls, in Swift (Android/shared).
 * Commands and what comes back cross as JSON; Bridge.swift has the list. There is one, for as long as the app runs.
 */
class SharedCall(private val claude: Claude) {
    /** Each kind of news with its JSON, on the main thread. */
    var onNews: (String, JSONObject) -> Unit = { _, _ -> }
    private val main = Handler(Looper.getMainLooper())

    /** On the main thread. */
    fun setUp(folder: File, settings: JSONObject) {
        attach()
        send("setUp", "folder" to folder.path, "settings" to settings)
    }

    /** From any thread. Values are text, JSON or lists of text. */
    fun send(kind: String, vararg values: Pair<String, Any?>) {
        val command = JSONObject().put("kind", kind)
        for ((name, value) in values) if (value != null) command.put(name, if (value is List<*>) JSONArray(value) else value)
        val bytes = command.toString().toByteArray()
        if (Looper.myLooper() == Looper.getMainLooper()) perform(bytes) else main.post { perform(bytes) }
    }

    /** Called from Swift, on any thread. */
    @Suppress("unused") private fun receive(kind: String, id: Int, body: ByteArray) {
        val json = JSONObject(String(body))
        when (kind) {
            "ask" -> claude.ask(id, json) { reply(id, it.toString().toByteArray()) }
            "cancel" -> claude.cancel(id)
            "problem" -> Log.w(Helper.TAG, "The shared code didn't understand: ${json.optString("what")}")
            else -> main.post { onNews(kind, json) }
        }
    }

    private external fun attach()
    private external fun perform(command: ByteArray)
    private external fun reply(request: Int, reply: ByteArray)

    private companion object { init { System.loadLibrary("BaruchBridge") } }
}
