package com.elashvili.baruch

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Makes the call going on private, and makes sure of it: the shared code skips what goes wrong in it again and again. Meanwhile nothing new is sent
 * to Claude. `isSettled` is whether the call says that it is private, or is over. On the main thread.
 */
class MakingPrivate(private val send: () -> Unit, private val isSettled: () -> Boolean, private val hold: (Boolean) -> Unit, private val after: (Long, () -> Unit) -> Unit) {
    /** The user has to know. */
    var hasFailed by mutableStateOf(false); private set
    /** Counts up, so that what was to happen after an earlier one doesn't. */
    private var run = 0

    fun begin() {
        hasFailed = false
        val mine = ++run
        hold(true)
        send()
        after(PATIENCE) {
            if (mine != run) return@after
            if (isSettled()) return@after isDone()
            send()
            after(PATIENCE) { if (mine == run) { val isSettled = isSettled(); isDone(); hasFailed = !isSettled } }
        }
    }
    /** It says so, or a new call begins. */
    fun isDone() { run++; hasFailed = false; hold(false) }

    companion object { const val PATIENCE = 1_000L }
}
