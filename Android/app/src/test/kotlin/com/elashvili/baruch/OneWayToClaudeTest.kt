package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** Claude gets only the tools that `Claude.answer` gives it, which read. So nothing else may ask it. The same for the model on the phone. */
class OneWayToClaudeTest {
    private val code = File("src/main/kotlin").walk().filter { it.extension == "kt" }.associate { it.name to it.readText() }
    private fun using(pattern: String) = code.mapValues { Regex(pattern).findAll(it.value).count() }.filterValues { it > 0 }

    @Test fun onlyOnePlaceAsksClaude() {
        assertEquals(mapOf("Claude.kt" to 1), using("""\.(create|createStreaming)\(params"""))
        assertEquals(mapOf("Claude.kt" to 1), using("""\.messages\(\)"""))
        assertEquals(mapOf("Claude.kt" to 1), using("""AnthropicOkHttpClient(Async)?\.(builder|fromEnv)"""))
        assertEquals(emptyMap<String, Int>(), using("""api\.anthropic\.com"""))
    }

    /** Every request goes through `Routes`, which looks at `isLocal` and nothing else. */
    @Test fun aPrivateCallHasNoOtherWay() {
        assertEquals(mapOf("LocalNotes.kt" to 1), using("""\.sendMessage\w*\("""))
        assertEquals(setOf("LocalNotes.kt"), using("""com\.google\.ai\.edge""").keys)
        assertEquals("Asked from one place", mapOf("SharedCall.kt" to 1), using("""answers\.ask\("""))
        assertEquals(mapOf("SharedCall.kt" to 1), using("""\(if \(ask\.has\("isLocal"\)\) local else claude\)\.ask\("""))
        assertEquals(emptyMap<String, Int>(), using("""(claude|local|notes)\.ask\("""))
        assertEquals("Claude.kt refuses before anything else", 1, Regex("""onReply: \(JSONObject\) -> Unit\) \{\s*//[^\n]*\n\s*if \(ask\.has\("isLocal"\)\) return""").findAll(code.getValue("Claude.kt")).count())
        assertEquals("The model's file has no way to the network", 0, Regex("""java\.net|URL|okhttp|anthropic|Socket""").findAll(code.getValue("LocalNotes.kt")).count())
    }
}
