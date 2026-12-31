package com.elashvili.baruch

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import kotlin.concurrent.thread

/** The model for private notes on this phone, and what LocalWork needs from Android. Use it on the main thread. */
class LocalPhone(private val context: Context, private val baruch: Baruch) : LocalWork.Here {
    private val main = Handler(Looper.getMainLooper())
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private val tries = LocalTries(context.getSharedPreferences("local-model", Context.MODE_PRIVATE), endedByIt = ::endedByIt)
    private val model get() = context.app.models.forNotes
    private val cache = File(context.cacheDir, "local-model")
    /** The debug app has a stand-in for the model. */
    internal var open: () -> LocalModel = { TriedModel(tries) { place -> Gemma(model.file, cache, onGpu = place == LocalTries.Place.GPU) } }
    internal var standsIn = false

    override val notes = LocalNotes { open() }
    val hasMemory = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }.advertisedMem >= LocalRules.LEAST_MEMORY
    /** For the screens to notice. What counts is `tries`. */
    private var changes by mutableStateOf(0)

    override fun wait(waitsForCharging: Boolean): LocalWait {
        changes
        return if (standsIn && !notes.isStuck) LocalWait.TIME else LocalRules.wait(hasMemory, tries.place != null, model.isThere, baruch.choices.wantsNotesModel, waitsForCharging, notes.isStuck)
    }
    override var secondsForPart get() = baruch.choices.secondsForPart; set(value) { baruch.choices.secondsForPart = value }
    override val isCharging get() = (context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    override val isAsking get() = notes.isAsking
    override fun stay() = CallService.write(context)
    override fun after(milliseconds: Long, what: Runnable) { main.postDelayed(what, milliseconds) }
    override fun not(what: Runnable) = main.removeCallbacks(what)

    /** Android tells how the app ended before. The user or an update can have done it, and then the model had no part in it. */
    private fun endedByIt(): Boolean {
        val last = context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(context.packageName, 0, 1).firstOrNull() ?: return true
        return last.reason in setOf(ApplicationExitInfo.REASON_CRASH_NATIVE, ApplicationExitInfo.REASON_CRASH, ApplicationExitInfo.REASON_ANR, ApplicationExitInfo.REASON_LOW_MEMORY,
            ApplicationExitInfo.REASON_SIGNALED, ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE, ApplicationExitInfo.REASON_UNKNOWN)
    }

    /** The user wants the model, or once more after it failed. */
    fun getModel(alsoOnMobileData: Boolean = false) {
        baruch.choices.wantsNotesModel = true
        tries.forget(); changes++
        if (!model.isThere) model.fetch(alsoOnMobileData)
        baruch.local.look()
    }
    /** With what it wrote beside itself to load faster. */
    fun space() = model.size + cache.walk().filter { it.isFile }.sumOf { it.length() }
    fun deleteModel() {
        baruch.choices.wantsNotesModel = false; baruch.choices.secondsForPart = 0
        tries.forget(); changes++
        notes.closeNow()
        model.delete()
        thread { cache.deleteRecursively() }
        baruch.local.look()
    }

    /**
     * Android's limits, from its documentation: a job runs for about 10 minutes, and longer only when the phone has nothing else to do. In a day it is
     * between 10 minutes for an app that is rarely used and 20 in each hour for one in use, and without a limit on the charger. A job can't begin the
     * notification with which there is no such limit. So the notes of a long call can take a few jobs, and the shared code keeps the parts that are done.
     */
    override fun plan(job: LocalWork.Job) {
        fun ask(id: Int, wait: Long) = jobs.schedule(JobInfo.Builder(id, ComponentName(context, WriteJob::class.java)).setPersisted(true).setRequiresCharging(id == ON_CHARGER).setMinimumLatency(wait)
            // After each that wasn't enough: 15 minutes, 30, 60 and so on, up to Android's 5 hours.
            .setBackoffCriteria(PAUSE, JobInfo.BACKOFF_POLICY_EXPONENTIAL).build())
        if (job != LocalWork.Job.CHARGING && jobs.getPendingJob(ON_CHARGER) != null) jobs.cancel(ON_CHARGER)
        if (job != LocalWork.Job.LATER && jobs.getPendingJob(WRITE) != null) jobs.cancel(WRITE)
        when (job) {
            LocalWork.Job.NONE -> {}
            // One that is there keeps its pause.
            LocalWork.Job.LATER -> if (jobs.getPendingJob(WRITE) == null) ask(WRITE, PAUSE)
            LocalWork.Job.SOON -> ask(WRITE, 0)
            LocalWork.Job.CHARGING -> if (jobs.getPendingJob(ON_CHARGER) == null) ask(ON_CHARGER, 0)
        }
    }

    /** Writes the notes that wait when nobody has Baruch open: once the phone is charging, or a while after Android ended the app halfway. */
    class WriteJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            Log.i(Helper.TAG, "Time for the notes of private calls")
            if (params.jobId == ON_CHARGER) { app.baruch.local.isOnCharger(); return false }
            app.baruch.local.jobBegins { again -> jobFinished(params, again) }
            return true
        }
        override fun onStopJob(params: JobParameters) = params.jobId == WRITE && app.baruch.local.jobStops()
    }

    private companion object { const val WRITE = 10; const val ON_CHARGER = 18; const val PAUSE = 15 * 60_000L }
}
