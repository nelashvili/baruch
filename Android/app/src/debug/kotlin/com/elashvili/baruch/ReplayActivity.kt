package com.elashvili.baruch

import android.app.Activity
import android.os.Bundle
import android.util.Log
import android.view.WindowManager
import android.widget.ScrollView
import android.widget.TextView
import java.io.File
import kotlin.concurrent.thread

/**
 * Plays recordings into the live transcriber as if they were a call, to test it without one. Put me.wav and them.wav
 * (16 kHz mono) in the app's files/replay folder. Writes what it heard, and how late, to replay/result.txt.
 */
class ReplayActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val view = TextView(this).apply { setPadding(48, 200, 48, 48) }
        setContentView(ScrollView(this).apply { addView(view) })
        thread {
            val folder = File(filesDir, "replay")
            val result = File(folder, "result.txt").apply { writeText("") }
            fun note(text: String) { synchronized(result) { result.appendText("$text\n") }; runOnUiThread { view.append("$text\n\n") } }
            try {
                val opened = System.nanoTime()
                fun seconds() = (System.nanoTime() - opened) / 1e9
                var began = 0.0
                val transcriber = LiveTranscriber(load = {
                    Speech(File(filesDir, "models")).also { note("loaded in %.1f s".format(seconds())) }
                }) { note("%6.1f-%5.1f  late %4.1f  %s %s: %s".format(it.began, it.ended, seconds() - began - it.ended, it.language, if (it.isMe) "me" else "them", it.text)) }
                val sides = listOf(true to "me", false to "them").map { (isMe, name) -> isMe to samples(File(folder, "$name.wav")) }
                began = seconds()
                val step = ClipCutter.RATE / 10
                for (at in 0..<sides.maxOf { it.second.size } step step) {
                    for ((isMe, sound) in sides) if (at < sound.size) transcriber.add(isMe, sound.copyOfRange(at, minOf(at + step, sound.size)))
                    val ahead = (at + step).toDouble() / ClipCutter.RATE - (seconds() - began)
                    if (ahead > 0) Thread.sleep((ahead * 1000).toLong())
                }
                transcriber.finish()
                note("done in %.1f s, %d failures".format(seconds() - began, transcriber.failures))
            } catch (e: Exception) { Log.e(Helper.TAG, "Replay", e); note("FAILED $e") }
        }
    }

    private fun samples(file: File): ShortArray {
        val bytes = file.readBytes()
        val from = String(bytes, 0, 200, Charsets.ISO_8859_1).indexOf("data") + 8
        return ShortArray((bytes.size - from) / 2) { ((bytes[from + it * 2].toInt() and 0xff) or (bytes[from + it * 2 + 1].toInt() shl 8)).toShort() }
    }
}
