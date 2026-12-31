package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.io.File

/** The notifications for calls that are over, one for each. They stay right after `CallService` has ended too. Use it on the main thread. */
class OverNotes(private val context: Context, private val baruch: Baruch) {
    private val notes = context.getSystemService(NotificationManager::class.java)
    /** Those that were told of as not saved. */
    private val unsaved = mutableMapOf<String, Over>()
    /** Private calls of which it was said that their notes are being written. */
    private val awaited = mutableMapOf<String, Over>()
    init { notes.createNotificationChannel(CallService.channel()) }

    /** The model on this phone wrote its notes. */
    fun written(call: Over) { awaited -= call.id; if (call.id !in baruch.deleted && !(baruch.isInFront && baruch.report?.id == call.id)) tell(call) else drop(call.id) }

    /** The model has stopped. What it wrote was told, so the rest failed or has to wait again. */
    fun localRests() {
        for ((id, call) in awaited.toMap()) {
            // A search may leave it out.
            val how = after(baruch.calls.find { it.id == id }, baruch.local.mayWrite)
            if (how == Rest.WRITES) continue
            awaited -= id
            if (how != Rest.WRITTEN) tell(call, if (how == Rest.WAITS) null else "The notes couldn't be written. Open the call to try again.")
        }
    }

    fun tell(call: Over) = tell(call, null)
    private fun tell(call: Over, problem: String?) {
        val isUnsaved = call.id in baruch.unsaved
        if (isUnsaved) unsaved[call.id] = call else unsaved -= call.id
        val wait = baruch.local.wait
        if (call.isPrivate && !call.isWritten && problem == null && wait == LocalWait.TIME) awaited[call.id] = call
        val (what, more) = AfterCall.told(call.isWritten, isUnsaved, baruch.hasKey, wait = if (call.isPrivate) problem ?: wait.told else null, recording = baruch.recordings[call.id]?.until?.let { "The recording is deleted ${Recordings.length(baruch.choices.keepsSoundFor)} after the call unless you keep it." })
        notify(call.id, call.name, what, more, isUnsaved)
    }

    /** Or less. What was said of a call that is saved by now isn't true any more. */
    fun savedMore() {
        for ((id, call) in unsaved.filterKeys { it !in baruch.unsaved }) { unsaved -= id; if (id in baruch.deleted) drop(id) else tell(call) }
        SaveJob.schedule(context, baruch.unsaved.isNotEmpty())
    }

    /** What was only in memory is lost if Baruch ended meanwhile. Its last notifications can still say that it keeps trying. */
    fun correct() {
        for (old in notes.activeNotifications.filter { it.id == NOTE && it.notification.extras.getBoolean(UNSAVED) }) {
            val id = old.tag ?: continue
            if (id in baruch.unsaved) continue
            // Not from `calls`, which holds only what matches a search.
            val (what, more) = AfterCall.lost(isThere = File(context.filesDir, "calls/$id.json").exists())
            notify(id, old.notification.extras.getString(NAME), what, more, isUnsaved = false)
        }
    }

    fun drop(call: String) = notes.cancel(call, NOTE)

    /** Its name says what a call was about, so none of this is on a locked phone. It is there once the phone is unlocked. */
    private fun notify(call: String, name: String?, what: String, more: String?, isUnsaved: Boolean) {
        val text = if (name == null) more else listOfNotNull(what, more).joinToString(". ")
        notes.notify(call, NOTE, Notification.Builder(context, CallService.CHANNEL).setSmallIcon(R.drawable.note).setContentTitle(name ?: what).setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setAutoCancel(true).setContentIntent(CallService.open(context, call)).setVisibility(Notification.VISIBILITY_SECRET)
            .setGroup(call)  // Or Android bundles them, and a tap on the bundle opens only the newest and clears all.
            .addExtras(Bundle().apply { putBoolean(UNSAVED, isUnsaved); putString(NAME, name) }).build())
    }

    enum class Rest { WRITES, WRITTEN, WAITS, FAILED }
    companion object {
        /** How it is with the notes of a private call that weren't told of when the model stopped. Without knowing the call: it only stops with some left when it may not write. */
        fun after(call: PastCall?, mayWrite: Boolean) = when {
            call == null -> if (mayWrite) Rest.FAILED else Rest.WAITS
            call.isWriting -> Rest.WRITES
            call.waitsForModel -> Rest.WAITS
            call.status != null -> Rest.FAILED
            else -> Rest.WRITTEN
        }
        const val NOTE = 11; private const val UNSAVED = "baruch.unsaved"; private const val NAME = "baruch.name"
    }

    /**
     * Tries again to save what isn't. Android stops an app that does nothing, and with it the shared code's own tries every half
     * minute: only a job wakes it for a moment. If Baruch ended meanwhile, this starts it, and it corrects what was said.
     */
    class SaveJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            val baruch = app.baruch
            baruch.saveAgain()
            Handler(Looper.getMainLooper()).postDelayed({
                if (baruch.isLoaded && baruch.unsaved.isEmpty()) schedule(this, false)
                jobFinished(params, false)
            }, 5_000)
            return true
        }
        override fun onStopJob(params: JobParameters) = false  // It comes again anyway.

        companion object {
            private const val JOB = 8
            /** Every quarter of an hour, which is as often as Android allows, and only while a call isn't saved. */
            fun schedule(context: Context, isOn: Boolean) {
                val jobs = context.getSystemService(JobScheduler::class.java)
                if (!isOn) jobs.cancel(JOB)
                else if (jobs.getPendingJob(JOB) == null) jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, SaveJob::class.java)).setPeriodic(15 * 60_000L).build())
            }
        }
    }
}
