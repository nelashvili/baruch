package com.elashvili.baruch

import android.os.SystemClock
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The code for calls, in Blood (core/phone.md). One thread owns it and its files. What the screen and Claude send waits in a queue, in the order it
 * came, so nobody waits for the disk. `tell` is called on that thread. The one in src/swift is the way back.
 */
class CallCore(private val tell: (String, Int, ByteArray) -> Unit) {
    private val queue = LinkedBlockingQueue<PhoneCore.() -> Unit>()

    fun setUp(folder: File, settings: JSONObject) {
        Thread({ run(folder, settings) }, "Baruch core").start()
    }

    fun perform(command: ByteArray) { queue.add { perform(command) } }
    fun reply(request: Int, reply: ByteArray) { queue.add { reply(request, reply) } }

    private fun run(folder: File, settings: JSONObject) {
        val core = PhoneCore(folder, settings, File(System.getProperty("java.io.tmpdir")!!), SystemClock::elapsedRealtime, warn = { Log.w(Helper.TAG, it) }, tell = tell)
        var isLoading = true
        while (true) {
            val wait = core.pass()
            // Saved calls are read when there is nothing else to do.
            val next = if (isLoading) queue.poll() else if (wait == null) queue.take() else queue.poll(wait, TimeUnit.MILLISECONDS)
            if (next != null) core.next() else if (isLoading) isLoading = core.load()
        }
    }

    companion object {
        /** Whether it knows private calls. The one in src/swift doesn't, and would give them to Claude. */
        const val KNOWS_PRIVATE = true
    }
}
