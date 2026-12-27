package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/** Claude gets only the tools that `Claude.answer` gives it, which read. So nothing else may ask it. */
class OneWayToClaudeTest {
    @Test fun onlyOnePlaceAsksClaude() {
        val code = File("src/main/kotlin").walk().filter { it.extension == "kt" }.associate { it.name to it.readText() }
        fun using(pattern: String) = code.mapValues { Regex(pattern).findAll(it.value).count() }.filterValues { it > 0 }
        assertEquals(mapOf("Claude.kt" to 1), using("""\.(create|createStreaming)\(params"""))
        assertEquals(mapOf("Claude.kt" to 1), using("""\.messages\(\)"""))
        assertEquals(mapOf("Claude.kt" to 1), using("""AnthropicOkHttpClient(Async)?\.(builder|fromEnv)"""))
        assertEquals(emptyMap<String, Int>(), using("""api\.anthropic\.com"""))
    }
}
