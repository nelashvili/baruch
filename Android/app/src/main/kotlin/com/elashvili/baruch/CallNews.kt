package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import kotlin.concurrent.thread

/** The helper's news that a call began or ended. Only adb's shell, which the helper runs as, may send it. */
class CallNews : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val notes = context.getSystemService(NotificationManager::class.java)
        if (!intent.getBooleanExtra("isOn", false)) return notes.cancel(NOTE)
        val baruch = context.app.baruch
        if (!baruch.choices.asksWhenCallBegins || !context.app.models.isReady || !baruch.listening.canStart) return
        notes.createNotificationChannel(NotificationChannel(CHANNEL, "When a call begins", NotificationManager.IMPORTANCE_HIGH).apply { setSound(null, null); enableVibration(false) })
        val start = PendingIntent.getForegroundService(context, 0, CallService.intent(context), PendingIntent.FLAG_IMMUTABLE)
        notes.notify(NOTE, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle(if (baruch.choices.isPrivate) "Take private notes?" else "Take notes?")
            .setContentText(if (baruch.choices.isPrivate) "Private: nothing said leaves this phone. Tap, and Baruch listens to this call." else "Tap, and Baruch listens to this call.")
            .setContentIntent(start).setAutoCancel(true).setTimeoutAfter(120_000).setCategory(Notification.CATEGORY_CALL)
            .addAction(Notification.Action.Builder(null, "Take notes", start).build()).build())
    }

    companion object { const val NOTE = 13; private const val CHANNEL = "call-begins" }
}

/** After a restart or an update, the helper has to be started again, which takes Wi-Fi. This waits for it quietly. */
class AfterRestart : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        context.getSystemService(JobScheduler::class.java).schedule(JobInfo.Builder(1, ComponentName(context, HelperJob::class.java))
            .setRequiredNetwork(NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()).setPersisted(true).build())
        // Read by its name, so that Baruch isn't made at every restart of the phone.
        if (context.getSharedPreferences("choices", Context.MODE_PRIVATE).getString("fetchesModels", "") != "") context.app.models.goOn()
    }

    class HelperJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            thread {
                val result = app.helper.ensureRunning()
                Log.i(Helper.TAG, "Helper after a restart: ${result.state} ${result.detail}")
                if (result.state == Helper.State.NEEDS_PAIRING) Helper.tellToPair(this@HelperJob)
                jobFinished(params, result.state == Helper.State.FAILED || result.state == Helper.State.NEEDS_WIFI)
            }
            return true
        }
        override fun onStopJob(params: JobParameters) = true
    }
}

/** Android forgets a connection that isn't used for a week. This uses it every few days. */
class KeepPaired : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread {
            if (app.helper.renew().state == Helper.State.NEEDS_PAIRING) Helper.tellToPair(this)
            jobFinished(params, false)
        }
        return true
    }
    override fun onStopJob(params: JobParameters) = true

    companion object {
        private const val JOB = 3
        fun schedule(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (jobs.getPendingJob(JOB) == null) jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, KeepPaired::class.java)).setPeriodic(2 * 86_400_000L)
                .setRequiredNetwork(NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()).setPersisted(true).build())
        }
    }
}

/** The Quick Settings tile: starts listening, or stops. */
class CallTile : TileService() {
    override fun onStartListening() {
        val isOn = !app.baruch.listening.canStart
        qsTile?.apply { state = if (isOn) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE; subtitle = if (isOn) (if (app.baruch.live?.isPrivate == true) "Listening, private" else "Listening") else if (app.baruch.choices.isPrivate) "Private notes" else "Take notes"; updateTile() }
    }
    override fun onClick() {
        val isOn = !app.baruch.listening.canStart
        if (isOn) CallService.stop(this) else CallService.start(this)
        qsTile?.apply { state = if (isOn) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE; updateTile() }
    }
}
