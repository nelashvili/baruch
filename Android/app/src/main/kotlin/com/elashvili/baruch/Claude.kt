package com.elashvili.baruch

import android.util.Log
import com.anthropic.client.AnthropicClient
import com.anthropic.client.okhttp.AnthropicOkHttpClient
import com.anthropic.core.JsonValue
import com.anthropic.core.RequestOptions
import com.anthropic.core.http.StreamResponse
import com.anthropic.errors.AnthropicIoException
import com.anthropic.errors.AnthropicServiceException
import com.anthropic.errors.PermissionDeniedException
import com.anthropic.errors.RateLimitException
import com.anthropic.errors.UnauthorizedException
import com.anthropic.helpers.BetaMessageAccumulator
import com.anthropic.models.beta.AnthropicBeta
import com.anthropic.models.beta.messages.BetaBase64ImageSource
import com.anthropic.models.beta.messages.BetaContentBlockParam
import com.anthropic.models.beta.messages.BetaImageBlockParam
import com.anthropic.models.beta.messages.BetaJsonOutputFormat
import com.anthropic.models.beta.messages.BetaMessage
import com.anthropic.models.beta.messages.BetaOutputConfig
import com.anthropic.models.beta.messages.BetaRawMessageStreamEvent
import com.anthropic.models.beta.messages.BetaStopReason
import com.anthropic.models.beta.messages.BetaTextBlockParam
import com.anthropic.models.beta.messages.BetaTool
import com.anthropic.models.beta.messages.BetaToolResultBlockParam
import com.anthropic.models.beta.messages.BetaWebSearchTool20260318
import com.anthropic.models.beta.messages.MessageCreateParams
import org.json.JSONArray
import org.json.JSONObject
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Something Claude may use to read, never to change anything. */
class ReadTool(val name: String, val description: String, val schema: JSONObject, val run: (JSONObject) -> String)

/**
 * Sends the shared code's requests to the Claude API with the user's own key, on the models the Mac app uses. Nothing of a
 * request or an answer is ever logged.
 */
class Claude(private val key: () -> String?, private val spending: Spending, private val picked: () -> String, private val tools: () -> List<ReadTool>) : Answers {
    private class Run {
        @Volatile var isCancelled = false; @Volatile var stream: AutoCloseable? = null
        private var thread: Thread? = null
        @Synchronized fun begins() { thread = Thread.currentThread(); if (isCancelled) throw InterruptedException() }
        @Synchronized fun ends() { thread = null }
        /** Also wakes it, or the library would send a request that failed once more. */
        @Synchronized fun cancel() { isCancelled = true; thread?.interrupt() }
    }
    /** What went wrong, for the shared code: "key" for no key, "keyRefused", "limit" or a sentence. */
    class Refused(val why: String, val code: UsageCode? = null) : Exception()

    private val runs = ConcurrentHashMap<Int, Run>()
    private val threads = Executors.newCachedThreadPool()
    private val lock = ReentrantLock()
    private val changed = lock.newCondition()
    private var isHeld = false
    private var client: Pair<String, AnthropicClient>? = null
    /** With the key, which may be another one by then. From any thread. */
    var onKeyRefused: (String) -> Unit = {}
    internal var connect: (String) -> AnthropicClient = { AnthropicOkHttpClient.builder().apiKey(it).maxRetries(1).build() }

    @Synchronized private fun client(key: String): AnthropicClient {
        client?.let { if (it.first == key) return it.second }
        return connect(key).also { client = key to it }
    }

