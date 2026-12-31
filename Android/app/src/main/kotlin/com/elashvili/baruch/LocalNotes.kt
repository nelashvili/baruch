package com.elashvili.baruch

import android.content.SharedPreferences
import android.util.Log
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.LogSeverity
import com.google.ai.edge.litertlm.ResponseFormat
import com.google.ai.edge.litertlm.SamplerConfig
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.thread
import kotlin.concurrent.withLock

/** A model that is loaded, with what it holds of the phone's memory. One thread uses it. */
interface LocalModel : AutoCloseable {
    /** Waits for the whole answer. `attempt` is above 0 when the same was asked before and nothing came of it. `begun` gets what stops it, which may be called from any thread until `ended` is. */
    fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String
}

/**
 * Answers what the shared code asks for a private call, with a model on this phone and nothing else, in the form of Claude.kt. The model takes
 * several gigabytes of memory, so it is loaded only when something is asked, never beside the speech models, and closed soon after the last
 * answer. Nothing of a request or an answer is ever logged.
 */
class LocalNotes(private val closesAfter: Long = 10_000, private val patience: Long = 3 * 60_000, private val load: () -> LocalModel) : Answers {
    private class Run { @Volatile var isCancelled = false; @Volatile var isLate = false; var stop: (() -> Unit)? = null }

    private val runs = ConcurrentHashMap<Int, Run>()
    private val worker = Executors.newSingleThreadScheduledExecutor { Thread(it, "local notes").apply { isDaemon = true } }
    /** Only on the worker's thread. */
    private var model: LocalModel? = null
    private var closing: ScheduledFuture<*>? = null
    /** A call is about to begin or goes on, with its speech models. */
    private var isHeld = false
    /** From before the model is loaded until it is closed. */
    private var isOpen = false
    private val lock = ReentrantLock()
    private val changed = lock.newCondition()
    /** It didn't close in time. Its thread may never come back, so it isn't used again until the app starts anew. */
    @Volatile var isStuck = false; private set
    /** Whether something is asked or being answered. */
    val isAsking get() = !isStuck && runs.isNotEmpty()
    /** `isAsking` may have changed. From any thread, and two can come in the wrong order: look at it, on the main thread. */
    var onChange: () -> Unit = {}
    /** How long an answer took without loading the model, and how long its prompt was. From the worker's thread, before the answer is given. */
    var onAnswer: (seconds: Double, characters: Int) -> Unit = { _, _ -> }

    override fun ask(id: Int, ask: JSONObject, onReply: (JSONObject) -> Unit) {
        // Only those of private calls. Claude writes better notes, so nothing else should end here unseen.
        if (!ask.has("isLocal")) return onReply(JSONObject().put("error", "this isn't a request for the model on the phone."))
        if (isStuck) return onReply(JSONObject().put("error", "the model on this phone stopped."))
        val run = Run()
        runs[id] = run
        onChange()
        worker.execute {
            closing?.cancel(false)
            val began = System.nanoTime()
            var result = "answered"
            try {
                val text = answer(ask, run)
                if (run.isCancelled) result = "cancelled"
                else onReply(JSONObject().put("isEnd", true).put("text", text).put("inputTokens", 0).put("outputTokens", 0).put("usd", 0.0).put("toolsUsed", JSONArray()).put("webQueries", JSONArray()))
            } catch (e: Throwable) {  // Also a library that doesn't load.
                close()  // Whatever state it is in.
                result = if (run.isCancelled) "cancelled" else e.javaClass.simpleName
                if (!run.isCancelled) {
                    Usage.problem(UsageArea.REQUEST, if (run.isLate) UsageCode.TIMED_OUT else if (e is JSONException) UsageCode.UNREADABLE else if (e is NotLoaded) UsageCode.MODELS_NOT_LOADED else UsageCode.OTHER)
                    onReply(JSONObject().put("error", if (run.isLate) "it took too long." else if (e is JSONException) "its answer couldn't be read." else if (e is NotLoaded) "the model doesn't run on this phone." else "the model on this phone stopped."))
                }
            } finally { runs.remove(id, run) }
            if (runs.isEmpty()) { closing = worker.schedule(::close, if (run.isCancelled) 0 else closesAfter, TimeUnit.MILLISECONDS); onChange() }
            // Its message could have words of the call in it, so an error is only told by its kind.
            runCatching { Log.i(Helper.TAG, "The model on this phone $result after ${(System.nanoTime() - began) / 1_000_000} ms") }
        }
    }

