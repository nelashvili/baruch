package com.elashvili.baruch

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaPlayer
import android.util.Log
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Slider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import java.io.File

/** Puts both sides of a call into one track. They arrive by turns, in pieces, and one may fall behind or stay silent. */
class Mixer(private val sides: Int) {
    private val heard = LongArray(2)
    private var sums = IntArray(ClipCutter.RATE)
    /** The first sample not given out yet. */
    private var base = 0L

    /** Gives what is complete by now. */
    fun add(isMe: Boolean, sound: ShortArray): ShortArray {
        val side = if (isMe) 0 else 1; val from = heard[side]
        heard[side] = from + sound.size
        val needed = (heard[side] - base).toInt()
        if (needed > sums.size) sums = sums.copyOf(maxOf(needed, sums.size * 2))
        for (i in sound.indices) { val at = from + i - base; if (at >= 0) sums[at.toInt()] += sound[i].toInt() }
        // Nobody waits for ever for a side that gives nothing.
        return take(if (sides == 1) heard.max() else maxOf(heard.min(), heard.max() - PATIENCE))
    }

    fun rest() = take(heard.max())

    private fun take(until: Long): ShortArray {
        val count = (until - base).toInt()
        if (count <= 0) return ShortArray(0)
        val out = ShortArray(count) { sums[it].coerceIn(-32_768, 32_767).toShort() }
        sums.copyInto(sums, 0, count)
        sums.fill(0, sums.size - count)
        base = until
        return out
    }

    private companion object { const val PATIENCE = 5L * ClipCutter.RATE }
}

/** Writes a call's sound into an .m4a file, about 15 MB an hour. When it fails, the call goes on without it. */
class Recorder(private val file: File, sides: Int) {
    private val mixer = Mixer(sides)
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var track = -1
    private var written = 0L
    private val info = MediaCodec.BufferInfo()
    var hasFailed = false; private set

    init {
        attempt {
            file.parentFile!!.mkdirs()
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, ClipCutter.RATE, 1).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 32_000)
                setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            }
            codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply { configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE); start() }
            muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        }
    }

    private fun attempt(work: () -> Unit) {
        if (hasFailed) return
        try { work() } catch (e: Exception) { hasFailed = true; Log.w(Helper.TAG, "The recording stopped", e) }
    }

    fun add(isMe: Boolean, sound: ShortArray) = attempt { encode(mixer.add(isMe, sound)) }

    /** True if there is a file that can be played. */
    fun finish(): Boolean {
        attempt { encode(mixer.rest()); encode(ShortArray(0), isLast = true) }
        // What was written before a failure may still be playable.
        val isWhole = runCatching { muxer!!.stop() }.isSuccess
        runCatching { muxer?.release() }; runCatching { codec?.release() }
        return isWhole && track >= 0 && file.length() > 0
    }

    private fun encode(sound: ShortArray, isLast: Boolean = false) {
        val codec = codec!!; var at = 0
        while (at < sound.size || isLast) {
            val slot = codec.dequeueInputBuffer(10_000)
            if (slot < 0) { drain(); continue }
            val room = codec.getInputBuffer(slot)!!.order(java.nio.ByteOrder.nativeOrder()).asShortBuffer()
            val count = minOf(room.remaining(), sound.size - at)
            room.put(sound, at, count)
            codec.queueInputBuffer(slot, 0, count * 2, written * 1_000_000 / ClipCutter.RATE, if (isLast) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
            written += count; at += count
            drain(toTheEnd = isLast)
            if (isLast) return
        }
    }

    private fun drain(toTheEnd: Boolean = false) {
        val codec = codec!!; val muxer = muxer!!; val until = System.nanoTime() + 5_000_000_000
        while (true) {
            val slot = codec.dequeueOutputBuffer(info, if (toTheEnd) 10_000 else 0)
            when {
                slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> { track = muxer.addTrack(codec.outputFormat); muxer.start() }
                slot >= 0 -> {
                    if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) muxer.writeSampleData(track, codec.getOutputBuffer(slot)!!, info)
                    codec.releaseOutputBuffer(slot, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
                !toTheEnd -> return
                System.nanoTime() > until -> error("The encoder didn't finish.")
            }
        }
    }
}

/** The sound of calls that are over. Each is deleted some time after its call, unless the user keeps it. Use it on the main thread. */
class Recordings(private val folder: File, private val minutes: () -> Int, private val now: () -> Long = System::currentTimeMillis, private val onNext: (Long?) -> Unit) {
    /** `until` is when it is deleted, or null for one that is kept. It is in the file's name, so another choice later doesn't change it. */
    class Recording(val file: File, val until: Long?)

    /** Keep the sound of the call going on, or of the next one. Off again after each call. */
    var keepsNext by mutableStateOf(false)
    private var all by mutableStateOf(emptyMap<String, Recording>())

    init {
        // Left when the app ended during a call. Such a file can't be played.
        folder.listFiles()?.filter { it.extension == "part" }?.forEach(File::delete)
        sweep()
    }

    operator fun get(call: String) = all[call]
    /** Where a call's sound goes while it lasts. */
    fun newFile(call: String) = File(folder, "$call.part")
    private fun kept(call: String) = File(folder, "$call.m4a")

    /** Once a call is over. False if its sound was to be kept and couldn't be. */
    fun settle(call: String, isWhole: Boolean): Boolean {
        val file = newFile(call); val isWanted = keepsNext
        keepsNext = false
        val isThere = isWhole && file.renameTo(if (isWanted) kept(call) else File(folder, "$call.${now() + minutes() * 60_000L}.m4a"))
        if (!isThere) file.delete()
        sweep()
        return isThere || !isWanted
    }

    fun keep(call: String): Boolean = (all[call]?.file?.renameTo(kept(call)) == true).also { sweep() }
    fun delete(call: String) { all[call]?.file?.delete(); sweep() }

    /** Deletes what is due, and asks to be called again for the next. */
    fun sweep() {
        all = folder.listFiles().orEmpty().filter { it.extension == "m4a" }.associate { file ->
            val parts = file.nameWithoutExtension.split('.')
            parts[0] to Recording(file, parts.getOrNull(1)?.toLongOrNull())
        }.filterValues { if (it.until != null && it.until <= now()) !it.file.delete() else true }
        onNext(all.values.mapNotNull { it.until }.minOrNull())
    }

    /** Also when Baruch isn't open. */
    class SweepJob : JobService() {
        override fun onStartJob(params: JobParameters): Boolean { app.baruch.recordings.sweep(); return false }
        override fun onStopJob(params: JobParameters) = true

        companion object {
            private const val JOB = 4
            fun schedule(context: Context, at: Long?) {
                val jobs = context.getSystemService(JobScheduler::class.java)
                if (at == null) return jobs.cancel(JOB)
                val left = maxOf(0, at - System.currentTimeMillis())
                jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, SweepJob::class.java)).setMinimumLatency(left).setOverrideDeadline(left + 60_000).setPersisted(true).build())
            }
        }
    }

    companion object {
        /** In minutes. */
        val CHOICES = listOf("10 min" to 10, "1 h" to 60, "8 h" to 480, "24 h" to 1_440, "72 h" to 4_320)
        fun length(minutes: Int) = when { minutes < 60 -> "$minutes minutes"; minutes == 60 -> "an hour"; else -> "${minutes / 60} hours" }
    }
}