    /** Gives pieces of the answer, then all of it with what it cost, or why there is none. All from one thread. */
    override fun ask(id: Int, ask: JSONObject, onReply: (JSONObject) -> Unit) {
        // Of a private call. It never comes here (see Routes), and if it did, nothing of it would go any further.
        if (ask.has("isLocal")) return onReply(JSONObject().put("error", "a private call isn't given to Claude."))
        val run = Run()
        runs[id] = run
        threads.execute {
            val began = System.nanoTime()
            var result = "answered"
            try { run.begins(); onReply(answer(ask, run) { onReply(JSONObject().put("text", it)) }) } catch (e: Exception) {
                result = if (run.isCancelled) "cancelled" else e.javaClass.simpleName
                if (!run.isCancelled) code(e)?.let { Usage.problem(UsageArea.REQUEST, it) }
                if (!run.isCancelled) onReply(JSONObject().put("error", why(e)))
            } finally { run.ends(); runs.remove(id) }
            Log.i(Helper.TAG, "Claude (${ask.optString("model")}, ${ask.optString("tools")}) $result after ${(System.nanoTime() - began) / 1_000_000} ms, \$%.4f this month".format(spending.spent))
        }
    }

    override fun cancel(id: Int) {
        val run = runs.remove(id) ?: return
        run.cancel()
        threads.execute { runCatching { run.stream?.close() } }  // This is the main thread, which may not touch the network.
    }

    /** Nothing new is sent until `goOn`: the call may be private in a moment, and then the shared code cancels what was asked for it. */
    fun hold() = lock.withLock { isHeld = true }
    fun goOn() = lock.withLock { isHeld = false; changed.signalAll() }
    /** Before anything is sent, which is more than once when a tool is used. */
    private fun waitToSend(run: Run) {
        lock.withLock { while (isHeld && !run.isCancelled) changed.await() }
        if (run.isCancelled) throw InterruptedException()
    }

    /** Null if the key works, or why it doesn't. Costs nothing. */
    fun check(key: String): Refused? = try { client(key).models().list(); null } catch (e: Exception) {
        Refused(if (why(e) == "keyRefused") "Anthropic doesn't accept this key." else why(e), code(e) ?: UsageCode.OTHER)
    }

    /** Why, for `Usage`. A missing key and the limit are told by the shared code, with what they stopped. */
    private fun code(e: Exception): UsageCode? = when (e) {
        is Refused -> e.code
        is UnauthorizedException, is PermissionDeniedException -> UsageCode.KEY_REFUSED
        is RateLimitException -> UsageCode.TOO_MANY_REQUESTS
        is AnthropicServiceException -> if (e.statusCode() >= 500) UsageCode.OVERLOADED else UsageCode.REQUEST_REFUSED
        is AnthropicIoException -> UsageCode.NO_CONNECTION
        else -> UsageCode.OTHER
    }

