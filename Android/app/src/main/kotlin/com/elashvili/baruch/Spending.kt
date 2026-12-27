package com.elashvili.baruch

import android.content.SharedPreferences
import java.time.YearMonth

/** What Claude cost this month, worked out from the tokens at list prices, and the most it may cost. */
class Spending(private val saved: SharedPreferences, private val month: () -> String = { YearMonth.now().toString() }) {
    var limit: Double
        get() = saved.getFloat("limit", 20f).toDouble()
        set(value) = saved.edit().putFloat("limit", value.toFloat()).apply()

    val spent: Double get() = if (saved.getString("month", null) == month()) saved.getFloat("spent", 0f).toDouble() else 0.0
    val isOver: Boolean get() = spent >= limit

    @Synchronized fun add(usd: Double) {
        val total = spent + usd
        saved.edit().putString("month", month()).putFloat("spent", total.toFloat()).apply()
    }

    companion object {
        /** In dollars, from Anthropic's price list of December 2026. A model that isn't in it counts as the dearest one used here. */
        fun cost(model: String, input: Long, cacheWrites: Long, cacheReads: Long, output: Long, searches: Long): Double {
            val prompt = input + cacheWrites + cacheReads
            val (perInput, perOutput, perRead) = when {
                model.startsWith("claude-haiku-5-5") -> if (prompt > 100_000) Triple(0.5, 2.5, 0.05) else Triple(0.1, 0.5, 0.01)
                model.startsWith("claude-sonnet-5") -> Triple(2.0, 10.0, 0.2)
                else -> Triple(5.0, 25.0, 0.5).takeIf { !model.startsWith("claude-opus-5-6") && !model.startsWith("claude-opus-5-5") } ?: Triple(4.0, 20.0, 0.2)
            }
            return (input * perInput + cacheWrites * perInput * 1.25 + cacheReads * perRead + output * perOutput) / 1_000_000 + searches * 0.01
        }
    }
}