    private fun answer(ask: JSONObject, run: Run): String {
        lock.withLock {
            while (isHeld && !run.isCancelled) { close(); changed.await() }
            if (run.isCancelled) return ""
            isOpen = true
        }
        val model = model ?: (try { load() } catch (e: Throwable) { throw NotLoaded(e) }).also { model = it }
        if (run.isCancelled) return ""
        val prompt = ask.getString("prompt"); val began = System.nanoTime()
        val late = after(ask.getDouble("seconds")) { run.isLate = true; stop(run) }
        val text = try {
            model.answer(ask.getString("instructions"), prompt, ask.getString("schema"), ask.optInt("attempt"), { stop -> synchronized(run) { run.stop = stop }; if (run.isCancelled) stop(run) }) { synchronized(run) { run.stop = null } }
        } finally { late.interrupt() }
        if (run.isCancelled) return ""
        check(!run.isLate)
        JSONObject(text)  // One that was cut off isn't.
        onAnswer((System.nanoTime() - began) / 1e9, prompt.length)
        return text
    }

    private fun after(seconds: Double, act: () -> Unit) = thread(isDaemon = true, name = "local notes, time") { try { Thread.sleep((seconds * 1000).toLong()); act() } catch (e: InterruptedException) { /* It was in time. */ } }

    /** Until it has ended: one that comes just before the model begins would do nothing. */
    private fun stop(run: Run) { thread(isDaemon = true, name = "local notes, stop") {
        while (!isStuck && synchronized(run) { run.stop?.also { runCatching(it) } } != null) Thread.sleep(100)
    } }

    override fun cancel(id: Int) {
        val run = runs[id] ?: return
        run.isCancelled = true
        lock.withLock { changed.signalAll() }
        stop(run)
    }

    private fun close() {
        model?.let { runCatching { it.close() } }; model = null
        lock.withLock { isOpen = false; changed.signalAll() }
    }

    /** Nothing begins or goes on from now until `goOn`. */
    fun hold() {
        lock.withLock { isHeld = true }
        runs.keys.forEach(::cancel)
        worker.execute(::close)
    }

    /**
     * Before the speech models are loaded: both together are too much for most phones, and Android would end Baruch. Waits until the model is really
     * closed. Loading it can't be stopped, and on the processor it can take 20 seconds until it notices that it was. What is said meanwhile is
     * written down after it. If it never ends, the call matters more: then both are loaded after all.
     */
    fun makeRoom() {
        hold()
        if (isStuck) return
        lock.withLock {
            var left = TimeUnit.MILLISECONDS.toNanos(patience)
            while (isOpen && left > 0) left = changed.awaitNanos(left)
            isStuck = isOpen
        }
        if (isStuck) { runCatching { Log.w(Helper.TAG, "The model for notes didn't close") }; onChange() }
    }
    /** The call is over, and its speech models are closed. */
    fun goOn() { lock.withLock { isHeld = false; changed.signalAll() } }

    /** Before its file is deleted. */
    fun closeNow() { runs.keys.forEach(::cancel); worker.execute(::close) }

    private class NotLoaded(why: Throwable) : Exception(why)
}

/** Gemma 4 E4B in Google's LiteRT-LM. The settings are those that were tried on a Pixel 10 Pro XL. */
class Gemma(file: File, cache: File, onGpu: Boolean) : LocalModel {
    // What it logs by itself could have words of a call in it, so it logs nothing.
    init { Engine.setNativeMinLogSeverity(LogSeverity.INFINITY) }
    private val engine = Engine(EngineConfig(modelPath = file.path, backend = if (onGpu) Backend.GPU() else Backend.CPU(), maxNumTokens = 8192, cacheDir = cache.apply { mkdirs() }.path))
    init { try { engine.initialize() } catch (e: Throwable) { runCatching { engine.close() }; throw e } }

