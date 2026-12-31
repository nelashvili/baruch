package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

// What the shared code tells, for the screens. Bridge.swift writes it.

class Said(val id: String, val isMe: Boolean, val at: Instant, val text: String, val name: String?, private val translated: String? = null) {
    /** In the language the user reads in, or null if it was said in that or isn't translated. */
    val translation: String? get() = translated?.takeIf { it != text }
    /** As the user sees it, and what a new name replaces. Null for the user's own lines. */
    val changeableName: String? get() = name ?: if (isMe) null else "Them"
    val label: String get() = when { name == null -> if (isMe) "Me" else "Them"; isMe -> "$name (in the room)"; else -> name }
}
class Fact(val text: String, val source: String)
class LookedUp(val id: String, val query: String, val place: String, val state: String, val error: String?, val facts: List<Fact>)
class Hint(val text: String, val isCovered: Boolean)
class Answer(val id: String, val question: String?, val text: String, val state: String, val error: String?, val hints: List<Hint>, val isSpent: Boolean)
class Added(val id: String, val name: String)

class Live(json: JSONObject) {
    val id = json.text("id")
    val state: String = json.getString("state")
    val appName: String = json.getString("appName")
    val began = json.text("began")?.toDouble()?.let(::instant)
    val language: String = json.getString("language")
    val microphoneOnly = json.getBoolean("microphoneOnly")
    /** Nothing of it goes to an AI company. It has only its transcript until it is over. */
    val isPrivate = json.optBoolean("isPrivate")
    val knowsMyVoice = json.getBoolean("knowsMyVoice")
    val summary: String = json.getJSONObject("notes").getString("summary")
    val decisions = json.getJSONObject("notes").texts("decisions")
    val followUps = json.getJSONObject("notes").texts("followUps")
    val isUpdatingNotes = json.getBoolean("isUpdatingNotes")
    val error = json.text("error")
    val answers = json.list("answers") { a ->
        Answer(a.getString("id"), a.text("question"), a.getString("text"), a.getString("state"), a.text("error"),
            a.list("hints") { Hint(it.getString("text"), it.getBoolean("isCovered")) }, a.getBoolean("isSpent"))
    }
    val currentAnswer = json.text("currentAnswer")
    val lookups = json.list("lookups") { LookedUp(it.getString("id"), it.getString("query"), it.getString("place"), it.getString("state"), it.text("error"), it.facts()) }
    val isLooking = json.getBoolean("isLooking")
    val isBriefing = json.getBoolean("isBriefing")
    val briefing = json.text("briefing")
    /** What the call is read in: "english", "hebrew", or null while nothing is translated. */
    val translatesTo = json.getJSONObject("translation").text("into")
    val showsTranslation = json.getJSONObject("translation").getBoolean("isShown")
    val isTranslationPaused = json.getJSONObject("translation").getBoolean("isPaused")
    /** Whether the user can choose what to read in. */
    val offersTranslation = json.getJSONObject("translation").getBoolean("isOffered")
    /** Of questions, by the original. */
    val translations = json.getJSONObject("translation").getJSONObject("questions").let { all -> all.keys().asSequence().associateWith(all::getString) }
    val files = json.list("files") { Added(it.getString("id"), it.getString("name")) }
    val isOn get() = state == "listening"
}

class PastCall(json: JSONObject) {
    val id: String = json.getString("id")
    val title: String = json.getString("title")
    val appName: String = json.getString("appName")
    val began = instant(json.getDouble("began"))
    val seconds = json.getDouble("duration")
    val snippet = json.text("snippet")
    val status = json.text("status")
    val isPrivate = json.optBoolean("isPrivate")
    /** Its notes are written once the model on this phone can. */
    val waitsForModel = json.optBoolean("waitsForModel")
    val isWriting get() = status?.startsWith("Writing") == true
}

/** What is wrong with the saved calls. */
class LibraryProblem(val title: String, val why: String) {
    companion object {
        fun of(calls: JSONObject) = calls.text("problem")?.let { LibraryProblem(if (calls.texts("unsaved").isEmpty()) "Some calls can't be shown" else "A call isn't saved yet", it) }
    }
}

class Task(val task: String, val owner: String?, val due: String?)

class Report(json: JSONObject) {
    private val call = json.getJSONObject("call")
    private val final = call.optJSONObject("final")
    private val notes = final ?: call.getJSONObject("notes")
    val id: String = call.getString("id")
    val title: String = call.getString("title")
    val appName: String = call.getString("appName")
    val began = date(call.getDouble("began"))
    val seconds = call.getDouble("duration")
    val isHebrew = call.getBoolean("isHebrew")
    val state: String = json.getString("state")
    val error = json.text("error")
    val isPrivate = call.optBoolean("isPrivate") || json.optBoolean("isPrivate")
    val waitsForModel = json.optBoolean("waitsForModel") || call.optBoolean("waitsForModel")
    val summary: String = notes.getString("summary")
    val decisions = notes.texts("decisions")
    val tasks = final?.list("actionItems") { Task(it.getString("task"), it.text("owner"), it.text("due")) } ?: emptyList()
    val hasTranslation = json.getBoolean("hasTranslation")
    val lines = json.list("readable") { Said(it.getString("id"), it.getBoolean("isMe"), date(it.getDouble("time")), it.getString("text"), it.text("name"), it.text("translation").takeIf { hasTranslation }) }
    val lookups = call.list("lookups") {
        LookedUp(it.getString("id"), it.getString("query"), if (it.optBoolean("isAboutCall")) "call" else if (it.optBoolean("isFile")) "files" else if (it.getBoolean("isWeb")) "web" else "accounts",
            "found", null, it.facts())
    }
    val files = call.texts("files")

    /** Swift writes dates in saved calls as seconds since 2001. */
    private fun date(seconds: Double) = instant(seconds + 978_307_200)
}

fun instant(seconds: Double): Instant = Instant.ofEpochMilli((seconds * 1000).toLong())
fun JSONObject.text(name: String): String? = if (isNull(name)) null else get(name).toString()
fun JSONObject.texts(name: String): List<String> = optJSONArray(name)?.let { all -> List(all.length(), all::getString) } ?: emptyList()
fun <T> JSONObject.list(name: String, make: (JSONObject) -> T): List<T> = (optJSONArray(name) ?: JSONArray()).let { all -> List(all.length()) { make(all.getJSONObject(it)) } }
private fun JSONObject.facts() = list("facts") { Fact(it.getString("text"), it.getString("source")) }