/** Plays a call's recording, and offers to keep it while it is still there. */
@Composable fun RecordingCard(call: String) {
    val recordings = LocalContext.current.app.baruch.recordings; val baruch = LocalContext.current.app.baruch
    val recording = recordings[call] ?: return
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        RecordingPlayer(call, recording.file)
        if (recording.until != null) {
            val left by produceState(recording.until - System.currentTimeMillis(), recording.until) {
                while (true) { value = recording.until - System.currentTimeMillis(); if (value <= 0) recordings.sweep(); delay(1_000) }
            }
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                val minutes = maxOf(1, (left + 59_999) / 60_000)
                Note("The recording is deleted in " + if (minutes < 60) "$minutes min." else "${(minutes + 30) / 60} h.", Modifier.weight(1f))
                SmallButton("Keep it", isMain = true) { Usage.used(UsageAction.KEEP_RECORDING); if (!recordings.keep(call)) baruch.notice = "The recording couldn't be kept." }
            }
        }
    }
}

@Composable private fun RecordingPlayer(call: String, file: File) {
    val audio = LocalContext.current.getSystemService(AudioManager::class.java)
    var isPlaying by remember(call) { mutableStateOf(false) }
    var at by remember(call) { mutableFloatStateOf(0f) }
    val focus = remember(call) {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setOnAudioFocusChangeListener { if (it < 0) isPlaying = false }.build()
    }
    val player = remember(call) {
        runCatching {
            MediaPlayer().apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                setDataSource(file.path); prepare()
                setOnCompletionListener { isPlaying = false; at = 0f; it.seekTo(0) }
            }
        }.getOrNull()
    } ?: return Note("The recording can't be played.")
    DisposableEffect(player) { onDispose { player.release(); audio.abandonAudioFocusRequest(focus) } }
    LaunchedEffect(player, isPlaying) {
        if (isPlaying) { audio.requestAudioFocus(focus); player.start() } else { if (player.isPlaying) player.pause(); audio.abandonAudioFocusRequest(focus) }
        while (isPlaying) { at = player.currentPosition.toFloat(); delay(250) }
    }
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        SmallButton(if (isPlaying) "Pause" else "Play") { isPlaying = !isPlaying }
        Slider(at, { at = it; player.seekTo(it.toInt()) }, Modifier.weight(1f), valueRange = 0f..maxOf(player.duration, 1).toFloat())
        Note("${clock(at)} / ${clock(player.duration.toFloat())}")
    }
}

private fun clock(milliseconds: Float): String { val seconds = (milliseconds / 1000).toInt(); return "%d:%02d".format(seconds / 60, seconds % 60) }
