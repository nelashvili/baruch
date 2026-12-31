package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlin.concurrent.thread

/**
 * What to fetch and what is needed of it. `needed` is whether a call should wait for Hebrew; `wanted` is whether it is fetched beside the rest.
 * `wantsNotes` is whether the user said yes to the model for private notes, which nothing ever waits for.
 */
class ModelNeeds(private val have: Set<String>, private val needed: Boolean, private val wanted: Boolean, private val wantsNotes: Boolean = false) {
    /** One that is there stays in use, whoever asked for it. */
    val hasHebrew get() = HEBREW in have
    fun isMissing(name: String) = name !in have && when (name) { HEBREW -> needed || wanted; NOTES -> wantsNotes; else -> true }
    fun isReady(all: List<String>) = all.none { it !in have && it != NOTES && (it != HEBREW || needed) }
    companion object {
        const val HEBREW = "hebrew.bin"
        const val NOTES = "notes.litertlm"
        /** Only setting up waits for it. A phone that already worked goes on without it, whatever is picked for the notes or added as a keyboard. */
        fun needsHebrew(isPicked: Boolean, isLikely: Boolean, wasReady: Boolean) = (isPicked || isLikely) && !wasReady
    }
}

/** What goes wrong with a download, and what comes after it. */
object Fetching {
    /** Not only being offline: a connection that breaks in the middle of an encrypted answer is an SSLException or an end that came too soon. */
    fun isOffline(e: Exception) = e is java.net.UnknownHostException || e is java.net.SocketException || e is java.net.SocketTimeoutException
        || e is javax.net.ssl.SSLException || e is java.net.ProtocolException || e is java.io.EOFException || e.cause is java.io.EOFException
    /** Android tries again later. A full phone or a file that isn't there any more waits for the user. */
    fun mayPass(e: Exception) = isOffline(e) || (e as? Failed)?.mayPass == true
    fun refused(status: Int) = Failed("The server answered $status.", UsageCode.SERVER_REFUSED, mayPass = status >= 500 || status == 408 || status == 429)
    /** `asked` is Choices.fetchesModels. Only once each time Baruch runs, or what can't work would be tried whenever it comes to the front. */
    fun goesOn(asked: String, wasTried: Boolean, isWorking: Boolean) = asked.isNotEmpty() && !wasTried && !isWorking
}

/** The speech models, and the one for private notes: fetched once from where they are published, checked, and kept in the app's own storage. */
class Models(private val context: Context, private val picksHebrew: () -> Boolean, private val wasReady: () -> Boolean, private val asksForHebrew: () -> Boolean, private val wantsNotes: () -> Boolean) {
    /** `shrunk` is its size after it is made smaller on the phone, or null if it stays as it is. */
    private class Part(val name: String, val url: String, val size: Long, val sha256: String, val shrunk: Long? = null) {
        val shrinks get() = shrunk != null
    }

    /** `share` is how much is done, from 0 to 1. */
    data class Progress(val isRunning: Boolean = false, val share: Float = 0f, val isShrinking: Boolean = false, val problem: String? = null)

    val folder = File(context.filesDir, "models")
    var progress by mutableStateOf(Progress()); private set
    /** Looked at again whenever Baruch comes to the front: a keyboard can be added any time. */
    private var isHebrewLikely by mutableStateOf(HebrewUse.isLikely(context))
    fun lookAtKeyboards() { isHebrewLikely = HebrewUse.isLikely(context) }
    private fun needsHebrew() = ModelNeeds.needsHebrew(picksHebrew(), isHebrewLikely, wasReady())
    private fun wantsHebrew() = isHebrewLikely || picksHebrew() || asksForHebrew()
    /** Half of a Hebrew model that nobody wants any more, up to 1.6 GB. */
    fun dropLeftovers() { if (!includesHebrew && !progress.isRunning) for (end in listOf("part", "small")) File(folder, "${ModelNeeds.HEBREW}.$end").delete() }
    private var have by mutableStateOf(there())
    private val needs get() = needs(have)
    private fun needs(have: Set<String>) = ModelNeeds(have, needsHebrew(), wantsHebrew(), wantsNotes())
    /** English, and Hebrew for whoever speaks it. */
    val isReady get() = needs.isReady(PARTS.map { it.name })
    val hasHebrew get() = needs.hasHebrew
    /** Whether Hebrew is there or will be. */
    val includesHebrew get() = hasHebrew || needsHebrew() || wantsHebrew()
    /** Hebrew was asked for and isn't there, nor on its way. Calls don't wait for it. */
    val lacksHebrew get() = isReady && includesHebrew && !hasHebrew && !progress.isRunning
    /** When this download was asked for. */
    @Volatile private var askedAt = 0L
    @Volatile private var isStopped = false
    private val main = Handler(Looper.getMainLooper())
    private val choices get() = context.app.baruch.choices

