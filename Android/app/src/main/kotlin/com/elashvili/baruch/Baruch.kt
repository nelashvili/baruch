package com.elashvili.baruch

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import java.io.File

/** Everything the screens show and the user can choose. There is one, for as long as the app runs. Use it on the main thread. */
class Baruch(private val context: Context) {
    /** The call going on, so that looking through past calls leaves it out. */
    @Volatile private var nowId: String? = null
    val secrets = Secrets(context)
    val spending = Spending(context.getSharedPreferences("spending", Context.MODE_PRIVATE))
    val accounts = Accounts(context, PastCalls(File(context.filesDir, "calls")) { nowId })
    val claude = Claude({ secrets["claude"] }, spending) { accounts.tools() }
    val choices = Choices(context.getSharedPreferences("choices", Context.MODE_PRIVATE))
    private val shared = SharedCall(claude)
    var inCall by mutableStateOf(InCall(choices.isProactive, choices.looksThingsUp, choices.searchesWeb)); private set

    var live by mutableStateOf<Live?>(null); private set
    var lines by mutableStateOf<List<Said>>(emptyList()); private set
    var calls by mutableStateOf<List<PastCall>>(emptyList()); private set
    var libraryProblem by mutableStateOf<String?>(null); private set
    var report by mutableStateOf<Report?>(null); private set
    var hasKey by mutableStateOf(secrets["claude"] != null); private set
    /** Something to tell the user once. */
    var notice by mutableStateOf<String?>(null)
    var listening by mutableStateOf(Listening())
    var myLevel by mutableFloatStateOf(0f)
    var theirLevel by mutableFloatStateOf(0f)
    /** Baruch's own window is in front, so the panel would only cover it. */
    var isInFront by mutableStateOf(false)
    /** From the start of a call until its notes are written. */
    var isInCall = false
    /** Something would be lost if Baruch ended now. */
    val isWorking get() = isInCall || isWriting
    private var isWriting = false
    /** Something typed, added or chosen for the next call, which isn't saved anywhere. */
    val hasDraft get() = participants.isNotEmpty() || background.isNotEmpty() || !live?.files.isNullOrEmpty() || recordings.keepsNext
    val recordings = Recordings(File(context.filesDir, "recordings"), { choices.keepsSoundFor }) { Recordings.SweepJob.schedule(context, it) }
    /** For the next call. */
    var participants by mutableStateOf("")
    var background by mutableStateOf("")

    /** The part of a call that is Kotlin's: hearing it. */
    data class Listening(val state: State = State.OFF, val isSilent: Boolean = false, val isLoading: Boolean = false, val endsAt: Long? = null) {
        /** WAITING is for a call to begin, ENDING for its last words. */
        enum class State { OFF, STARTING, WAITING, ON, ENDING }
        /** While the last words of one call are written down, the next can already be asked for. */
        val canStart get() = state == State.OFF || state == State.ENDING
    }

    private var onShared: (JSONObject) -> Unit = {}
    /** Called when a call is over: its id, whether anything of it is saved, and whether its notes are written. */
    var onDone: (String, Boolean, Boolean) -> Unit = { _, _, _ -> }
    /** For checks: all news as it comes. */
    var spy: (String, JSONObject) -> Unit = { _, _ -> }

    init {
        shared.onNews = ::receive
        shared.setUp(context.filesDir, settings())
    }

    private fun receive(kind: String, json: JSONObject) {
        spy(kind, json)
        when (kind) {
            "live" -> live = Live(json)
            "lines" -> lines = json.list("lines") { Said(it.getString("id"), it.getBoolean("isMe"), java.time.Instant.ofEpochMilli((it.getDouble("time") * 1000).toLong()), it.getString("text"), it.text("name"), it.text("translation")) }
            "calls" -> { calls = json.list("calls", ::PastCall); isWriting = json.getBoolean("isWriting"); libraryProblem = json.text("problem") }
            "report" -> report = Report(json)
            "shared" -> onShared(json)
            "fileProblem" -> notice = "${json.getString("name")}: ${json.getString("why")}"
            "done" -> onDone(json.getString("id"), json.getBoolean("isSaved"), json.getBoolean("isWritten"))
        }
    }

