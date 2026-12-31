package com.elashvili.baruch

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** Why the notes of a private call aren't written yet. */
enum class LocalWait {
    /** The phone could never hold the model, or it ended the app twice in each way to run it. */
    MEMORY, UNUSABLE,
    /** It isn't there: nobody asked for it, or it is on its way. */
    NOT_WANTED, COMING,
    /** It never came back, and can only be used once the app has started anew. */
    STUCK,
    CHARGING,
    /** Nothing is in the way. Another call goes on or is written first, or Android hasn't given Baruch the time yet. */
    TIME;

    /** For a call that is over. */
    val told get() = when (this) {
        MEMORY -> "This phone has too little memory to write notes itself, so there is only the transcript."
        UNUSABLE -> "The model for the notes doesn't run on this phone, so there is only the transcript."
        NOT_WANTED -> "There are no notes without the model for them. Get it in Settings, and they are written."
        COMING -> "Notes come when the model is there."
        STUCK -> "The model for the notes stopped. They come once Baruch was closed and opened again."
        CHARGING -> "Notes come when the phone is charging. A long call takes this phone a while."
        TIME -> "The notes come soon, written on this phone."
    }
    /** In the list of calls. */
    val short get() = when (this) {
        MEMORY, UNUSABLE -> "Transcript only"
        NOT_WANTED, COMING -> "Notes come when the model is there"
        STUCK -> "Notes come after a restart of Baruch"
        CHARGING -> "Notes come when the phone is charging"
        TIME -> "Notes come soon"
    }
}

/** The rules of `LocalWork`, without Android. */
object LocalRules {
    /**
     * In bytes, as the phone is sold. The model took 5.3 GB, and Android, its services and the app that is open need about 5 more, or Android ends
     * something, first of all Baruch. So 8 GB is too little and 12 GB is enough. Some makers count 12 GB as a little less.
     */
    const val LEAST_MEMORY = 11_000_000_000L
    const val LONG_CALL = 35 * 60.0
    /** In seconds. A Pixel 10 Pro XL takes 40 to 65 for a whole part. */
    const val SLOW_PART = 120
    /** A shorter prompt says little about how long a whole part takes, which has up to 5,000 characters. */
    const val WHOLE_PART = 4_000

    /** `length` is that of the call in seconds, and `secondsForPart` how long this phone last took for a part of one, or 0. */
    fun waitsForCharging(length: Double, secondsForPart: Int, isCharging: Boolean) = !isCharging && length > LONG_CALL && secondsForPart > SLOW_PART

    fun wait(hasMemory: Boolean, isUsable: Boolean, isThere: Boolean, isWanted: Boolean, waitsForCharging: Boolean, isStuck: Boolean = false) = when {
        !hasMemory -> LocalWait.MEMORY
        !isUsable -> LocalWait.UNUSABLE
        !isThere -> if (isWanted) LocalWait.COMING else LocalWait.NOT_WANTED
        isStuck -> LocalWait.STUCK
        waitsForCharging -> LocalWait.CHARGING
        else -> LocalWait.TIME
    }
}

/**
 * Decides when the model on this phone may write the notes of private calls, and tells the shared code with `hasLocalModel`. Android gives an app
 * minutes of work only while it is on the screen, has a notification for it (CallService), or was woken for a job. Without one of these the notes
 * would stop halfway, so they wait. What Android does is in LocalPhone. Use it on the main thread.
 */
class LocalWork(private val here: Here) {
    /** What this needs from Android. */
    interface Here {
        val notes: LocalNotes
        /** Nothing is in the way but time and the charger, or what is. */
        fun wait(waitsForCharging: Boolean): LocalWait
        /** See `Choices`. */
        var secondsForPart: Int
        val isCharging: Boolean
        /** The model has something to do, or does it. */
        val isAsking: Boolean
        /** Asks for a notification, with which Android lets this go on when the user leaves. */
        fun stay()
        /** The job that is to wake Baruch. The same as before changes nothing. */
        fun plan(job: Job)
        fun after(milliseconds: Long, what: Runnable)
        fun not(what: Runnable)
    }
    enum class Job {
        NONE,
        /** In a while: mostly the notes are being written already, and this is for when Android ends Baruch meanwhile. */
        LATER,
        SOON,
        CHARGING,
    }

    val notes get() = here.notes
    /** Something is asked or was a moment ago: between two parts of a call there is a gap. */
    var isBusy by mutableStateOf(false); private set
    private var waitsForCharging by mutableStateOf(false)

    /** What gives Baruch the time. */
    var isInFront = false; set(value) { field = value; look() }
    var hasService = false; set(value) { field = value; look() }
    private var hasJob = false
    /** A call goes on, is waited for or about to begin. */
    private var isInCall = false
    /** Called when `isBusy` has changed. */
    var onBusy: () -> Unit = {}

    /** The saved calls were read. Before that nobody can say what waits. */
    private var isKnown = false
    /** The private calls whose notes aren't there yet, though they could be. */
    private var pending = emptySet<String>()
    /** One that is just ending. */
    private var ending: String? = null
    /** Whether each of those has to wait for the charger. It is decided once: when it ends, or when Baruch starts. */
    private val needsCharger = mutableMapOf<String, Boolean>()

