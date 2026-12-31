package com.elashvili.baruch

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/**
 * Keeps what `Usage` tells on this phone, and sends it to PostHog about once a day, never during a call. The events can't hold
 * anything that was said or written: see `UsageValue`. The same as UsageLog.swift on the Mac: change both.
 *
 * Everything is in `file`, also the random ID, so turning it off is deleting that file. Before the user said whether they share,
 * it isn't touched: an earlier version may have left something in it. `post` sends one batch and gives the server's status, or
 * null when it wasn't reached.
 */
class UsageLog(private val file: File, private val common: JSONObject, isOn: Boolean, private val now: () -> Long = System::currentTimeMillis, private val post: (ByteArray) -> Int?) {
    private var saved: JSONObject? = null
    private var nextTry = 0L

    /** Known also while it is off, in case it is turned on during a call. */
    private var isInCall = false

    init { if (isOn) saved = read() ?: anew() }

    private fun read() = runCatching { JSONObject(file.readText()).also(::check) }.getOrNull()

    /** Throws for a damaged file, which would otherwise fail at every try to send it. */
    private fun check(saved: JSONObject) {
        saved.getString("id"); saved.getLong("sentAt")
        val events = saved.getJSONArray("events")
        for (i in 0 until events.length()) events.getJSONObject(i).run { getString("uuid"); getString("event"); getJSONObject("properties") }
    }

    /** The first batch goes after an hour, so those who try Baruch only once count too. */
    private fun anew() = JSONObject().put("id", UUID.randomUUID().toString()).put("sentAt", now() + HOUR - DAY).put("startedAt", now()).put("events", JSONArray())

    @get:Synchronized val waiting get() = saved?.getJSONArray("events")?.length() ?: 0

    @Synchronized fun turn(isOn: Boolean) {
        if (isOn && saved != null) return
        // What an earlier version left goes too, now that the user said yes.
        saved = if (isOn) (read() ?: anew()).put("startedAt", now()).put("isInCall", isInCall) else null
        save()
    }

    /** An end of the app that Android recorded. `isBad` is whether it is one however it was used. */
    class End(val at: Long, val reason: UsageEnd, val isBad: Boolean)

    /** Once each time the app runs, with how it ended before, newest first. Android tells that without what went wrong. */
    @Synchronized fun begin(ends: List<End>) {
        val saved = saved ?: return
        val since = saved.optLong("startedAt"); val wasInCall = saved.optBoolean("isInCall")
        for ((i, end) in ends.filter { it.at > since }.withIndex()) {
            val duringCall = wasInCall && i == 0
            if (end.isBad || duringCall) add(UsageEvent.ENDED_BADLY.told, mapOf(UsageKey.REASON.told to UsageValue.name(end.reason), UsageKey.DURING_CALL.told to UsageValue.flag(duringCall)))
        }
        val version = common.getString("app_version"); val last = saved.optString("version")
        if (last.isNotEmpty() && last != version) add(UsageEvent.UPDATE.told, mapOf(UsageKey.STEP.told to UsageValue.name(UsageStep.INSTALLED)))
        saved.put("version", version).put("startedAt", now()).put("isInCall", false)
        save()
    }

    @Synchronized fun add(name: String, values: Map<String, UsageValue>) {
        if (name == "call_started") isInCall = true
        if (name == "call_ended") isInCall = false
        val saved = saved ?: return
        if (name == "call_started" || name == "call_ended") saved.put("isInCall", isInCall)
        val properties = JSONObject(common.toString())
        for ((key, value) in values) properties.put(key, value.plain)
        // No profile of a person, and no looking up where the IP address is.
        properties.put("\$process_person_profile", false).put("\$geoip_disable", true)
        val events = saved.getJSONArray("events")
        events.put(JSONObject().put("uuid", UUID.randomUUID().toString()).put("event", name).put("timestamp", day(now())).put("properties", properties))
        while (events.length() > MOST) events.remove(0)
        save()
    }

    /** Waits. */
    fun sendIfDue() {
        val (body, count, id) = synchronized(this) {
            val saved = saved ?: return
            val events = saved.getJSONArray("events"); val since = now() - saved.getLong("sentAt")
            // A clock that was wrong must not keep it from ever being due.
            if (events.length() == 0 || now() in nextTry - HOUR until nextTry || since in 0 until DAY) return
            val batch = JSONArray(events.toString())
            for (i in 0 until batch.length()) batch.getJSONObject(i).put("distinct_id", saved.getString("id"))
            Triple(JSONObject().put("api_key", KEY).put("batch", batch).toString().toByteArray(), List(events.length()) { events.getJSONObject(it).getString("uuid") }.toSet(), saved.getString("id"))
        }
        val status = post(body)
        synchronized(this) {
            // One that is refused would be refused again, and nothing after it would get through.
            if (status == null || (status !in 200..299 && status !in 400..499) || status == 408 || status == 429) { nextTry = now() + HOUR; return }
            val saved = saved ?: return
            if (saved.getString("id") != id) return  // Turned off and on meanwhile. The first batch of the new ID goes after an hour.
            val events = saved.getJSONArray("events")
            saved.put("events", JSONArray(List(events.length(), events::getJSONObject).filter { it.getString("uuid") !in count })).put("sentAt", now())
            save()
        }
    }