    // MARK: Choices

    private fun settings(): JSONObject = JSONObject().put("userName", choices.userName).put("isProactive", choices.isProactive).put("looksThingsUp", choices.looksThingsUp)
        .put("searchesWeb", choices.searchesWeb).put("writesBriefing", choices.writesBriefing).put("tellsVoicesApart", choices.tellsVoicesApart)
        .put("translatesWithAssistant", choices.translatesCalls)
        .put("hasKey", secrets["claude"] != null).put("accountTools", org.json.JSONArray(accounts.tools().map { it.name }))

    /** After any choice changed. */
    fun choicesChanged() { inCall = InCall(choices.isProactive, choices.looksThingsUp, choices.searchesWeb); shared.send("settings", "settings" to settings()) }

    /** The switches in the window during a call, which change that call only. */
    data class InCall(val isProactive: Boolean, val looksThingsUp: Boolean, val searchesWeb: Boolean)
    fun forThisCall(new: InCall) {
        inCall = new
        shared.send("settings", "settings" to settings().put("isProactive", new.isProactive).put("looksThingsUp", new.looksThingsUp).put("searchesWeb", new.searchesWeb))
    }

    fun setKey(key: String?) {
        secrets["claude"] = key
        hasKey = !key.isNullOrEmpty()
        choicesChanged()
    }

    // MARK: The call going on

    fun begin(id: String, appName: String, microphoneOnly: Boolean) {
        choicesChanged()  // The last call may have had its own.
        val people = participants.split(',', '\n').map(String::trim).filter(String::isNotEmpty)
        shared.send("start", "start" to JSONObject().put("id", id).put("appName", appName).put("participants", org.json.JSONArray(people)).put("background", background.trim())
            .put("language", choices.language.takeIf { it != "automatic" } ?: JSONObject.NULL).put("microphoneOnly", microphoneOnly))
        nowId = id
        participants = ""; background = ""
    }

    /** `startedAt` is when the sound began, in seconds since 1970. From any thread. */
    fun heard(line: Line, startedAt: Double) = shared.send("line", "line" to JSONObject().put("isMe", line.isMe).put("text", line.text)
        .put("began", startedAt + line.began).put("ended", startedAt + line.ended).put("language", line.language.name.lowercase())
        .apply { if (line.voice != null) put("voice", org.json.JSONArray().apply { line.voice.forEach { put(it.toDouble()) } }) })

    fun end() = shared.send("stop")
    fun answerNow() = shared.send("answerNow")
    fun lookUp() = shared.send("lookUp")
    /** "english", "hebrew", or null to stop. For the call going on. */
    fun translate(language: String?) = shared.send("translate", "text" to language)
    fun updateNotes() = shared.send("updateNotes")
    fun addFile(file: Documents.Read) = shared.send("addFile", "name" to file.name, "pages" to file.pages, "isPaged" to file.isPaged, "isMarkdown" to file.isMarkdown)
    fun removeFile(id: String) = shared.send("removeFile", "id" to id)
    fun forgetMyVoice() = shared.send("forgetVoice")

    // MARK: Saved calls

    fun search(query: String) = shared.send("search", "text" to query)
    fun open(id: String?) { if (id == null) report = null; shared.send("open", "id" to id) }
    fun rename(id: String, title: String) = shared.send("renameCall", "id" to id, "name" to title.trim())
    fun renameSpeaker(call: String, was: String, name: String) = shared.send("renameSpeaker", "id" to call, "was" to was, "name" to name.trim())
    fun writeNotes(id: String) = shared.send("writeNotes", "id" to id)
    fun delete(ids: List<String>) { shared.send("delete", "ids" to ids); ids.forEach(recordings::delete) }
    /** The notes as text, for other apps: plain, html, markdown, title and fileName. */
    fun export(id: String, onReady: (JSONObject) -> Unit) { onShared = onReady; shared.send("share", "id" to id) }
}