    private fun answer(ask: JSONObject, run: Run, onText: (String) -> Unit): JSONObject {
        val key = key() ?: throw Refused("key")
        val kind = ask.getString("tools")
        // Never combine web search with private-read tools in the same run.
        val usesWeb = kind == "web"
        val allowed = ask.getJSONArray("allowed").let { names -> List(names.length(), names::getString) }
        val own = when (kind) {
            "accounts" -> tools().filter { it.name in allowed }
            // Beside those, the transcripts of earlier calls that this request names, and no other file.
            "side", "sideWeb" -> tools().filter { it.name in allowed } + EarlierCalls.tool(ask.getString("prompt"))
            else -> emptyList()
        }
        val model = model(ask.getString("model"), picked())
        val request = MessageCreateParams.builder().model(model).maxTokens(if (model == HAIKU) 16_000 else 32_000)  // Its thinking counts too.
            .system(ask.getString("instructions"))
        val output = BetaOutputConfig.builder().effort(BetaOutputConfig.Effort.of(ask.getString("effort")))
        ask.optString("schema").takeIf(String::isNotEmpty)?.let { schema ->
            output.format(BetaJsonOutputFormat.builder().schema(BetaJsonOutputFormat.Schema.builder().putAllAdditionalProperties(values(JSONObject(schema))).build()).build())
        }
        request.outputConfig(output.build())
        // When a safety check stops a harmless talk, another model answers instead. Haiku has no such stand-in.
        if (model != HAIKU) request.fallbacksDefault().addBeta(AnthropicBeta.SERVER_SIDE_FALLBACK_2026_07_01)
        val text = BetaContentBlockParam.ofText(BetaTextBlockParam.builder().text(ask.getString("prompt")).build())
        val picture = ask.optString("jpeg").takeIf(String::isNotEmpty)?.let {
            BetaContentBlockParam.ofImage(BetaImageBlockParam.builder().source(
                BetaBase64ImageSource.builder().mediaType(BetaBase64ImageSource.MediaType.IMAGE_JPEG).data(it).build()).build())
        }
        request.addUserMessageOfContentBlockParams(listOfNotNull(picture, text))
        if (usesWeb) request.addTool(BetaWebSearchTool20260318.builder().maxUses(2).addAllowedCaller(BetaWebSearchTool20260318.AllowedCaller.DIRECT).build())
        for (tool in own) {
            request.addTool(BetaTool.builder().name(tool.name).description(tool.description).inputSchema(
                BetaTool.InputSchema.builder().type(JsonValue.from("object")).putAllAdditionalProperties(values(tool.schema).filterKeys { it != "type" }).build()).build())
        }

        val end = System.nanoTime() + (ask.getDouble("seconds") * 1e9).toLong()
        val used = JSONArray(); val searches = JSONArray()
        var input = 0L; var written = 0L; var cost = 0.0
        repeat(MOST_TURNS) {
            if (run.isCancelled) throw InterruptedException()
            if (spending.isOver) throw Refused("limit")
            val left = Duration.ofNanos(maxOf(end - System.nanoTime(), 1_000_000_000))
            val message = try { send(client(key), request.build(), left, run, onText) } catch (e: UnauthorizedException) { onKeyRefused(key); throw e }
            val usage = message.usage()
            val cached = usage.cacheCreationInputTokens().orElse(0) to usage.cacheReadInputTokens().orElse(0)
            val price = Spending.cost(message.model().asString(), usage.inputTokens(), cached.first, cached.second, usage.outputTokens(),
                usage.serverToolUse().map { it.webSearchRequests() }.orElse(0))
            spending.add(price)
            cost += price; input += usage.inputTokens() + cached.first + cached.second; written += usage.outputTokens()
            for (block in message.content()) block.serverToolUse().ifPresent { search ->
                used.put(search.name().asString())
                search._input().asObject().orElse(null)?.get("query")?.asString()?.ifPresent(searches::put)
            }
            val why = message.stopReason().orElse(null)
            when (why) {
                BetaStopReason.TOOL_USE -> {
                    request.addMessage(message)
                    request.addUserMessageOfContentBlockParams(message.content().mapNotNull { it.toolUse().orElse(null) }.map { use ->
                        if (run.isCancelled) throw InterruptedException()
                        used.put(use.name())
                        val result = BetaToolResultBlockParam.builder().toolUseId(use.id())
                        // Only what was offered for this run, whatever the answer asks for.
                        val tool = own.find { it.name == use.name() }
                        try { result.content(tool?.run?.invoke(json(use._input()) as? JSONObject ?: JSONObject())?.take(MOST_READ) ?: error("There is no such tool.")) }
                        catch (e: Exception) { result.content(e.message ?: "It failed.").isError(true) }
                        BetaContentBlockParam.ofToolResult(result.build())
                    })
                }
                BetaStopReason.PAUSE_TURN -> request.addMessage(message)
                BetaStopReason.END_TURN, BetaStopReason.STOP_SEQUENCE -> {
                    // What it says between tools isn't part of the answer.
                    val blocks = message.content()
                    val last = blocks.indexOfLast { it.serverToolUse().isPresent || it.isWebSearchToolResult() }
                    val answer = blocks.drop(last + 1).joinToString("") { block -> block.text().map { it.text() }.orElse("") }
                    return JSONObject().put("isEnd", true).put("text", answer).put("inputTokens", input).put("outputTokens", written)
                        .put("usd", cost).put("toolsUsed", used).put("webQueries", searches)
                }
                BetaStopReason.REFUSAL -> throw Refused("Claude declined to answer this.", UsageCode.DECLINED)
                BetaStopReason.MAX_TOKENS -> throw Refused("its answer was too long.", UsageCode.TOO_LONG)
                else -> throw Refused("it stopped early ($why).", UsageCode.OTHER)
            }
        }
        throw Refused("it looked for too long.", UsageCode.TIMED_OUT)
    }

