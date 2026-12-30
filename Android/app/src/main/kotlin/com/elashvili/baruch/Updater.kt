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
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.FutureTask
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/** A version of Baruch published on GitHub. */
data class Release(val version: String, val url: String, val sha256: String) {
    companion object {
        const val FEED = "https://api.github.com/repos/nelashvili/baruch/releases?per_page=100"
        private val NAME = Regex("""Baruch-(\d+(?:\.\d+){1,2})-update\.apk""")
        private val DIGEST = Regex("sha256:([0-9a-f]{64})")

        /** The highest version above `current` that has an update for Android. The Mac's releases are in the same list. */
        fun newest(json: String, current: String): Release? {
            val all = JSONArray(json)
            return List(all.length(), all::getJSONObject).filter { !it.getBoolean("draft") && !it.getBoolean("prerelease") }
                .flatMap { it.list("assets") { asset -> asset } }
                .mapNotNull { asset ->
                    val version = NAME.matchEntire(asset.getString("name"))?.groupValues?.get(1)
                    val sha256 = asset.text("digest")?.let(DIGEST::matchEntire)?.groupValues?.get(1)
                    if (version == null || sha256 == null || compare(version, current) <= 0) null else Release(version, asset.getString("browser_download_url"), sha256)
                }.maxWithOrNull { a, b -> compare(a.version, b.version) }
        }

        /** By number: 0.10 is above 0.9, and 0.3 is 0.3.0. */
        fun compare(a: String, b: String): Int {
            fun parts(version: String) = version.split('.').map { it.toIntOrNull() ?: 0 }.let { it + List(maxOf(0, 3 - it.size)) { 0 } }
            return parts(a).zip(parts(b)).map { (x, y) -> x.compareTo(y) }.firstOrNull { it != 0 } ?: 0
        }
    }
}

/**
 * Keeps Baruch up to date with its releases on GitHub: looks at every start and once a day, and installs when nobody is using
 * it, because installing closes the app.
 */
class Updater(private val context: Context) {
    sealed interface State {
        data object Idle : State
        data object Checking : State
        data object Downloading : State
        data object UpToDate : State
        data class Ready(val version: String) : State
        data object Installing : State
        data class Failed(val why: String) : State
    }

    var state by mutableStateOf<State>(State.Idle); private set
    private val main = Handler(Looper.getMainLooper())
    private val packages = context.packageManager
    private val installed = packages.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
    private val file = File(context.cacheDir, "update.apk")
    /** The version in `file`, once it is checked. */
    @Volatile private var ready: String? = null
    private val isInstalling = AtomicBoolean()

