package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationManager
import android.content.Context

/** The notifications for calls that are over, one for each. They stay right after `CallService` has ended too. Use it on the main thread. */
class OverNotes(private val context: Context, private val baruch: Baruch) {
    private val notes = context.getSystemService(NotificationManager::class.java)
    /** Those that were told of as not saved. */
    private val unsaved = mutableMapOf<String, Over>()

    fun tell(call: Over) {
        val isUnsaved = call.id in baruch.unsaved
        if (isUnsaved) unsaved[call.id] = call else unsaved -= call.id
        val (what, more) = AfterCall.told(call.isWritten, isUnsaved, baruch.hasKey, baruch.recordings[call.id]?.until?.let { "The recording is deleted ${Recordings.length(baruch.choices.keepsSoundFor)} after the call unless you keep it." })
        notify(call.id, call.name, what, more)
    }

    /** Or less. What was said of a call that is saved by now isn't true any more. */
    fun savedMore() {
        for ((id, call) in unsaved.filterKeys { it !in baruch.unsaved }) { unsaved -= id; if (id in baruch.deleted) drop(id) else tell(call) }
    }

    fun drop(call: String) = notes.cancel(call, NOTE)

    /** Its name says what a call was about, so none of this is on a locked phone. It is there once the phone is unlocked. */
    private fun notify(call: String, name: String?, what: String, more: String?) {
        val text = if (name == null) more else listOfNotNull(what, more).joinToString(". ")
        notes.notify(call, NOTE, Notification.Builder(context, CallService.CHANNEL).setSmallIcon(R.drawable.note).setContentTitle(name ?: what).setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setAutoCancel(true).setContentIntent(CallService.open(context, call)).setVisibility(Notification.VISIBILITY_SECRET)
            .setGroup(call).build())  // Or Android bundles them, and a tap on the bundle opens only the newest and clears all.
    }

    companion object { const val NOTE = 11 }
}
