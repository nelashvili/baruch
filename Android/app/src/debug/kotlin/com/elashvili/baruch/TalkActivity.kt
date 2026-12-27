package com.elashvili.baruch

import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File

/**
 * Plays a made-up talk through the shared code and Claude, without sound. files/talk.json has "start", "lines" (each with
 * "after" seconds) and "end" seconds, and "shows" to see it on the live screen, for pictures, "language" picked for the call, and "translate" with "after" and "to"; news goes to files/talk-news.txt. files/test-key, if there, becomes the key and is removed.
 */
class TalkActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val baruch = app.baruch; val main = Handler(Looper.getMainLooper())
        File(filesDir, "test-key").let { if (it.exists()) { baruch.setKey(it.readText().trim()); it.delete() } }
        val talk = JSONObject(File(filesDir, "talk.json").also { if (!it.exists()) return finish() }.readText())
        val news = File(filesDir, "talk-news.txt").apply { writeText("") }
        val began = System.currentTimeMillis()
        fun write(kind: String, json: String) = news.appendText("%.1f %s %s\n".format((System.currentTimeMillis() - began) / 1000.0, kind, json))
        baruch.spy = { kind, json -> write(kind, json.toString()) }
        talk.optJSONObject("start")?.let { baruch.participants = it.optString("participants"); baruch.background = it.optString("background") }
        val nameBefore = baruch.choices.userName
        if (talk.has("userName")) baruch.choices.userName = talk.getString("userName")
        val languageBefore = baruch.choices.language
        if (talk.has("language")) baruch.choices.language = talk.getString("language")
        for (path in talk.texts("files")) baruch.addFile(Documents.read(this, android.net.Uri.fromFile(File(filesDir, path))))
        baruch.begin(java.util.UUID.randomUUID().toString().uppercase(), talk.optString("app", "Zoom"), UsageApp.OTHER, talk.optBoolean("microphoneOnly"))
        baruch.choices.language = languageBefore
        talk.optJSONObject("translate")?.let { main.postDelayed({ baruch.translate(it.text("to")) }, (it.getDouble("after") * 1000).toLong()) }
        if (talk.optBoolean("shows")) {
            baruch.listening = Baruch.Listening(Baruch.Listening.State.ON); baruch.myLevel = 0.15f; baruch.theirLevel = 0.7f
            startActivity(android.content.Intent(this, MainActivity::class.java))
        }
        for (line in talk.list("lines") { it }) main.postDelayed({
            val now = (System.currentTimeMillis() - began) / 1000.0
            val voice = if (line.has("voice")) FloatArray(192) { if (it == line.getInt("voice")) 1f else 0f } else null
            baruch.heard(Line(line.getBoolean("me"), line.getString("text"), now - line.optDouble("seconds", 3.0), now, CallLanguage.valueOf(line.optString("language", "ENGLISH")), voice), began / 1000.0)
        }, (line.getDouble("after") * 1000).toLong())
        baruch.onDone = { id, _, isWritten ->
            write("finished", "$isWritten, ${baruch.spending.spent} dollars this month")
            baruch.export(id) { write("export", it.toString()); if (talk.optBoolean("delete", true)) baruch.delete(listOf(id)); write("over", ""); baruch.spy = { _, _ -> }; finish() }
        }
        main.postDelayed({ baruch.listening = Baruch.Listening(); baruch.choices.userName = nameBefore; baruch.end(Baruch.Ending.USER) }, (talk.getDouble("end") * 1000).toLong())
    }
}
