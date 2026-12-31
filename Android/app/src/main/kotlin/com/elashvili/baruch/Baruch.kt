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
    val choices = Choices(context.getSharedPreferences("choices", Context.MODE_PRIVATE))
    val claude = Claude({ secrets["claude"] }, spending, { choices.model }) { accounts.tools() }
    /** The notes of private calls. */
    val localPhone = LocalPhone(context, this)
    val local = LocalWork(localPhone)
    private val shared = SharedCall(Routes(claude, local.notes))
    var inCall by mutableStateOf(InCall(choices.isProactive, choices.looksThingsUp, choices.searchesWeb)); private set

    var live by mutableStateOf<Live?>(null); private set
    var lines by mutableStateOf<List<Said>>(emptyList()); private set
    var calls by mutableStateOf<List<PastCall>>(emptyList()); private set
    var libraryProblem by mutableStateOf<LibraryProblem?>(null); private set
    /** Calls whose last save failed. They are only in memory, or newer there, and lost if Baruch ends. */
    var unsaved by mutableStateOf<Set<String>>(emptySet()); private set
    var report by mutableStateOf<Report?>(null); private set
    var hasKey by mutableStateOf(secrets["claude"] != null); private set
    /** Claude refused it when it was last asked. */
    var isKeyRefused by mutableStateOf(false); private set
    /** Something to tell the user once. */
    var notice by mutableStateOf<String?>(null)
    var listening by mutableStateOf(Listening())
    var myLevel by mutableFloatStateOf(0f)
    var theirLevel by mutableFloatStateOf(0f)
    /** Baruch's own window is in front, so the panel would only cover it. */
    var isInFront by mutableStateOf(false); private set
    fun isInFront(new: Boolean) { isInFront = new; local.isInFront = new }
    /** From the start of a call until its notes are written. */
    var isInCall = false
    /** Something would be lost if Baruch ended now. */
    val isWorking get() = isInCall || isWriting || local.isBusy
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
    /** Called when a call is over. `unsaved` says if it isn't on the disk. */
    var onDone: (Over) -> Unit = {}
    val overNotes = OverNotes(context, this)
    /** Called when the model on this phone begins to write, or has stopped. */
    var onLocalBusy: () -> Unit = {}
    /** Called when the call going on has become private. */
    var onMadePrivate: () -> Unit = {}
    /** Called when `unsaved` has changed. */
    var onUnsaved: () -> Unit = {}
    /** For checks: all news as it comes. */
    var spy: (String, JSONObject) -> Unit = { _, _ -> }

    init {
        shared.onNews = ::receive
        Usage.isInCall = { live?.isOn == true }
        claude.onKeyRefused = { key -> android.os.Handler(android.os.Looper.getMainLooper()).post { if (key == secrets["claude"]) isKeyRefused = true } }
        local.onMayWrite = ::tellInCall
        local.onBusy = { if (!local.isBusy) overNotes.localRests(); onLocalBusy() }
        context.app.models.forNotes.onChange = local::look
        shared.setUp(context.filesDir, settings())
    }

    private fun receive(kind: String, json: JSONObject) {
        spy(kind, json)
        when (kind) {
            "live" -> { val was = live; live = Live(json); if (live!!.isPrivate) makingPrivate.isDone(); if (live!!.isPrivate && was?.isPrivate == false && was.id == live!!.id) onMadePrivate() }
            "lines" -> lines = json.list("lines") { Said(it.getString("id"), it.getBoolean("isMe"), java.time.Instant.ofEpochMilli((it.getDouble("time") * 1000).toLong()), it.getString("text"), it.text("name"), it.text("translation")) }
            "usage" -> Usage.shared(json, if (json.getString("name") != "call_ended") emptyMap() else mapOf(
                UsageKey.HEBREW_MODEL to UsageValue.flag(context.app.models.hasHebrew), UsageKey.SECONDS_TO_START to UsageValue.number(secondsToStart),
                // Roughly those of both: the shared code tells only its range.
                UsageKey.PROBLEMS to (UsageValue.shared(json.getJSONObject("values").optString("problems").takeIf { it != "0" }) ?: amount(Usage.problemCount))))
            "calls" -> { calls = json.list("calls", ::PastCall); isWriting = json.getBoolean("isWriting"); libraryProblem = LibraryProblem.of(json); val wasLoaded = isLoaded; isLoaded = json.getBoolean("isLoaded"); savedCalls = if (json.getString("query").isEmpty()) calls.size else savedCalls; tellOpened(); tellUnsaved(json.texts("unsaved").toSet()); if (isLoaded && json.getString("query").isEmpty()) local.saw(calls); if (isLoaded && !wasLoaded) overNotes.correct() }
            "report" -> report = Report(json)
            "shared" -> onShared(json)
            "fileProblem" -> notice = "${json.getString("name")}: ${json.getString("why")}"
            "done" -> {
                val id = json.getString("id")
                tellUnsaved(if (json.optBoolean("isUnsaved")) unsaved + id else unsaved - id)
                val isPrivate = json.optBoolean("isPrivate")
                if (isPrivate) local.ended(json.getBoolean("isSaved"))
                onDone(Over(id, json.getBoolean("isSaved"), json.getBoolean("isWritten"), json.text("title"), json.optBoolean("isNamed"), json.text("began")?.toDouble()?.let(::instant), isPrivate))
            }
            "notesWritten" -> { val id = json.getString("id"); local.wrote(id); overNotes.written(Over(id, isSaved = true, isWritten = true, json.text("title"), json.optBoolean("isNamed"), calls.find { it.id == id }?.began, isPrivate = true)) }
        }
    }

    private fun tellUnsaved(new: Set<String>) { if (new != unsaved) { unsaved = new; overNotes.savedMore(); onUnsaved() } }

    // MARK: For `Usage`

    /** The saved calls were read. */
    var isLoaded = false; private set
    private var savedCalls = 0
    private var toldOpenedAt: Long? = null
    private var isOpening = false
    /** How long the speech models took to load for this call. */
    var secondsToStart = 0

    /** The user opened Baruch. Coming back within the hour isn't told again. */
    fun opened() { isOpening = true; tellOpened() }
    private fun tellOpened() {
        if (!isOpening || !isLoaded || asksAboutUsage) return
        isOpening = false
        val now = android.os.SystemClock.elapsedRealtime()
        if (toldOpenedAt?.let { now - it < 3_600_000 } == true) return
        toldOpenedAt = now
        Usage.tell(UsageEvent.APP_OPENED, UsageKey.FIRST_TIME to UsageValue.flag(savedCalls == 0 && !choices.openedBefore), UsageKey.SAVED_CALLS to amount(savedCalls),
            UsageKey.HEBREW_KEYBOARD to UsageValue.flag(HebrewUse.hasKeyboard(context)), UsageKey.HEBREW_MODEL to UsageValue.flag(context.app.models.hasHebrew), UsageKey.SIGNED_IN to UsageValue.flag(hasKey))
        choices.openedBefore = true
    }

    /** The user hasn't said whether they share how Baruch is used. What is told only once waits for that. */
    val asksAboutUsage get() = UsageLog.isActive(context) && choices.sharesUsage == null
    fun shareUsage(isOn: Boolean) {
        choices.sharesUsage = isOn
        UsageLog.turn(context, isOn)
        tellOpened()
    }

    /** What setup still needs, or null. Each step is told once, and so is its end. */
    fun tellSetup(step: SetupStep?) {
        if (asksAboutUsage) return
        if ((step?.told ?: "") == choices.toldStep) return
        choices.toldStep = step?.told ?: ""
        val again = UsageKey.AGAIN to UsageValue.flag(choices.wasReady)
        if (step != null) Usage.tell(UsageEvent.SETUP, UsageKey.STEP to UsageValue.name(UsageStep.STARTED), UsageKey.SETUP_STEP to UsageValue.name(step), again)
        else Usage.tell(UsageEvent.SETUP, UsageKey.STEP to UsageValue.name(UsageStep.FINISHED), again)
    }

    // MARK: Choices

    private fun settings(): JSONObject = JSONObject().put("userName", choices.userName).put("isProactive", choices.isProactive).put("looksThingsUp", choices.looksThingsUp)
        .put("searchesWeb", choices.searchesWeb).put("writesBriefing", choices.writesBriefing).put("tellsVoicesApart", choices.tellsVoicesApart)
        .put("translatesWithAssistant", choices.translatesCalls).put("monthlyLimit", spending.limit)
        .put("hasLocalModel", local.mayWrite)
        .put("hasKey", secrets["claude"] != null).put("keyNumber", keyNumber).put("accountTools", org.json.JSONArray(accounts.tools().map { it.name }))

    /** After any choice changed. */
    fun choicesChanged() { inCall = inCall.after(InCall(choices.isProactive, choices.looksThingsUp, choices.searchesWeb), isOn = live?.isOn == true); tellInCall() }

    /** The switches in the window during a call, which change that call only. */
    data class InCall(val isProactive: Boolean, val looksThingsUp: Boolean, val searchesWeb: Boolean) {
        /** What Settings says is for the next call: the one going on keeps its own. */
        fun after(settings: InCall, isOn: Boolean) = if (isOn) this else settings
    }
    fun forThisCall(new: InCall) {
        if (new.isProactive != inCall.isProactive) Usage.changed(UsageSetting.PROACTIVE, new.isProactive, duringCall = true)
        if (new.looksThingsUp != inCall.looksThingsUp) Usage.changed(UsageSetting.LOOKS_THINGS_UP, new.looksThingsUp, duringCall = true)
        if (new.searchesWeb != inCall.searchesWeb) Usage.changed(UsageSetting.SEARCHES_WEB, new.searchesWeb, duringCall = true)
        inCall = new
        tellInCall()
    }
    private fun tellInCall() = shared.send("settings", "settings" to settings().put("isProactive", inCall.isProactive).put("looksThingsUp", inCall.looksThingsUp).put("searchesWeb", inCall.searchesWeb))

    /** A call that waits because the old limit was reached goes on at once. Its own switches stay. */
    fun setLimit(dollars: Double) { spending.limit = dollars; tellInCall() }

    /** Tells the shared code that the key is another one, without the key. */
    private var keyNumber = 0

    fun setKey(key: String?) {
        keyNumber++
        secrets["claude"] = key
        hasKey = !key.isNullOrEmpty(); isKeyRefused = false
        Usage.changed(UsageSetting.AI_KEY, hasKey)
        choicesChanged()
    }

    // MARK: The call going on

    /** Claude can't be asked, and is what the user picked. */
    val lacksKey get() = !hasKey && !choices.isPrivate

    /** Who may be in the call that begins. Not on the main thread. */
    fun guests(app: UsageApp) = if (choices.usesCalendarNames && !choices.isPrivate) accounts.guestsNow(app, choices.userName) else emptyList()

    /** `guests` were invited and may not be there. They are only for finding out who is speaking, and are told to nobody else. */
    fun begin(id: String, appName: String, app: UsageApp, microphoneOnly: Boolean, guests: List<String> = emptyList()) {
        secondsToStart = 0; makingPrivate.isDone()
        inCall = InCall(choices.isProactive, choices.looksThingsUp, choices.searchesWeb)  // The last call may have had its own.
        tellInCall()
        val people = participants.split(',', '\n').map(String::trim).filter(String::isNotEmpty)
        // By what is picked now, and for as long as there is this call.
        val isPrivate = choices.isPrivate && CallCore.KNOWS_PRIVATE
        shared.send("start", "start" to JSONObject().put("id", id).put("appName", appName).put("participants", org.json.JSONArray(people)).put("background", background.trim())
            .put("language", choices.language.takeIf { it != "automatic" } ?: JSONObject.NULL).put("microphoneOnly", microphoneOnly)
            .apply { if (isPrivate) put("isPrivate", true) else if (guests.isNotEmpty()) put("guests", org.json.JSONArray(guests)) })
        nowId = id
        Usage.tell(UsageEvent.CALL_STARTED, UsageKey.APP to UsageValue.name(app), UsageKey.LANGUAGE to UsageValue.name(UsageLanguage.of(choices.language)),
            UsageKey.PROACTIVE to UsageValue.flag(choices.isProactive && !isPrivate), UsageKey.LOOKS_THINGS_UP to UsageValue.flag(choices.looksThingsUp && !isPrivate), UsageKey.SEARCHES_WEB to UsageValue.flag(choices.searchesWeb && !isPrivate),
            UsageKey.TRANSLATES_WITH_AI to UsageValue.flag(choices.translatesCalls && !isPrivate), UsageKey.SIGNED_IN to UsageValue.flag(hasKey),
            UsageKey.HAS_NAMES to UsageValue.flag(people.isNotEmpty()), UsageKey.HAS_BACKGROUND to UsageValue.flag(background.isNotBlank()), UsageKey.FILES to amount(live?.files?.size ?: 0))
        participants = ""; background = ""
        if (offersCalendarNames) choices.offeredCalendarNames = true  // It was there to see.
    }

    /** Once, before a call that isn't the first: then the user has enough to allow. */
    val offersCalendarNames get() = !choices.offeredCalendarNames && !choices.usesCalendarNames && !choices.isPrivate && savedCalls > 0

    /** `startedAt` is when the sound began, in seconds since 1970. From any thread. */
    fun heard(line: Line, startedAt: Double) = shared.send("line", "line" to JSONObject().put("isMe", line.isMe).put("text", line.text)
        .put("began", startedAt + line.began).put("ended", startedAt + line.ended).put("language", line.language.name.lowercase())
        .apply { if (line.voice != null) put("voice", org.json.JSONArray().apply { line.voice.forEach { put(it.toDouble()) } }) })

    /** `ending` is one of CallTally.Ending. */
    fun end(ending: Ending) {
        live?.let { if (it.isPrivate && it.id != null && it.began != null) local.ends(it.id, (System.currentTimeMillis() - it.began.toEpochMilli()) / 1000.0) }
        shared.send("stop", "text" to ending.told)
    }
    enum class Ending { USER, BY_ITSELF, PROBLEM }
    /** The call going on. There is no way back. */
    fun makePrivate() = makingPrivate.begin()
    val makingPrivate = MakingPrivate({ shared.send("makePrivate") }, { live?.isPrivate == true || live?.isOn != true }, { isHeld -> if (isHeld) claude.hold() else claude.goOn() }) { wait, what ->
        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(what, wait) }
    fun answerNow() = shared.send("answerNow")
    fun lookUp() = shared.send("lookUp")
    /** "english", "hebrew", or null to stop. For the call going on. */
    fun translate(language: String?) = shared.send("translate", "text" to language)
    fun updateNotes() = shared.send("updateNotes")
    fun addFile(file: Documents.Read) = shared.send("addFile", "name" to file.name, "pages" to file.pages, "isPaged" to file.isPaged, "isMarkdown" to file.isMarkdown)
    fun removeFile(id: String) = shared.send("removeFile", "id" to id)
    fun forgetMyVoice() = shared.send("forgetVoice")

    // MARK: Saved calls

    private var isSearching = false
    fun search(query: String) {
        if (query.isNotBlank() && !isSearching) Usage.tell(UsageEvent.SEARCH_USED)
        isSearching = query.isNotBlank()
        shared.send("search", "text" to query)
    }
    fun open(id: String?) { if (id == null) report = null; else if (id != openId) Usage.tell(UsageEvent.PAST_CALL_OPENED); openId = id; shared.send("open", "id" to id) }
    private var openId: String? = null
    fun rename(id: String, title: String) { shared.send("renameCall", "id" to id, "name" to title.trim()) }
    fun renameSpeaker(call: String, was: String, name: String) { shared.send("renameSpeaker", "id" to call, "was" to was, "name" to name.trim()) }
    fun writeNotes(id: String) { Usage.used(UsageAction.RETRY); shared.send("writeNotes", "id" to id) }
    /** Those that couldn't be saved. They are also tried every half minute. */
    fun saveAgain() = shared.send("saveAgain")
    /** Since the start. */
    val deleted = mutableSetOf<String>()
    fun delete(ids: List<String>) { Usage.used(UsageAction.DELETE); deleted += ids; shared.send("delete", "ids" to ids); ids.forEach { recordings.delete(it); overNotes.drop(it) } }
    /** The notes as text, for other apps: plain, html, markdown, title and fileName. */
    fun export(id: String, onReady: (JSONObject) -> Unit) { onShared = onReady; shared.send("share", "id" to id) }
}