    override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String =
        engine.createConversation(ConversationConfig(systemInstruction = Contents.of(instructions), samplerConfig = Sampling.of(attempt).let { SamplerConfig(it.topK, it.topP, it.temperature, it.seed) }, enableResponseFormat = true, maxOutputToken = 1500)).use {
            begun(it::cancelProcess)
            // After it, nothing may touch the conversation: it is about to be gone.
            try { it.sendMessage(prompt, responseFormat = ResponseFormat.json(schema)).toString() } finally { ended() }
        }

    override fun close() = engine.close()
}

/** How the model picks its words. Apart from the library, which the unit tests can't load. */
data class Sampling(val topK: Int, val topP: Double, val temperature: Double, val seed: Int) {
    companion object {
        /** The likeliest word each time, which gives the same notes each time. Once those were of no use, others: by chance, though not wildly. */
        fun of(attempt: Int) = if (attempt > 0) Sampling(topK = 64, topP = 0.95, temperature = 0.4, seed = attempt) else Sampling(topK = 1, topP = 1.0, temperature = 0.0, seed = 1)
    }
}

/**
 * Where the model runs. A phone it doesn't suit can end the whole app while it loads or writes, and the notes begin again at the next start, so
 * without this Baruch could end over and over. What was begun and never ended counts, for the graphics chip and the processor apart, and only when
 * `endedByIt` says that the app may have ended for that. After a week each has another chance: an update may have helped, or it was something else.
 */
class LocalTries(private val saved: SharedPreferences, private val now: () -> Long = System::currentTimeMillis, endedByIt: () -> Boolean = { true }) {
    enum class Place { GPU, CPU }

    init {
        val open = Place.entries.find { it.name == saved.getString(OPEN, null) }
        if (open != null) saved.edit().apply { remove(OPEN); if (!endedByIt()) putInt(open.name, maxOf(0, count(open) - 1)) }.commit()
    }
    private fun count(at: Place) = saved.getInt(at.name, 0)
    private fun isOut(at: Place) = count(at) >= MOST && now() - saved.getLong(at.name + SINCE, 0) in 0 until WEEK

    /** Null when neither can be used. */
    val place get() = Place.entries.find { !isOut(it) }
    fun begins(at: Place) { saved.edit().putInt(at.name, minOf(MOST, count(at) + 1)).putLong(at.name + SINCE, now()).putString(OPEN, at.name).commit() }
    /** However it went, the app is still there. */
    fun ended(at: Place) { saved.edit().putInt(at.name, 0).remove(OPEN).commit() }
    /** It loads the model there, and then can't write with it. */
    fun failed(at: Place) { saved.edit().putInt(at.name, MOST).putLong(at.name + SINCE, now()).commit() }
    fun forget() { saved.edit().clear().commit() }

    companion object { const val MOST = 2; const val WEEK = 7 * 24 * 3_600_000L; private const val OPEN = "open"; private const val SINCE = "-since" }
}

/** Counts as a try from loading until the first answer, and then for each answer. Goes to the processor when the graphics chip refuses, or fails. */
class TriedModel(private val tries: LocalTries, private val open: (LocalTries.Place) -> LocalModel) : LocalModel {
    private var place = tries.place ?: error("It doesn't run on this phone.")
    private var isTrying = false
    private var model: LocalModel? = try { opened() } catch (e: Throwable) {
        if (place != LocalTries.Place.GPU) throw e
        place = LocalTries.Place.CPU
        opened()
    }
    private fun opened(): LocalModel { begin(); return try { open(place) } catch (e: Throwable) { end(); throw e } }
    private fun begin() { if (!isTrying) { isTrying = true; tries.begins(place) } }
    private fun end() { if (isTrying) { isTrying = false; tries.ended(place) } }

    override fun answer(instructions: String, prompt: String, schema: String, attempt: Int, begun: (() -> Unit) -> Unit, ended: () -> Unit): String {
        val isStopped = AtomicBoolean()
        fun ask(): String {
            begin()
            return try { model!!.answer(instructions, prompt, schema, attempt, { stop -> begun { isStopped.set(true); stop() } }, ended) } finally { end() }
        }
        return try { ask() } catch (e: Throwable) {
            if (isStopped.get() || place != LocalTries.Place.GPU) throw e
            tries.failed(place)
            close()
            place = LocalTries.Place.CPU
            model = opened()
            ask()
        }
    }
    override fun close() { model?.close(); model = null; end() }
}