    /** Not a build made here: its version is low, and its key another. */
    val isPublished = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0
    /** The user allows this once, in Android's settings. */
    val isAllowed get() = packages.canRequestPackageInstalls()
    fun askToAllow() = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))

    private fun show(new: State) = main.post { state = new }

    // MARK: Getting it

    /** At a start. On mobile data the daily look, which waits for Wi-Fi, does it. */
    fun begin() {
        if (!isPublished) return
        UpdateJob.scheduleDaily(context, context.app.baruch.choices.updatesAutomatically)
        if (context.app.baruch.choices.updatesAutomatically && !context.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered) thread { check() }
    }

    /** Waits. True when an update is ready. */
    @Synchronized fun check(): Boolean {
        if (!isPublished || isInstalling.get()) return false
        if (ready == null) show(State.Checking)
        try {
            val release = Release.newest(open(Release.FEED) { it.readBytes().decodeToString() }, installed.versionName ?: "0")
            if (release == null) { ready = null; file.delete(); show(State.UpToDate); return false }
            if (ready != release.version || !file.exists()) {
                if (!file.exists() || sha256(file) != release.sha256) {
                    if (ready == null) show(State.Downloading)
                    // Beside the one that may be ready, which stays if this fails.
                    val part = File(context.cacheDir, "update.part")
                    Usage.tell(UsageEvent.UPDATE, UsageKey.STEP to UsageValue.name(UsageStep.FOUND))
                    val downloadUri = runCatching { java.net.URI(release.url).normalize() }.getOrNull()
                    if (downloadUri == null || downloadUri.scheme != "https" || downloadUri.host != "github.com" ||
                        downloadUri.port != -1 || downloadUri.userInfo != null ||
                        downloadUri.path?.startsWith("/nelashvili/baruch/releases/download/") != true) {
                        throw Failed("The update isn't from Baruch's GitHub releases.", UsageCode.NOT_GENUINE)
                    }
                    try {
                        open(release.url) { from -> part.outputStream().use { from.copyTo(it) } }
                        if (sha256(part) != release.sha256) throw Failed("The update arrived damaged.", UsageCode.DAMAGED)
                        ready = null
                        if (!part.renameTo(file)) throw Failed("The update couldn't be saved.", UsageCode.NOT_SAVED)
                    } finally { part.delete() }
                }
                val new = packages.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNING_CERTIFICATES)
                refusal(new, release.version)?.let { ready = null; file.delete(); throw it }
                ready = release.version
            }
        } catch (e: Exception) {
            Log.w(Helper.TAG, "Looking for an update failed", e)
            Usage.problem(UsageArea.UPDATE, (e as? Failed)?.code ?: if (e is java.io.IOException && e.cause !is android.system.ErrnoException) UsageCode.NO_CONNECTION else UsageCode.OTHER)
            if (ready == null) show(State.Failed((e as? Failed)?.message ?: "GitHub couldn't be reached."))
        }
        ready?.let { show(State.Ready(it)) }
        return ready != null
    }

    // A `Failed` is said to the user as it is. Other errors are the connection's, in words for programmers.

    /** Android checks the key again when it installs. */
    private fun refusal(new: PackageInfo?, version: String): Failed? = when {
        new == null || new.packageName != context.packageName -> Failed("The update arrived damaged.", UsageCode.DAMAGED)
        new.signingInfo?.apkContentsSigners?.toSet() != installed.signingInfo?.apkContentsSigners?.toSet() -> Failed("The update isn't signed by Baruch's developer, so it wasn't installed.", UsageCode.NOT_GENUINE)
        new.versionName != version || new.longVersionCode <= installed.longVersionCode -> Failed("The update isn't the version it says it is.", UsageCode.WRONG_VERSION)
        else -> null
    }

    private fun <T> open(url: String, read: (java.io.InputStream) -> T): T {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.setRequestProperty("User-Agent", "Baruch")  // By default Android tells which phone it is.
        connection.connectTimeout = 15_000; connection.readTimeout = 30_000
        try {
            if (connection.responseCode != 200) throw Failed("GitHub answered ${connection.responseCode}.", UsageCode.SERVER_REFUSED)
            return connection.inputStream.use(read)
        } finally { connection.disconnect() }
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { from -> val buffer = ByteArray(1 shl 17); while (true) { val count = from.read(buffer); if (count < 0) break; digest.update(buffer, 0, count) } }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    // MARK: Installing it

    private fun obstacle(): String? = context.app.let { app ->
        obstacle(app.baruch.isWorking || app.baruch.listening.state != Baruch.Listening.State.OFF, app.models.progress.isRunning, app.helper.hasWifi())
    }

    /** When the user has left Baruch, and nothing would be lost. On the main thread. */
    private fun mayInstallQuietly(): Boolean {
        val baruch = context.app.baruch
        return obstacle() == null && mayInstallQuietly(isAutomatic = baruch.choices.updatesAutomatically && isAllowed, isInFront = baruch.isInFront, hasDraft = baruch.hasDraft,
            isUnsaved = baruch.unsaved.isNotEmpty(), isOnCall = context.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL, wasAsked = baruch.choices.askedAboutUpdate == ready)
    }

    /** The user wants the update, but it would lose a call that can't be saved. */
    var asksAboutLoss by mutableStateOf(false)

    /** For the button. On the main thread. A call that isn't saved is tried once more, and then it is up to the user. */
    fun installNow() {
        val baruch = context.app.baruch
        if (obstacle() != null || baruch.unsaved.isEmpty()) return installAnyway()
        baruch.saveAgain()
        // How that went is in the news a moment later.
        main.postDelayed({ if (baruch.unsaved.isEmpty()) installAnyway() else asksAboutLoss = true }, 500)
    }
    fun installAnyway() { asksAboutLoss = false; obstacle()?.let { context.app.baruch.notice = it } ?: thread { install { obstacle() == null } } }
    /** Waits. */
    fun installQuietly() { if (onMain(::mayInstallQuietly)) install(::mayInstallQuietly) }

    private fun <T> onMain(work: () -> T): T = FutureTask(work).also(main::post).get()

    /** Android ends Baruch when it's done. `isStillFine` is asked on the main thread, right before that can't be stopped anymore. */
    private fun install(isStillFine: () -> Boolean) {
        val version = ready ?: return
        if (!isInstalling.compareAndSet(false, true)) return
        show(State.Installing)
        val installer = packages.packageInstaller; val choices = context.app.baruch.choices
        try {
            onMain { choices.updateSession = -1 }  // What Android says about earlier ones doesn't count anymore.
            installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
            val id = installer.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(context.packageName)
                setSize(file.length())
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            })
            installer.openSession(id).use { session ->
                session.openWrite("baruch", 0, file.length()).use { into -> file.inputStream().use { it.copyTo(into) }; session.fsync(into) }
                val result = Intent(context, Result::class.java).putExtra(VERSION, version)
                val isCommitted = onMain {
                    isStillFine().also {
                        // Android adds the result to it.
                        if (it) { choices.updateSession = id; session.commit(PendingIntent.getBroadcast(context, id, result, PendingIntent.FLAG_MUTABLE).intentSender) }
                    }
                }
                if (!isCommitted) { session.abandon(); done(State.Ready(version)) }
            }
        } catch (e: Exception) {
            Log.w(Helper.TAG, "The update couldn't be installed", e)
            Usage.problem(UsageArea.UPDATE, UsageCode.NOT_REPLACED)
            done(State.Failed("The update couldn't be installed."))
        }
    }

    private fun done(new: State) { isInstalling.set(false); show(new) }

    class Result : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val updater = context.app.updater; val baruch = context.app.baruch; val version = intent.getStringExtra(VERSION) ?: return
            if (intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != baruch.choices.updateSession) return
            when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_SUCCESS -> {}
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    updater.done(State.Ready(version))  // The user may never answer.
                    baruch.choices.askedAboutUpdate = version
                    val ask = intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) ?: return
                    if (baruch.isInFront) context.startActivity(ask) else tell(context, ask)
                }
                PackageInstaller.STATUS_FAILURE_ABORTED -> updater.done(State.Ready(version))  // The user said no.
                else -> {
                    Log.w(Helper.TAG, "The update wasn't installed: $status ${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)}")
                    Usage.problem(UsageArea.UPDATE, UsageCode.NOT_REPLACED)
                    updater.done(State.Failed("The update couldn't be installed."))
                }
            }
        }

        private fun tell(context: Context, ask: Intent) {
            val notes = context.getSystemService(NotificationManager::class.java)
            notes.createNotificationChannel(NotificationChannel(CHANNEL, "Updates", NotificationManager.IMPORTANCE_LOW))
            notes.notify(NOTE, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle("A new version of Baruch is ready").setContentText("Tap to install it.")
                .setAutoCancel(true).setContentIntent(PendingIntent.getActivity(context, 0, ask, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)).build())
        }
    }

    /** Once a day, and a minute after the user leaves Baruch with an update ready. */
    class UpdateJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            if (!app.baruch.choices.updatesAutomatically) return false
            thread { if (app.updater.check()) app.updater.installQuietly(); jobFinished(params, false) }
            return true
        }
        override fun onStopJob(params: JobParameters) = false

        companion object {
            private const val DAILY = 5; private const val SOON = 6
            private fun job(context: Context, id: Int) = JobInfo.Builder(id, ComponentName(context, UpdateJob::class.java))
                .setRequiredNetwork(NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED).build())

            fun scheduleDaily(context: Context, isOn: Boolean) {
                val jobs = context.getSystemService(JobScheduler::class.java)
                if (!isOn) jobs.cancel(DAILY)
                else if (jobs.getPendingJob(DAILY) == null) jobs.schedule(job(context, DAILY).setPeriodic(86_400_000L).setPersisted(true).build())
            }
            fun scheduleSoon(context: Context) { context.getSystemService(JobScheduler::class.java).schedule(job(context, SOON).setMinimumLatency(60_000).build()) }
            fun cancelSoon(context: Context) = context.getSystemService(JobScheduler::class.java).cancel(SOON)
        }
    }

    /** The user left Baruch, or came back. */
    fun left() { if (state is State.Ready && context.app.baruch.choices.updatesAutomatically && isAllowed) UpdateJob.scheduleSoon(context) }
    fun cameBack() = UpdateJob.cancelSoon(context)

    companion object {
        private const val CHANNEL = "updates"; private const val NOTE = 15; private const val VERSION = "version"

        /** Why it can't be installed now, or null. After an update, Baruch can only hear calls again once there is Wi-Fi. */
        fun obstacle(isWorking: Boolean, isFetchingModels: Boolean, hasWifi: Boolean): String? = when {
            isWorking -> "Baruch updates once this call and its notes are done."
            isFetchingModels -> "Baruch updates once the speech models are here."
            !hasWifi -> "Connect to Wi-Fi to update. Baruch needs it to hear calls again afterwards."
            else -> null
        }

        /** `isOnCall` is a call Baruch isn't in: the user may be about to ask for notes. `isUnsaved` is one that is only in memory. */
        fun mayInstallQuietly(isAutomatic: Boolean, isInFront: Boolean, hasDraft: Boolean, isUnsaved: Boolean, isOnCall: Boolean, wasAsked: Boolean) =
            isAutomatic && !isInFront && !hasDraft && !isUnsaved && !isOnCall && !wasAsked
    }
}