    private fun save() {
        val saved = saved ?: run { file.delete(); return }
        runCatching {
            val part = File(file.path + ".part")
            part.writeText(saved.toString())
            part.renameTo(file)
        }
    }

    /** Every few hours it looks whether a day has passed. */
    class SendJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            if (!isActive(this) || app.baruch.isWorking) return false
            thread { app.usage.sendIfDue(); jobFinished(params, false) }
            return true
        }
        override fun onStopJob(params: JobParameters) = false
    }

    companion object {
        /** Lets the project take in events, and nothing else. It is meant to be public. */
        private const val KEY = "phc_ui8UqEy9wmRv3CW28zheBda95txc5ry2o2x2af68fFqw"
        private const val SERVER = "https://eu.i.posthog.com/batch/"
        const val HOUR = 3_600_000L; const val DAY = 24 * HOUR
        const val MOST = 500
        private const val JOB = 7

        /** Not in a build made here. Then nothing is kept or sent, and there is no question and no switch. */
        fun isActive(context: Context) = published ?: isPublished(context).also { published = it }
        @Volatile private var published: Boolean? = null
        /** A copy with another ID or key isn't the published app, even when it can't be debugged. */
        private fun isPublished(context: Context): Boolean {
            if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 || context.packageName != "com.elashvili.baruch") return false
            val signer = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo?.apkContentsSigners?.singleOrNull() ?: return false
            return isBaruchs(MessageDigest.getInstance("SHA-256").digest(signer.toByteArray()).joinToString("") { "%02x".format(it) })
        }
        /** Enough of the certificate's SHA-256 to know it by. CLAUDE.md has it too. */
        fun isBaruchs(certificate: String) = certificate.length == 64 && certificate.startsWith("8ff70f55") && certificate.endsWith("f448a5")

        fun of(context: Context) = UsageLog(File(context.filesDir, "usage.json"), aboutThisPhone(context),
            isActive(context) && isShared(context.getSharedPreferences("choices", Context.MODE_PRIVATE))) { send(SERVER, it) }

        /** Only once the user said so. */
        fun isShared(choices: SharedPreferences) = choices.getBoolean("sharesUsage", false)

        /** One thread, so that events stay in order and nobody waits for the disk. */
        private val worker = Executors.newSingleThreadExecutor()

        fun begin(context: Context) {
            if (!isActive(context)) return
            worker.execute { runCatching { context.app.usage.begin(ends(context)) }.onFailure { Log.w(Helper.TAG, "Usage", it) } }
            Usage.report = { name, values -> worker.execute { context.app.usage.add(name, values) } }
            schedule(context, isShared(context.getSharedPreferences("choices", Context.MODE_PRIVATE)))
        }

        fun turn(context: Context, isOn: Boolean) { worker.execute { context.app.usage.turn(isOn) }; schedule(context, isOn) }

        private fun schedule(context: Context, isOn: Boolean) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (!isOn) jobs.cancel(JOB)
            else if (jobs.getPendingJob(JOB) == null) jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, SendJob::class.java))
                .setPeriodic(3 * HOUR).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).build())
        }

        fun send(server: String, body: ByteArray): Int? = runCatching {
            val connection = URL(server).openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "POST"; connection.doOutput = true; connection.instanceFollowRedirects = false
                connection.connectTimeout = 15_000; connection.readTimeout = 30_000
                connection.setRequestProperty("Content-Type", "application/json")
                connection.setRequestProperty("User-Agent", "Baruch")  // By default Android tells which phone it is.
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { it.write(body) }
                connection.responseCode
            } finally { connection.disconnect() }
        }.getOrNull()

        private fun ends(context: Context) = context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(context.packageName, 0, 5).mapNotNull { exit ->
            when (exit.reason) {
                ApplicationExitInfo.REASON_CRASH -> End(exit.timestamp, UsageEnd.CRASH, true)
                ApplicationExitInfo.REASON_CRASH_NATIVE -> End(exit.timestamp, UsageEnd.NATIVE_CRASH, true)
                ApplicationExitInfo.REASON_ANR -> End(exit.timestamp, UsageEnd.NOT_RESPONDING, true)
                // The user did it.
                ApplicationExitInfo.REASON_USER_REQUESTED, ApplicationExitInfo.REASON_USER_STOPPED -> null
                // Android often ends an app that isn't used. During a call it shouldn't.
                ApplicationExitInfo.REASON_LOW_MEMORY -> End(exit.timestamp, UsageEnd.LOW_MEMORY, false)
                else -> End(exit.timestamp, UsageEnd.OTHER, false)
            }
        }

        /** The same for very many phones, so it doesn't tell one from another. */
        private fun aboutThisPhone(context: Context) = JSONObject().put("app_version", context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0")
            .put("platform", "android").put("android", Build.VERSION.SDK_INT).put("phone_maker", maker(Build.MANUFACTURER))

        /** Only the date: the times of someone's calls could be matched with a calendar. */
        fun day(time: Long) = Instant.ofEpochMilli(time).truncatedTo(ChronoUnit.DAYS).toString()
        fun maker(name: String) = name.lowercase().takeIf { it in setOf("google", "samsung", "xiaomi", "oneplus", "motorola") } ?: "other"
    }
}

/** How the app ended, when it shouldn't have. */
enum class UsageEnd : UsageName { CRASH, NATIVE_CRASH, NOT_RESPONDING, LOW_MEMORY, OTHER }
