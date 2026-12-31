package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.lifecycle.LifecycleService
import com.elashvili.baruch.Baruch.Listening
import com.elashvili.baruch.helper.Side
import java.util.UUID
import kotlin.concurrent.thread
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * Listens to a call, also with the app closed, and stays until its notes are written, so that Android lets them finish,
 * and for a while until the call is saved (AfterCall.kt). The next call can begin meanwhile. Nothing runs in between. The notes of
 * private calls are written on this phone, which takes minutes, so it also stays for those, whenever they are written.
 */
class CallService : LifecycleService() {
    private val main = Handler(Looper.getMainLooper())
    private val baruch by lazy { app.baruch }
    private val panel by lazy { Panel(this) }
    private val awake by lazy { getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "baruch:call").apply { setReferenceCounted(false) } }
    @Volatile private var isStopped = false
    @Volatile private var ending = Baruch.Ending.USER
    @Volatile private var end = CallEnd()
    private var isRunning = false
    /** Asked for while the last words of the call before were written down: whether it is for the room. */
    private var next: Boolean? = null
    /** What went wrong in the last call is told, so nothing more is said about it being empty. */
    private var hadProblem = false
    private val after = AfterCall()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        baruch.onLocalBusy = ::rest
        when (intent?.action) {
            WRITE -> { getSystemService(NotificationManager::class.java).createNotificationChannel(channel()); startForeground(NOTE, shown.takeIf { isRunning } ?: note(WRITING, canStop = false), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) }
            STOP -> { isStopped = true; next = null }
            KEEP -> synchronized(this) { end.keepListening() }
            else -> {
                val roomOnly = intent?.getBooleanExtra(ROOM, false) == true
                if (!isRunning) begin(roomOnly) else {
                    if (baruch.listening.state == Listening.State.ENDING) next = roomOnly
                    // Android wants this after every start.
                    startForeground(NOTE, shown ?: note("Getting ready…"), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                }
            }
        }
        // Those two only come to one that is already there.
        if (intent?.action != STOP && intent?.action != KEEP) baruch.local.hasService = true
        rest()
        return START_NOT_STICKY
    }

    override fun onDestroy() { super.onDestroy(); baruch.onLocalBusy = {}; baruch.local.hasService = false }

    private fun begin(roomOnly: Boolean) {
        baruch.local.callBegins()
        isRunning = true; baruch.isInCall = true; isStopped = false; ending = Baruch.Ending.USER; end = CallEnd(); next = null; after.begin(); main.removeCallbacks(restLater)
        Usage.forgetProblems()
        getSystemService(NotificationManager::class.java).apply {
            createNotificationChannel(channel())
            cancel(CallNews.NOTE)
        }
        startForeground(NOTE, note("Getting ready…"), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        awake.acquire(6 * 3_600_000L)
        baruch.onDone = ::finished
        baruch.onUnsaved = ::rest
        baruch.onMadePrivate = { listening?.let { (what, since) -> update(what(true), since) } }
        baruch.listening = Listening(Listening.State.STARTING)
        thread(name = "call") { listen(roomOnly) }
    }

    /** Ends when there is nothing left to do. */
    private fun rest() {
        val stage = after.next(isRunning, baruch.unsaved.isNotEmpty(), SystemClock.uptimeMillis(), writesHere = baruch.local.isBusy)
        if (stage == AfterCall.Next.WORK) return
        if (stage == AfterCall.Next.WRITE) {
            baruch.isInCall = false
            if (!awake.isHeld) awake.acquire(6 * 3_600_000L)
            return update(WRITING, canStop = false)
        }
        if (awake.isHeld) awake.release()
        baruch.isInCall = false
        if (stage == AfterCall.Next.REST) { baruch.local.hasService = false; return stopSelf() }
        update("A call isn't saved yet", canStop = false)
        if (!main.hasCallbacks(restLater)) main.postDelayed(restLater, AfterCall.LONGEST)
    }
    private val restLater = Runnable(::rest)

    private fun show(listening: Listening) = main.post { baruch.listening = listening }

    private fun listen(roomOnly: Boolean) {
        val problem = try { run(roomOnly) } catch (e: Exception) { Log.e(Helper.TAG, "The call", e); Usage.problem(UsageArea.START, UsageCode.OTHER, goesOn = false); "Something went wrong, and Baruch stopped listening." }
        main.post {
            if (problem != null) tell(problem)
            panel.hide()
            baruch.listening = Listening()
            isRunning = false
            next?.let(::begin)
            if (!isRunning) baruch.local.callIsOver()
            rest()
        }
    }

    /** What to tell the user if it didn't work. */
    private fun run(roomOnly: Boolean): String? {
        fun fails(code: UsageCode, why: String): String { Usage.problem(UsageArea.START, code, goesOn = false); return why }
        if (baruch.choices.isPrivate && !CallCore.KNOWS_PRIVATE) return "This version of Baruch can't keep a call private. Pick something else under Notes and answers."
        if (!Speech.isSupported) return fails(UsageCode.PHONE_TOO_OLD, Speech.TOO_OLD)
        if (!app.models.isReady) return fails(UsageCode.MODELS_MISSING, "Baruch still needs its speech models. Open Baruch to get them.")
        val ready = app.helper.ensureRunning()
        if (ready.state != Helper.State.READY) return fails(ready.state.code ?: UsageCode.OTHER, ready.state.advice)
        val audio = getSystemService(AudioManager::class.java)
        fun kind() = when (audio.mode) {
            AudioManager.MODE_IN_CALL -> Side.Kind.PHONE
            AudioManager.MODE_IN_COMMUNICATION -> Side.Kind.INTERNET
            else -> null
        }
        if (!roomOnly && kind() == null) {
            show(Listening(Listening.State.WAITING))
            update("Waiting for your call")
            val since = System.currentTimeMillis()
            while (kind() == null) {
                if (isStopped) return null
                if (System.currentTimeMillis() - since > LONGEST_WAIT) return fails(UsageCode.NO_CALL, "No call began, so Baruch stopped waiting.")
                Thread.sleep(300)
            }
        }
        val id = UUID.randomUUID().toString().uppercase()
        val caller = if (roomOnly) null else app.helper.caller()
        val name = if (roomOnly) "Microphone" else label(caller) ?: "Call"
        val kindOfApp = if (roomOnly) UsageApp.MICROPHONE else UsageApp.of(caller)
        val guests = baruch.guests(kindOfApp)
        val startedAt = System.currentTimeMillis()
        main.post {
            baruch.begin(id, name, kindOfApp, roomOnly, guests)
            baruch.listening = Listening(Listening.State.ON, isLoading = true)
            if (baruch.choices.showsPanel) panel.show()
        }
        val what = { isPrivate: Boolean -> listeningTo(name.takeIf { !roomOnly }, isPrivate) }
        listening = what to startedAt
        update(what(baruch.choices.isPrivate), since = startedAt)
        val recorder = Recorder(baruch.recordings.newFile(id), if (roomOnly) 1 else 2)
        val problem = try { transcribe(roomOnly, startedAt, ::kind, recorder) } catch (e: Exception) { Log.e(Helper.TAG, "The call", e); ending = Baruch.Ending.PROBLEM; Usage.problem(UsageArea.SOUND, UsageCode.OTHER, goesOn = false); "Something went wrong, and Baruch stopped listening." }
        val isWhole = recorder.finish()
        listening = null
        // Whatever happened, or the next call would be taken for more of this one.
        main.post {
            after.writing += id
            hadProblem = problem != null
            if (!isWhole || recorder.hasFailed) Usage.problem(UsageArea.SAVING, UsageCode.RECORDING_NOT_SAVED)
            val isWanted = baruch.recordings.keepsNext
            AfterCall.lostSound(isWanted, isThere = baruch.recordings.settle(id, isWhole), hasFailed = recorder.hasFailed)?.let(::tell)
            update(if (baruch.live?.isPrivate == true) "Saving the call" else "Writing the notes", canStop = false)
            baruch.end(ending)
            // In case no answer ever comes. Names and notes together give up sooner than this.
            main.postDelayed({ if (after.writing.remove(id)) rest() }, 5 * 60_000L)
        }
        return problem
    }

    private fun transcribe(roomOnly: Boolean, startedAt: Long, kind: () -> Side.Kind?, recorder: Recorder): String? {
        // The language picked is for the notes. What is spoken is always recognized.
        val expected = when (baruch.choices.language) { "english" -> CallLanguage.ENGLISH; "hebrew" -> CallLanguage.HEBREW; else -> null }
        val transcriber = LiveTranscriber(expected, baruch.choices.tellsVoicesApart, { baruch.local.notes.makeRoom(); Speech(app.models.folder) }) { baruch.heard(it, startedAt / 1000.0) }
        transcriber.onReady = { main.post { baruch.secondsToStart = ((System.currentTimeMillis() - startedAt) / 1000).toInt(); baruch.listening = baruch.listening.copy(isLoading = false) } }
        val problem = try { hear(roomOnly, startedAt, kind, transcriber, recorder) } finally {
            show(Listening(Listening.State.ENDING))
            update("Writing down the last words", canStop = false)
            transcriber.finish()
        }
        val hadHebrew = app.models.hasHebrew  // Whoever had it gets it again.
        if (LiveTranscriber.wasInHebrew(transcriber.missedHebrew, transcriber.spokenClips)) main.post { baruch.choices.heardHebrew = true }
        fun fails(code: UsageCode, goesOn: Boolean, why: String): String { Usage.problem(UsageArea.SPEECH, code, goesOn); if (!goesOn) ending = Baruch.Ending.PROBLEM; return why }
        return when {
            transcriber.isBroken -> if (app.models.dropDamaged().also { if (hadHebrew) main.post { baruch.choices.understandsHebrew = true } }) fails(UsageCode.MODEL_DAMAGED, false, "A speech model is damaged. Open Baruch to get it again.") else fails(UsageCode.MODELS_NOT_LOADED, false, "The speech models didn't load. Close a few apps, then try again.")
            problem != null -> problem
            transcriber.failures > 0 -> fails(UsageCode.WORDS_LOST, true, "Baruch missed some words, because a speech model failed.")
            else -> null
        }
    }

    private fun hear(roomOnly: Boolean, startedAt: Long, kind: () -> Side.Kind?, transcriber: LiveTranscriber, recorder: Recorder): String? {
        val heard = mutableMapOf(true to 0L, false to 0L)
        val sum = mutableMapOf(true to 0.0, false to 0.0); val count = mutableMapOf(true to 0, false to 0)
        var drawn = 0L; var current = kind() ?: Side.Kind.INTERNET; var failures = 0; var hasHeardThem = false
        if (roomOnly) current = Side.Kind.ROOM
        fun goesOn(): Boolean {
            if (isStopped || transcriber.isBroken) return false
            if (roomOnly) return true
            val now = kind()
            val endsAt = synchronized(this) { end.update(now != null, System.currentTimeMillis()); end.endsAt }
            if (endsAt != baruch.listening.endsAt) main.post { baruch.listening = baruch.listening.copy(endsAt = endsAt) }
            if (endsAt != null && System.currentTimeMillis() >= endsAt) { ending = Baruch.Ending.BY_ITSELF; isStopped = true; return false }
            // From the phone to the internet or back, as when WhatsApp answers during a phone call.
            if (now != null && now != current) { current = now; return false }
            return true
        }
        while (!isStopped && !transcriber.isBroken) {
            try {
                app.helper.listen(current, ::goesOn) { isMe, _, sound ->
                    if (isMe && mutesMe) sound.fill(0)
                    // What was missed while nobody listened counts as silence, or later words would get earlier times.
                    val behind = (System.currentTimeMillis() - startedAt) * ClipCutter.RATE / 1000 - heard[isMe]!! - sound.size
                    val gap = if (behind > 2 * ClipCutter.RATE) ShortArray(minOf(behind, 60L * ClipCutter.RATE).toInt()) else null
                    for (piece in listOfNotNull(gap, sound)) { transcriber.add(isMe, piece); recorder.add(isMe, piece); heard[isMe] = heard[isMe]!! + piece.size }
                    failures = 0
                    for (sample in sound) sum[isMe] = sum[isMe]!! + sample.toDouble() * sample
                    count[isMe] = count[isMe]!! + sound.size
                    if (System.nanoTime() - drawn < 100_000_000) return@listen
                    drawn = System.nanoTime()
                    val (mine, theirs) = listOf(true, false).map { side ->
                        val rms = sqrt(sum[side]!! / maxOf(count[side]!!, 1)); sum[side] = 0.0; count[side] = 0
                        if (rms < 1) 0f else ((20 * log10(rms / 32_768) + 75) / 60).toFloat().coerceIn(0f, 1f)
                    }
                    if (theirs > 0) hasHeardThem = true
                    val isSilent = !roomOnly && !hasHeardThem && System.currentTimeMillis() - startedAt > 8_000
                    if (isSilent) Usage.problem(UsageArea.SOUND, UsageCode.NO_SOUND)
                    main.post { baruch.myLevel = mine; baruch.theirLevel = theirs; if (baruch.listening.isSilent != isSilent) baruch.listening = baruch.listening.copy(isSilent = isSilent) }
                }
            } catch (e: Exception) {
                Log.w(Helper.TAG, "The sound stopped", e)
                if (isStopped) break
                if (++failures > 5) {
                    Usage.problem(UsageArea.SOUND, UsageCode.RECORDING_STOPPED, goesOn = false); ending = Baruch.Ending.PROBLEM
                    return "Baruch lost the sound of the call." + if (baruch.unsaved.isEmpty()) " What was said until then is saved." else ""
                }
                Thread.sleep(300)
                app.helper.ensureRunning()
            }
        }
        return null
    }

    private fun label(caller: String?): String? = when (caller) {
        null -> null
        "com.google.android.dialer", "com.android.server.telecom", "com.android.phone", "com.samsung.android.dialer", "android" -> "Phone"
        "com.google.android.apps.tachyon", "com.google.android.apps.meetings" -> "Google Meet"
        else -> runCatching { packageManager.getApplicationLabel(packageManager.getApplicationInfo(caller, 0)).toString() }.getOrNull()
    }

    private fun finished(call: Over) {
        after.writing -= call.id
        if (call.isSaved) baruch.overNotes.tell(call)
        else { baruch.recordings.delete(call.id); if (!hadProblem) tell("Baruch heard nobody speak, so there are no notes.") }
        rest()
    }

    /** On Baruch's own screen, or as a notification when that isn't in front. */
    private fun tell(what: String) = if (baruch.isInFront) baruch.notice = what else notify("Baruch", what)

    private fun notify(title: String, text: String?) = getSystemService(NotificationManager::class.java)
        .notify(title, OverNotes.NOTE, Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle(title).setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setAutoCancel(true).setContentIntent(open(this)).build())

    // MARK: Its notification

    @Volatile private var shown: Notification? = null
    /** What it says while a call goes on, by whether that is private, and since when. */
    @Volatile private var listening: Pair<(Boolean) -> String, Long>? = null
    private fun update(text: String, since: Long? = null, canStop: Boolean = true) = getSystemService(NotificationManager::class.java).notify(NOTE, note(text, since, canStop))
    private fun note(text: String, since: Long? = null, canStop: Boolean = true): Notification = Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle(text)
        .setOngoing(true).setContentIntent(open(this)).setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        .apply { if (since != null) setUsesChronometer(true).setWhen(since).setShowWhen(true) }
        .apply { if (canStop) addAction(Notification.Action.Builder(null, "Stop", PendingIntent.getService(this@CallService, 1, Intent(this@CallService, CallService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)).build()) }
        .build().also { shown = it }

    companion object {
        /** Tests set it, so that nothing said in the room is heard, kept or sent. */
        @Volatile var mutesMe = false
        private const val STOP = "stop"; private const val KEEP = "keep"; private const val ROOM = "room"; private const val WRITE = "write"
        private const val WRITING = "Writing the notes on this phone"
        fun channel() = NotificationChannel(CHANNEL, "During a call", NotificationManager.IMPORTANCE_LOW)
        /** `app` is null for people in one room. */
        fun listeningTo(app: String?, isPrivate: Boolean) = (if (isPrivate) "Private: listening" else "Listening") + if (app == null) " to the room" else " to your $app call"
        const val CHANNEL = "call"; private const val NOTE = 10
        private const val LONGEST_WAIT = 15 * 60_000L

        fun intent(context: Context, roomOnly: Boolean = false) = Intent(context, CallService::class.java).putExtra(ROOM, roomOnly)
        fun start(context: Context, roomOnly: Boolean = false) { context.startForegroundService(intent(context, roomOnly)) }
        /** For notes of private calls while no call goes on. Android refuses it when Baruch isn't on the screen; then WriteJob gives the time. */
        fun write(context: Context) {
            try { context.startForegroundService(Intent(context, CallService::class.java).setAction(WRITE)) } catch (e: IllegalStateException) { Log.i(Helper.TAG, "The notes are written without a notification") }
        }
        fun stop(context: Context) { context.startService(Intent(context, CallService::class.java).setAction(STOP)) }
        fun keepListening(context: Context) { context.startService(Intent(context, CallService::class.java).setAction(KEEP)) }
        fun open(context: Context, call: String? = null): PendingIntent = PendingIntent.getActivity(context, call.hashCode(),
            Intent(context, MainActivity::class.java).setIdentifier(call).putExtra(MainActivity.CALL, call), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}
