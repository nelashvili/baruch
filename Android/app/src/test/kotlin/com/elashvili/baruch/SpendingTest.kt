package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class SpendingTest {
    private fun cost(model: String, input: Long = 0, output: Long = 0, searches: Long = 0) = Spending.cost(model, input, 0, 0, output, searches)
    @Test fun listPrices() {
        assertEquals(24.0, cost("claude-opus-5-6", 1_000_000, 1_000_000), 1e-9)
        assertEquals(12.0, cost("claude-sonnet-5-6", 1_000_000, 1_000_000), 1e-9)
        assertEquals(0.01 + 0.005, cost("claude-haiku-5-5", 100_000, 10_000), 1e-9)
        assertEquals("A long prompt costs Haiku more", 0.1 + 0.025, cost("claude-haiku-5-5", 200_000, 10_000), 1e-9)
        assertEquals("An unknown stand-in counts as dear", 30.0, cost("claude-opus-4-8", 1_000_000, 1_000_000), 1e-9)
        assertEquals(0.02, cost("claude-opus-5-6", searches = 2), 1e-9)
    }
}
