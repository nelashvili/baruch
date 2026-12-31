package com.elashvili.baruch

import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File

/** The code for calls as it was before core/phone.md: in Swift (Android/shared), for `./gradlew -PcallsInSwift`. */
class CallCore(private val tell: (String, Int, ByteArray) -> Unit) {
    private val main = Handler(Looper.getMainLooper())

    /** On the main thread. */
    fun setUp(folder: File, settings: JSONObject) {
        attach()
        perform(JSONObject().put("kind", "setUp").put("folder", folder.path).put("settings", settings).toString().toByteArray())
    }

    fun perform(command: ByteArray) { if (Looper.myLooper() == Looper.getMainLooper()) send(command) else main.post { send(command) } }
    fun reply(request: Int, reply: ByteArray) = answer(request, reply)

    /** Called from Swift, on any thread. */
    @Suppress("unused") private fun receive(kind: String, id: Int, body: ByteArray) = tell(kind, id, body)

    private external fun attach()
    private external fun send(command: ByteArray)
    private external fun answer(request: Int, reply: ByteArray)

    companion object {
        /** It would give a private call to Claude, so with it there are none. */
        const val KNOWS_PRIVATE = false
        init { System.loadLibrary("BaruchBridge") }
    }
}
