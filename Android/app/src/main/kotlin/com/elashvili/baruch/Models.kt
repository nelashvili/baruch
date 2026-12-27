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

/** What to fetch and what is needed of it. `needed` is whether a call should wait for Hebrew; `wanted` is whether it is fetched beside the rest. */
class ModelNeeds(private val have: Set<String>, private val needed: Boolean, private val wanted: Boolean) {
    /** One that is there stays in use, whoever asked for it. */
    val hasHebrew get() = HEBREW in have
    fun isMissing(name: String) = name !in have && (name != HEBREW || needed || wanted)
    fun isReady(all: List<String>) = all.none { it !in have && (it != HEBREW || needed) }
    companion object {
        const val HEBREW = "hebrew.bin"
        /** Only setting up waits for it. A phone that already worked goes on without it, whatever is picked for the notes or added as a keyboard. */
        fun needsHebrew(isPicked: Boolean, isLikely: Boolean, wasReady: Boolean) = (isPicked || isLikely) && !wasReady
    }
}

/** The speech models: fetched once from where they are published, checked, and kept in the app's own storage. */
class Models(private val context: Context, private val picksHebrew: () -> Boolean, private val wasReady: () -> Boolean, private val asksForHebrew: () -> Boolean) {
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
    private val needs get() = ModelNeeds(have, needsHebrew(), wantsHebrew())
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

    private fun there() = PARTS.map { it.name }.filter { File(folder, it).exists() }.toSet()
    private fun missing() = ModelNeeds(there(), needsHebrew(), wantsHebrew()).let { needs -> PARTS.filter { needs.isMissing(it.name) } }
    /** Bytes still to fetch. */
    val left: Long get() = missing().sumOf { it.size - File(folder, "${it.name}.part").length() }

    /** Goes on by itself when the connection comes back, also with the app closed. */
    fun fetch(alsoOnMobileData: Boolean = false) {
        val network = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).apply { if (!alsoOnMobileData) addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) }
        val result = context.getSystemService(JobScheduler::class.java).schedule(JobInfo.Builder(JOB, ComponentName(context, FetchJob::class.java))
            .setUserInitiated(true).setRequiredNetwork(network.build()).setEstimatedNetworkBytes(left, 0).build())
        askedAt = System.currentTimeMillis()
        if (result == JobScheduler.RESULT_SUCCESS) Usage.tell(UsageEvent.MODELS_DOWNLOAD, UsageKey.STEP to UsageValue.name(UsageStep.STARTED), UsageKey.HEBREW_MODEL to UsageValue.flag(missing().any { it.shrinks }))
        else Usage.problem(UsageArea.MODELS, UsageCode.NOT_STARTED, goesOn = false)
        show(if (result == JobScheduler.RESULT_SUCCESS) Progress(isRunning = true, share = share()) else Progress(share = share(), problem = "The download couldn't start."))
    }

    /** When they don't load: takes away those that aren't whole, so they are fetched again. True if there were any. */
    fun dropDamaged(): Boolean {
        val damaged = PARTS.filter { part -> File(folder, part.name).let { it.exists() && it.length() != (part.shrunk ?: part.size) } }
        damaged.forEach { File(folder, it.name).delete() }
        if (damaged.isNotEmpty()) show(Progress())
        return damaged.isNotEmpty()
    }

    private fun share() = 1 - left.toFloat() / PARTS.filter { !it.shrinks || needsHebrew() || wantsHebrew() }.sumOf { it.size }
    private fun show(new: Progress) = main.post { progress = new; have = there() }
    fun stop() { isStopped = true }

    /** Null when all is there, or what went wrong. Waits. */
    @Synchronized fun run(onShare: (Int) -> Unit): String? {
        isStopped = false
        try {
            for (part in missing()) {
                val into = File(folder, "${part.name}.part").apply { parentFile!!.mkdirs() }
                if (context.filesDir.usableSpace < part.size * (if (part.shrinks) 2 else 1) - into.length() + 200_000_000) throw Failed("There isn't enough free space on the phone.", UsageCode.NO_SPACE)
                fetch(part, into) { show(Progress(isRunning = true, share = share())); onShare((share() * 100).toInt()) }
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
            if (askedAt > 0) Usage.tell(UsageEvent.MODELS_DOWNLOAD, UsageKey.STEP to UsageValue.name(UsageStep.FINISHED), UsageKey.MINUTES to UsageValue.number(((System.currentTimeMillis() - askedAt) / 60_000).toInt() + 1))
            return null
        } catch (e: Exception) {
            Log.w(Helper.TAG, "Fetching the speech models stopped", e)
            val isOffline = e is java.net.UnknownHostException || e is java.net.SocketException || e is java.net.SocketTimeoutException
            if (!isStopped) Usage.problem(UsageArea.MODELS, if (isOffline) UsageCode.CONNECTION_LOST else (e as? Failed)?.code ?: UsageCode.OTHER, goesOn = isOffline)
            val why = if (isOffline) "The connection was lost." else e.message ?: "It stopped."
            show(Progress(share = share(), problem = why))
            return why
        }
    }

    private fun fetch(part: Part, into: File, onMore: () -> Unit) {
        if (into.length() < part.size) {
            val connection = URL(part.url).openConnection() as HttpURLConnection
            connection.connectTimeout = 15_000; connection.readTimeout = 30_000
            if (into.length() > 0) connection.setRequestProperty("Range", "bytes=${into.length()}-")
            try {
                if (connection.responseCode !in 200..299) throw Failed("The server answered ${connection.responseCode}.", UsageCode.SERVER_REFUSED)
                // One that ignores where to go on starts over.
                val goesOn = connection.responseCode == 206
                java.io.FileOutputStream(into, goesOn).use { file ->
                    val buffer = ByteArray(1 shl 17); var shown = 0L
                    connection.inputStream.use { from ->
                        while (true) {
                            if (isStopped) throw IOException("It was stopped.")
                            val count = from.read(buffer)
                            if (count < 0) break
                            file.write(buffer, 0, count)
                            if (System.nanoTime() - shown > 500_000_000) { shown = System.nanoTime(); onMore() }
                        }
                    }
                }
            } finally { connection.disconnect() }
        }
        if (into.length() < part.size) throw Failed("The connection was lost.", UsageCode.CONNECTION_LOST)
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
            thread { val problem = app.models.run(::show); jobFinished(params, problem == "The connection was lost.") }
            return true
        }
        override fun onStopJob(params: JobParameters): Boolean { app.models.stop(); return true }
    }

    private companion object {
        const val JOB = 2; const val NOTE = 12; const val CHANNEL = "models"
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
        )
    }
}
