package com.elashvili.baruch

import com.anthropic.core.JsonValue
import com.anthropic.core.http.Headers
import com.anthropic.errors.PermissionDeniedException
import com.anthropic.errors.UnauthorizedException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClaudeTest {
    private fun body(type: String, message: String) = JsonValue.from(mapOf("type" to "error", "error" to mapOf("type" to type, "message" to message)))
    private val none = Headers.builder().build()

    /** The shared code has words for both. */
    @Test fun aRefusedKeyIsNotTakenForNoKey() {
        assertEquals("key", Claude.why(Claude.Refused("key")))
        assertEquals("keyRefused", Claude.why(UnauthorizedException.builder().headers(none).body(body("authentication_error", "invalid x-api-key")).build()))
    }
    /** The key is right then, so another one may not help. */
    @Test fun whatAKeyMayNotDoIsToldInTheWordsOfTheApi() {
        val why = Claude.why(PermissionDeniedException.builder().headers(none).body(body("permission_error", "Your API key may not use this model.")).build())
        assertTrue(why, "Your API key may not use this model." in why)
    }
}
