package com.elashvili.baruch

/**
 * Decides when a call is over, as the Mac app's CallEnd.swift does. The phone says plainly whether a call is on, so it waits
 * less. Times are in milliseconds.
 */
class CallEnd {
    private var wasOn = false
    private var quietSince: Long? = null
    private var isRefused = false
    /** When listening will stop. Null while the call goes on. */
    var endsAt: Long? = null
        private set

    fun update(isOn: Boolean, now: Long) {
        // Also after "Keep listening": the next call ends by itself again.
        if (isOn) { wasOn = true; quietSince = null; endsAt = null; isRefused = false; return }
        if (!wasOn || isRefused) return
        val since = quietSince ?: now.also { quietSince = it }
        if (endsAt == null && now - since >= QUIET) endsAt = now + NOTICE
    }

    fun keepListening() { isRefused = true; endsAt = null; quietSince = null }

    companion object { const val QUIET = 2_000L; const val NOTICE = 10_000L }
}