    /** What `hasLocalModel` was last said to be. */
    var mayWrite = false; private set
    var onMayWrite: () -> Unit = {}

    init {
        notes.onChange = { here.after(0, ::asked) }
        notes.onAnswer = { seconds, characters -> if (characters >= LocalRules.WHOLE_PART) here.after(0) { here.secondsForPart = maxOf(1, seconds.toInt()) } }
    }

    val wait get() = here.wait(waitsForCharging)

    /** After anything changed that this depends on. */
    fun look() {
        // It isn't asked for again when it is unplugged: then the notes have mostly begun.
        if (needsCharger.values.any { it } && here.isCharging) release()
        waitsForCharging = needsCharger.values.any { it }
        tellMayWrite()
        // Asking for a job that is running would stop it, and one from before stays until it is known whether it is needed.
        if (hasJob || !isKnown) return
        here.plan(if (pending.isEmpty() && !isBusy) Job.NONE else when (wait) { LocalWait.TIME, LocalWait.STUCK -> Job.LATER; LocalWait.CHARGING -> Job.CHARGING; else -> Job.NONE })
    }
    private fun release() = needsCharger.keys.toList().forEach { needsCharger[it] = false }
    private fun tellMayWrite() {
        val may = isKnown && !isInCall && (isInFront || hasService || hasJob) && wait == LocalWait.TIME
        if (may != mayWrite) { mayWrite = may; onMayWrite() }
    }
    private fun decide(call: String, seconds: Double) { if (call !in needsCharger) needsCharger[call] = LocalRules.waitsForCharging(seconds, here.secondsForPart, here.isCharging) }

    // MARK: Calls

    /** All saved calls, not only those that match a search. */
    fun saw(calls: List<PastCall>) {
        val new = calls.filter { it.isPrivate && (it.waitsForModel || it.isWriting) }
        for (call in new) { decide(call.id, call.seconds); if (call.isWriting) needsCharger[call.id] = false }
        pending = new.map { it.id }.toSet()
        if (ending in pending) ending = null
        needsCharger.keys.retainAll { it in pending || it == ending }
        isKnown = true
        look()
    }
    /** Also when a search is open, and `saw` isn't called. */
    fun wrote(call: String) { pending -= call; needsCharger -= call; look() }

    /** Before anything of a call is loaded, and also while one is waited for: from now on nothing of the model begins or goes on. */
    fun callBegins() { isInCall = true; notes.hold(); look() }
    /** The speech models are closed, and no other call begins at once. */
    fun callIsOver() {
        isInCall = false; notes.goOn(); look()
        // Those that wait begin in a moment, also when no call came of it.
        if (mayWrite && pending.isNotEmpty()) stayBusy()
    }

    /** Before the shared code hears of the end of a private call, and could begin with its notes. */
    fun ends(call: String, seconds: Double) { ending = call; decide(call, seconds); look() }
    /** It is over. Its notes begin in a moment if it is saved, and without this Baruch would rest in between. */
    fun ended(isSaved: Boolean) {
        if (!isSaved) { ending?.let(needsCharger::remove); ending = null; return look() }
        if (mayWrite) stayBusy()
    }
    private fun stayBusy() { here.not(rest); busy(true); here.after(GAP, rest) }

    // MARK: The model at work

    private fun asked() {
        here.not(rest)
        if (!here.isAsking) return here.after(GAP, rest)
        busy(true)
        // While Baruch is on the screen it may begin this, and then it goes on when the user leaves.
        if (!hasService) here.stay()
    }
    private val rest = Runnable { busy(false); look() }
    private fun busy(new: Boolean) { if (new != isBusy) { isBusy = new; onBusy() } }

    // MARK: The job, for when nobody has Baruch open

    private var idle = 0
    private var onJobOver: (Boolean) -> Unit = {}

    /** The phone is on its charger. That job only wakes Baruch and asks for another, because Android would stop it when the phone is unplugged. */
    fun isOnCharger() { release(); look(); if (!hasJob) here.plan(Job.SOON) }

    /** `isOver` is called unless Android stops it, with whether another is needed. That comes after a pause, which grows each time (LocalPhone). */
    fun jobBegins(isOver: (Boolean) -> Unit) {
        hasJob = true; idle = 0; onJobOver = isOver
        look()
        here.not(watch); here.after(EVERY, watch)
    }
    private val watch: Runnable = Runnable { watchJob() }
    private fun watchJob() {
        if (!hasJob) return
        idle = if (isBusy || !isKnown) 0 else idle + 1
        if (isKnown && !isBusy && (pending.isEmpty() || idle >= 2)) {
            val again = needsAnother()
            onJobOver(again)
            hasJob = false
            // Not `look`: Android already has the next one.
            if (again) tellMayWrite() else look()
        } else here.after(EVERY, watch)
    }
    /** Android wants its time back, which is after about ten minutes, or sooner. Says whether another is needed. */
    fun jobStops(): Boolean { hasJob = false; here.not(watch); tellMayWrite(); return needsAnother() }
    private fun needsAnother() = !isKnown || (pending.isNotEmpty() || isBusy) && wait.let { it == LocalWait.TIME || it == LocalWait.STUCK }

    companion object { const val GAP = 20_000L; const val EVERY = 15_000L }
}
