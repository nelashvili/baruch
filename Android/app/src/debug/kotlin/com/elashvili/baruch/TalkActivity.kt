package com.elashvili.baruch

import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File

/**
 * Plays a made-up talk through the shared code and Claude, without sound. files/talk.json has "start", "lines" (each with
 * "after" seconds) and "end" seconds, and "shows" to see it on the live screen, for pictures, "language" picked for the call, and "translate" with "after" and "to"; news goes to files/talk-news.txt. files/test-key, if there, becomes the key and is removed; an empty one takes the key away.
 * "private" makes it a private call, with the replies of the model in "local".
 * With "stand-in" as the key, see StandIn, nothing gets to Claude. "does" is what the user does meanwhile, each with "after" and "do", and "then" the same once the final notes are there: see `act`.
 */
class TalkActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val baruch = app.baruch; val main = Handler(Looper.getMainLooper())
        File(filesDir, "test-key").let { if (it.exists()) { baruch.setKey(it.readText().trim().ifEmpty { null }); it.delete() } }
        val talk = JSONObject(File(filesDir, "talk.json").also { if (!it.exists()) return finish() }.readText())
        val news = File(filesDir, "talk-news.txt").apply { writeText("") }
        if (baruch.secrets["claude"] == StandIn.KEY) app.standIn.startOver()
        val began = System.currentTimeMillis()
        fun write(kind: String, json: String) = news.appendText("%.1f %s %s\n".format((System.currentTimeMillis() - began) / 1000.0, kind, json))
        write("start", "${began / 1000.0}")
        baruch.spy = { kind, json -> write(kind, json.toString()) }
        talk.optJSONObject("start")?.let { baruch.participants = it.optString("participants"); baruch.background = it.optString("background") }
        val nameBefore = baruch.choices.userName
        if (talk.has("userName")) baruch.choices.userName = talk.getString("userName")
        val languageBefore = baruch.choices.language
        if (talk.has("language")) baruch.choices.language = talk.getString("language")
        for (path in talk.texts("files")) baruch.addFile(Documents.read(this, android.net.Uri.fromFile(File(filesDir, path))))
        val pickBefore = baruch.choices.pick
        baruch.choices.pick = if (talk.optBoolean("private")) Choices.PRIVATE else baruch.choices.model
        val call = java.util.UUID.randomUUID().toString().uppercase()
        baruch.local.callBegins()
        baruch.begin(call, talk.optString("app", "Zoom"), UsageApp.OTHER, talk.optBoolean("microphoneOnly"))
        baruch.choices.language = languageBefore
        baruch.choices.pick = pickBefore
        talk.optJSONObject("translate")?.let { main.postDelayed({ baruch.translate(it.text("to")) }, (it.getDouble("after") * 1000).toLong()) }
        /** What the user can do, by the names of what is in `Baruch`. */
        fun act(what: JSONObject) {
            write("does", what.toString())
            when (what.getString("do")) {
                "makePrivate" -> { baruch.makePrivate(); write("madePrivate", "${System.currentTimeMillis() / 1000.0}") }
                "answerNow" -> baruch.answerNow()
                "updateNotes" -> baruch.updateNotes()
                "lookUp" -> baruch.lookUp()
                "quiet" -> baruch.forThisCall(baruch.inCall.copy(isProactive = !what.getBoolean("on")))
                "rename" -> baruch.renameSpeaker(call, what.getString("was"), what.getString("name"))
                "translate" -> baruch.translate(what.text("to"))
                "search" -> baruch.search(what.getString("text"))
                "open" -> baruch.open(call)
                "close" -> baruch.open(null)
                "writeNotes" -> baruch.writeNotes(call)
                else -> error("There is no ${what.getString("do")}")
            }
        }
        for (what in talk.list("does") { it }) main.postDelayed({ act(what) }, (what.getDouble("after") * 1000).toLong())
        if (talk.optBoolean("shows")) {
            baruch.listening = Baruch.Listening(Baruch.Listening.State.ON); baruch.myLevel = 0.15f; baruch.theirLevel = 0.7f
            startActivity(android.content.Intent(this, MainActivity::class.java))
        }
        for (line in talk.list("lines") { it }) main.postDelayed({
            val now = (System.currentTimeMillis() - began) / 1000.0
            val voice = if (line.has("voice")) FloatArray(192) { if (it == line.getInt("voice")) 1f else 0f } else null
            baruch.heard(Line(line.getBoolean("me"), line.getString("text"), now - line.optDouble("seconds", 3.0), now, CallLanguage.valueOf(line.optString("language", "ENGLISH")), voice), began / 1000.0)
        }, (line.getDouble("after") * 1000).toLong())
        baruch.onDone = { over ->
            val id = over.id; val isWritten = over.isWritten
            write("finished", "$isWritten, ${baruch.spending.spent} dollars this month")
            baruch.onDone = { write("written", "${it.isWritten}") }  // Asked for again.
            val then = talk.list("then") { it }
            fun goOn() {
                for (what in then) main.postDelayed({ act(what) }, (what.getDouble("after") * 1000).toLong())
                main.postDelayed({
                    baruch.export(id) { write("export", it.toString()); if (talk.optBoolean("delete", true)) baruch.delete(listOf(id)); write("over", ""); baruch.spy = { _, _ -> }; baruch.onDone = {}; finish() }
                }, ((then.maxOfOrNull { it.getDouble("after") + 2 } ?: 0.0) * 1000).toLong())
            }
            // The notes of a private call come later. The notifications are what the user gets.
            if (over.isPrivate) {
                baruch.overNotes.tell(over)
                baruch.spy = { kind, json -> write(kind, json.toString()); if (kind == "notesWritten") goOn() }
            } else goOn()
        }
        main.postDelayed({ baruch.listening = Baruch.Listening(); baruch.choices.userName = nameBefore; baruch.end(Baruch.Ending.USER); baruch.local.callIsOver() }, (talk.getDouble("end") * 1000).toLong())
    }
}