    private fun send(client: AnthropicClient, params: MessageCreateParams, left: Duration, run: Run, onText: (String) -> Unit): BetaMessage {
        waitToSend(run)
        val message = BetaMessageAccumulator.create()
        var start: BetaMessage? = null; var written = 0L; var letters = 0
        try { client.beta().messages().createStreaming(params, RequestOptions.builder().timeout(left).build()).use { stream: StreamResponse<BetaRawMessageStreamEvent> ->
            run.stream = stream
            if (run.isCancelled) throw InterruptedException()
            stream.stream().forEach { event ->
                message.accumulate(event)
                event.messageStart().ifPresent { start = it.message() }
                event.messageDelta().ifPresent { written = it.usage().outputTokens() }
                event.contentBlockDelta().ifPresent { delta -> delta.delta().text().ifPresent { letters += it.text().length; onText(it.text()) } }
            }
            message.message()
        } } catch (e: Exception) {
            // One that was cancelled or failed still costs what was read and written. How much was written is only told at the end.
            start?.let { spending.add(Spending.cost(it.model().asString(), it.usage().inputTokens(), it.usage().cacheCreationInputTokens().orElse(0), it.usage().cacheReadInputTokens().orElse(0), maxOf(written, letters / 3L), 0)) }
            throw e
        }
        run.stream = null
        return message.message()
    }

    companion object {
        // As on the Mac: see ClaudeCLI.swift.
        const val OPUS = "claude-opus-5-6"; const val SONNET = "claude-sonnet-5-6"; const val HAIKU = "claude-haiku-5-5"
        /** The first is the default. By what `Choices.model` remembers, so that a newer version takes the place of the old. */
        val MODELS = listOf("Sonnet" to "sonnet", "Opus" to "opus", "Haiku" to "haiku")
        /** `job` is one of PhoneAssistant.Ask.Model. What the user picked is only for the main work. */
        fun model(job: String, picked: String) = when (job) {
            "small" -> HAIKU
            "matter" -> SONNET
            else -> when (picked) { "opus" -> OPUS; "haiku" -> HAIKU; else -> SONNET }
        }
        private const val MOST_TURNS = 10
        private const val MOST_READ = 40_000

        internal fun why(e: Exception): String = when (e) {
            is Refused -> e.why
            is UnauthorizedException -> "keyRefused"
            is RateLimitException -> "Claude is getting too many requests from this key. It works again in a moment."
            // The API's own words, such as that there is no credit left, or what this key may not do. They never repeat the request.
            is AnthropicServiceException -> if (e.statusCode() >= 500) "Claude is overloaded right now." else e.message?.take(300) ?: "Claude refused the request."
            is AnthropicIoException -> "there is no connection to Claude."
            else -> "something went wrong (${e.javaClass.simpleName})."
        }

        private fun values(json: JSONObject): Map<String, JsonValue> = json.keys().asSequence().associateWith { JsonValue.from(plain(json.get(it))) }
        private fun plain(value: Any?): Any? = when (value) {
            is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
            is JSONArray -> List(value.length()) { plain(value.get(it)) }
            JSONObject.NULL -> null
            else -> value
        }
        private fun json(value: JsonValue): Any? = JSONObject.wrap(value.convert(Any::class.java))
    }
}