    private fun there() = PARTS.map { it.name }.filter { File(folder, it).exists() }.toSet()
    private fun missing() = needs(there()).let { needs -> SPEECH.filter { needs.isMissing(it.name) } }
    /** Bytes still to fetch. */
    val left: Long get() = missing().sumOf { it.size - File(folder, "${it.name}.part").length() }

    /** Goes on by itself when the connection comes back, also with the app closed. */
    fun fetch(alsoOnMobileData: Boolean = false) {
        choices.fetchesModels = if (alsoOnMobileData) "any" else "wifi"
        val isScheduled = schedule(byUser = true)
        askedAt = System.currentTimeMillis()
        if (isScheduled) Usage.tell(UsageEvent.MODELS_DOWNLOAD, UsageKey.STEP to UsageValue.name(UsageStep.STARTED), UsageKey.HEBREW_MODEL to UsageValue.flag(missing().any { it.shrinks }))
        else Usage.problem(UsageArea.MODELS, UsageCode.NOT_STARTED, goesOn = false)
        show(if (isScheduled) Progress(isRunning = true, share = share()) else Progress(share = share(), problem = "The download couldn't start."))
    }

    /** Android takes one by the user only while Baruch is in front, and forgets it when the phone restarts. Another may be ended after ten minutes, and then goes on. */
    private fun schedule(byUser: Boolean): Boolean {
        val network = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).apply { if (choices.fetchesModels != "any") addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) }
        val job = JobInfo.Builder(JOB, ComponentName(context, FetchJob::class.java)).setRequiredNetwork(network.build())
        // With its size, one that isn't by the user would never begin where it takes longer than those ten minutes.
        if (byUser) job.setUserInitiated(true).setEstimatedNetworkBytes(left, 0) else job.setPersisted(true)
        return context.getSystemService(JobScheduler::class.java).schedule(job.build()) == JobScheduler.RESULT_SUCCESS
    }

    /** After a restart of the phone or of Baruch: goes on with what the user asked for, over the network they chose. */
    fun goOn() {
        if (!Fetching.goesOn(choices.fetchesModels, wasTried = progress != Progress(), context.app.baruch.isWorking)) return
        if (missing().isEmpty()) { choices.fetchesModels = ""; return }
        // One that Android still has only wasn't shown.
        if (context.getSystemService(JobScheduler::class.java).getPendingJob(JOB) != null || schedule(byUser = true) || schedule(byUser = false)) show(Progress(isRunning = true, share = share()))
    }

    /** When they don't load: takes away those that aren't whole, so they are fetched again. True if there were any. */
    fun dropDamaged(): Boolean {
        val damaged = SPEECH.filter { part -> File(folder, part.name).let { it.exists() && it.length() != (part.shrunk ?: part.size) } }
        damaged.forEach { File(folder, it.name).delete() }
        if (damaged.isNotEmpty()) show(Progress())
        return damaged.isNotEmpty()
    }

    private fun share() = 1 - left.toFloat() / SPEECH.filter { !it.shrinks || needsHebrew() || wantsHebrew() }.sumOf { it.size }
    private fun show(new: Progress) = main.post { progress = new; have = there() }
    fun stop() { isStopped = true }

    /** Whether Android should try again later. Waits. */
    @Synchronized fun run(onShare: (Int) -> Unit): Boolean {
        isStopped = false
        try {
            for (part in missing()) {
                val into = File(folder, "${part.name}.part").apply { parentFile!!.mkdirs() }
                checkSpace(part.size * (if (part.shrinks) 2 else 1) - into.length())
                fetch(part, into, { isStopped }) { show(Progress(isRunning = true, share = share())); onShare((share() * 100).toInt()) }
                if (part.shrinks) {
                    show(Progress(isRunning = true, share = share(), isShrinking = true))
                    // Heavy work, and a call needs the phone for itself.
                    while (context.app.baruch.isWorking) { if (isStopped) throw IOException("It was stopped."); Thread.sleep(2_000) }
                    val small = File(folder, "${part.name}.small")
                    // It doesn't notice when the phone is full.
                    if (!Speech.shrink(into, small) || small.length() != part.shrunk) throw Failed("Preparing the Hebrew model failed.", UsageCode.HEBREW_NOT_PREPARED)
                    if (!small.renameTo(File(folder, part.name))) throw Failed("The Hebrew model couldn't be saved.", UsageCode.NOT_SAVED)
                    into.delete()
                } else if (!into.renameTo(File(folder, part.name))) throw Failed("A model couldn't be saved.", UsageCode.NOT_SAVED)
            }
            show(Progress())
            val wasAsked = choices.fetchesModels.isNotEmpty()
            choices.fetchesModels = ""
            if (askedAt > 0) Usage.tell(UsageEvent.MODELS_DOWNLOAD, UsageKey.STEP to UsageValue.name(UsageStep.FINISHED), UsageKey.MINUTES to UsageValue.number(((System.currentTimeMillis() - askedAt) / 60_000).toInt() + 1))
            // Begun before Baruch last started, so nobody knows how long it took.
            else if (wasAsked) Usage.tell(UsageEvent.MODELS_DOWNLOAD, UsageKey.STEP to UsageValue.name(UsageStep.FINISHED))
            return false
        } catch (e: Exception) {
            Log.w(Helper.TAG, "Fetching the speech models stopped", e)
            val mayPass = Fetching.mayPass(e)
            if (!isStopped) Usage.problem(UsageArea.MODELS, code(e), goesOn = mayPass)
            show(Progress(share = share(), problem = why(e)))
            return mayPass
        }
    }

    private fun checkSpace(needed: Long) { if (context.filesDir.usableSpace < needed + 200_000_000) throw Failed("There isn't enough free space on the phone.", UsageCode.NO_SPACE) }
    private fun code(e: Exception) = if (Fetching.isOffline(e)) UsageCode.CONNECTION_LOST else (e as? Failed)?.code ?: UsageCode.OTHER
    private fun why(e: Exception) = if (Fetching.isOffline(e)) OFFLINE else e.message ?: "It stopped."

    private fun fetch(part: Part, into: File, isStopped: () -> Boolean, onMore: () -> Unit) {
        if (into.length() < part.size) {
            val connection = URL(part.url).openConnection() as HttpURLConnection
            connection.connectTimeout = 15_000; connection.readTimeout = 30_000
            if (into.length() > 0) connection.setRequestProperty("Range", "bytes=${into.length()}-")
            try {
                if (connection.responseCode !in 200..299) throw Fetching.refused(connection.responseCode)
                // One that ignores where to go on starts over.
                val goesOn = connection.responseCode == 206
                java.io.FileOutputStream(into, goesOn).use { file ->
                    val buffer = ByteArray(1 shl 17); var shown = 0L
                    connection.inputStream.use { from ->
                        while (true) {
                            if (isStopped()) throw IOException("It was stopped.")
                            val count = from.read(buffer)
                            if (count < 0) break
                            file.write(buffer, 0, count)
                            if (System.nanoTime() - shown > 500_000_000) { shown = System.nanoTime(); onMore() }
                        }
                    }
                }
            } finally { connection.disconnect() }
        }
        if (into.length() < part.size) throw Failed(OFFLINE, UsageCode.CONNECTION_LOST, mayPass = true)
        val digest = MessageDigest.getInstance("SHA-256")
        into.inputStream().use { from -> val buffer = ByteArray(1 shl 17); while (true) { val count = from.read(buffer); if (count < 0) break; digest.update(buffer, 0, count) } }
        if (digest.digest().joinToString("") { "%02x".format(it) } != part.sha256) { into.delete(); throw Failed("A file arrived damaged. Try again.", UsageCode.DAMAGED) }
    }

    class FetchJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, "Speech models", NotificationManager.IMPORTANCE_LOW))
            fun note(share: Int) = Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle("Getting the speech models").setProgress(100, share, false).setOngoing(true).build()
            fun show(share: Int) = setNotification(params, NOTE, note(share), JOB_END_NOTIFICATION_POLICY_REMOVE)
            show(0)
            app.baruch  // It must be made on this thread.
            thread { jobFinished(params, app.models.run(::show)) }
            return true
        }
        override fun onStopJob(params: JobParameters): Boolean {
            app.models.stop()
            if (params.stopReason == JobParameters.STOP_REASON_USER) app.baruch.choices.fetchesModels = ""  // In Android's own list of what runs.
            return true
        }
    }

    // MARK: The model for private notes

    val forNotes = ForNotes()

    /** Fetched by itself and only when the user said yes, so that neither setting up nor a call ever waits for it. */
    inner class ForNotes {
        private val part = PARTS.single { it.name == ModelNeeds.NOTES }
        private val into = File(folder, "${part.name}.part")
        val file = File(folder, part.name)
        val size get() = part.size
        var progress by mutableStateOf(Progress()); private set
        val isThere get() = part.name in have
        /** The user said yes to it, and it isn't there, nor on its way. */
        val isLacking get() = needs.isMissing(part.name) && !progress.isRunning
        val left get() = part.size - into.length()
        @Volatile private var isStopped = false
        /** Called on the main thread when it has come or gone. */
        var onChange: () -> Unit = {}

        private fun share() = into.length().toFloat() / part.size
        private fun show(new: Progress) = main.post { val was = isThere; progress = new; have = there(); if (isThere != was) onChange() }

        /** Goes on by itself when the connection comes back, also with the app closed. */
        fun fetch(alsoOnMobileData: Boolean = false) {
            val network = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).apply { if (!alsoOnMobileData) addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) }
            val result = context.getSystemService(JobScheduler::class.java).schedule(JobInfo.Builder(NOTES_JOB, ComponentName(context, NotesJob::class.java))
                .setUserInitiated(true).setRequiredNetwork(network.build()).setEstimatedNetworkBytes(left, 0).build())
            show(if (result == JobScheduler.RESULT_SUCCESS) Progress(isRunning = true, share = share()) else Progress(share = share(), problem = "The download couldn't start."))
        }

        /** Whether Android should try again later. Waits. */
        @Synchronized fun run(onShare: (Int) -> Unit): Boolean {
            isStopped = false
            try {
                if (!file.exists()) {
                    folder.mkdirs()
                    checkSpace(left + WORKING_SPACE)
                    fetch(part, into, { isStopped }) { show(Progress(isRunning = true, share = share())); onShare((share() * 100).toInt()) }
                    if (isStopped || !wantsNotes()) throw IOException("It was stopped.")
                    if (!into.renameTo(file)) throw Failed("The model couldn't be saved.", UsageCode.NOT_SAVED)
                }
                show(Progress())
                return false
            } catch (e: Exception) {
                Log.w(Helper.TAG, "Fetching the model for notes stopped", e)
                if (!isStopped) Usage.problem(UsageArea.MODELS, code(e), goesOn = true)
                if (!wantsNotes()) into.delete()
                show(if (wantsNotes()) Progress(share = share(), problem = why(e)) else Progress())
                return Fetching.mayPass(e)
            }
        }
        fun stop() { isStopped = true }

        /** Once nobody uses it and the user doesn't want it. */
        fun delete() {
            stop()
            context.getSystemService(JobScheduler::class.java).cancel(NOTES_JOB)
            into.delete(); file.delete()
            show(Progress())
        }
    }

    class NotesJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean {
            getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, "Speech models", NotificationManager.IMPORTANCE_LOW))
            fun show(share: Int) = setNotification(params, NOTES_NOTE, Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle("Getting the model for private notes").setProgress(100, share, false).setOngoing(true).build(), JOB_END_NOTIFICATION_POLICY_REMOVE)
            show(0)
            app.baruch  // It must be made on this thread.
            thread { jobFinished(params, app.models.forNotes.run(::show)) }
            return true
        }
        override fun onStopJob(params: JobParameters): Boolean { app.models.forNotes.stop(); return app.baruch.choices.wantsNotesModel }
    }

    private companion object {
        const val JOB = 2; const val NOTE = 12; const val CHANNEL = "models"
        const val NOTES_JOB = 9; const val NOTES_NOTE = 17
        /** What it writes beside itself when it is first used, 2.2 GB on the processor. */
        const val WORKING_SPACE = 2_300_000_000L
        const val OFFLINE = "The connection was lost."
        const val SHERPA = "https://github.com/k2-fsa/sherpa-onnx/releases/download"
        const val PARAKEET = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/resolve/c71fb9dd741f3f98f5149db796c59affd29341f3"
        val PARTS = listOf(
            Part("silero.onnx", "$SHERPA/asr-models/silero_vad.int8.onnx", 212_860, "c36d490aff5ab924ca6c7aeec4d8f6bd3d22db6fa17611b9c5b17eae58ac3a20"),
            Part("voices.onnx", "$SHERPA/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx", 28_281_139, "e6af4d4c444f3dab01d991bb9b7d5af98eb979e329f6c8880a19d5553561ed25"),
            Part("parakeet/tokens.txt", "$PARAKEET/tokens.txt", 9_384, "ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d"),
            Part("parakeet/joiner.int8.onnx", "$PARAKEET/joiner.int8.onnx", 1_739_080, "77a29f3e5ac7d37074e0af465391b80f314015d5b97f0f90c6c7767f1d56f428"),
            Part("parakeet/decoder.int8.onnx", "$PARAKEET/decoder.int8.onnx", 7_257_753, "4d097bae3bac5c96018d5293ba39f1b657296102b142affda40378f38b020f41"),
            Part("languages.bin", "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base-q8_0.bin", 81_768_585, "c577b9a86e7e048a0b7eada054f4dd79a56bbfa911fbdacf900ac5b567cbb7d9"),
            Part("parakeet/encoder.int8.onnx", "$PARAKEET/encoder.int8.onnx", 652_282_309, "928beda4b0aeebed5f577a60d7047a798228073fc3d32782ed3e7526f5760353"),
            // The Mac app's Hebrew model. It is only published at full size, which is too slow for a phone.
            Part(ModelNeeds.HEBREW, "https://huggingface.co/ivrit-ai/whisper-large-v3-turbo-ggml/resolve/2130c78e4a9cb4914cc4df91a1c3031407789705/ggml-model.bin", 1_624_555_275, "c8090411113357097bfafc2b8e228ec1639fa7f5fe4ecb5d054ac0ccef8641b1", shrunk = 874_188_075),
            // Gemma 4 E4B, for LocalNotes. Google's own build for LiteRT-LM.
            Part(ModelNeeds.NOTES, "https://huggingface.co/litert-community/gemma-4-E4B-it-litert-lm/resolve/b36a48015f01c40eb6f973fc4dd3b7e67d1f734e/gemma-4-E4B-it.litertlm", 3_486_040_064, "5fe10535721076d52470ace26f54952b1648fbbaf5e56f707e5432a74dc5bd1d"),
        )
        val SPEECH = PARTS.filter { it.name != ModelNeeds.NOTES }
    }
}
