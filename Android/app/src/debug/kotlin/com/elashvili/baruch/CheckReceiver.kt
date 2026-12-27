package com.elashvili.baruch

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/** For checks through adb: `do` is start, room, stop, shots (allow screenshots), models or state. */
class CheckReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val baruch = context.app.baruch
        when (intent.getStringExtra("do")) {
            "start" -> CallService.start(context)
            "room" -> CallService.start(context, roomOnly = true)
            "about" -> { baruch.participants = intent.getStringExtra("people") ?: ""; baruch.background = intent.getStringExtra("text") ?: "" }
            "mute" -> CallService.mutesMe = intent.getBooleanExtra("on", true)
            "keep" -> baruch.recordings.keepsNext = true
            "stop" -> CallService.stop(context)
            "shots" -> baruch.choices.hidesFromSharing = intent.getBooleanExtra("hide", false)
            "models" -> context.app.models.fetch()
        }
        // Counts only: never what was said.
        Log.i(Helper.TAG, "State: muted ${CallService.mutesMe}, ${baruch.listening}, call ${baruch.live?.state} in ${baruch.live?.appName}, ${baruch.lines.size} lines, ${baruch.calls.size} saved, models ${context.app.models.isReady} ${context.app.models.progress}")
    }
}
