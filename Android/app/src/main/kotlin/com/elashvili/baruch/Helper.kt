package com.elashvili.baruch

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.elashvili.baruch.helper.Link
import com.elashvili.baruch.helper.Side
import io.github.muntashirakon.adb.AdbPairingRequiredException
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.SecureRandom
import kotlin.random.Random

/** Starts the helper that hears calls, and talks to it. Everything here waits, so call it off the main thread. */
class Helper(private val context: Context) {
    /** `advice` is for the user. */
    enum class State(val advice: String, val code: UsageCode? = null) {
        READY(""),
        NEEDS_DEVELOPER("Developer options are off, and Baruch can't hear calls without them. Open Baruch to turn them on.", UsageCode.NEEDS_DEVELOPER),
        NEEDS_PAIRING("Baruch isn't connected to the phone yet. Open Baruch to set it up.", UsageCode.NEEDS_PAIRING),
        NEEDS_WIFI("After a restart, Baruch needs Wi-Fi once. Connect to Wi-Fi, then try again.", UsageCode.NEEDS_WIFI),
        FAILED("Baruch couldn't get access to calls. Check that Developer options are still on in Settings, then try again.", UsageCode.HELPER_FAILED),
    }
    data class Result(val state: State, val detail: String = "")

    private val adb by lazy { AdbKey(context) }
    private val saved = context.getSharedPreferences("helper", Context.MODE_PRIVATE)
    private val secrets by lazy { Secrets(context) }
    private val resolver get() = context.contentResolver
    /** Changes with every install, so an update replaces the helper of the version before. */
    private val build = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime

    var isPaired: Boolean
        get() = saved.getBoolean("paired", false)
        private set(value) = saved.edit().putBoolean("paired", value).apply()

    private var wasJustPaired: Boolean
        get() = saved.getBoolean("wasJustPaired", false)
        set(value) = saved.edit().putBoolean("wasJustPaired", value).apply()

    /**
     * Off on every new phone. Wireless debugging is one of these options. From Android 17 on, apps are always told "off",
     * so there it is null: nobody knows.
     */
    val hasDeveloperOptions: Boolean? get() = when {
        Settings.Global.getInt(resolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1 -> true
        Build.VERSION.SDK_INT >= 37 -> null
        else -> false
    }

    private val maySwitch get() = context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED
    private var wireless: Boolean
        get() = Settings.Global.getInt(resolver, "adb_wifi_enabled", 0) == 1
        set(value) { Settings.Global.putInt(resolver, "adb_wifi_enabled", if (value) 1 else 0) }

    @Synchronized fun ensureRunning(): Result {
        if (runningBuild() == build) return Result(State.READY, "was already running")
        if (hasDeveloperOptions == false) return Result(State.NEEDS_DEVELOPER)
        if (!isPaired) return Result(State.NEEDS_PAIRING)
        if (!hasWifi()) return Result(State.NEEDS_WIFI)
        return connected { start(); Result(State.READY, "started") }
    }

    /** Uses the connection, so that Android doesn't forget it. */
    @Synchronized fun renew(): Result = when {
        !isPaired -> Result(State.NEEDS_PAIRING)
        !hasWifi() -> Result(State.NEEDS_WIFI)
        else -> connected { Result(State.READY, "renewed") }
    }

    private fun connected(work: () -> Result): Result {
        val switchedOn = !wireless && maySwitch
        try {
            if (switchedOn) wireless = true
            connect()
            return work()
        } catch (e: AdbPairingRequiredException) {
            isPaired = false
            return Result(State.NEEDS_PAIRING)
        } catch (e: Exception) {
            Log.w(TAG, "The helper didn't start", e)
            return Result(State.FAILED, e.message ?: e.javaClass.simpleName)
        } finally {
            runCatching { adb.disconnect() }
            // Also after pairing, for which the user switched it on.
            if ((switchedOn || wasJustPaired) && maySwitch) { wireless = false; wasJustPaired = false }
        }
    }

    fun pair(host: String, port: Int, code: String) {
        adb.pair(host, port, code)
        isPaired = true
        wasJustPaired = true
        KeepPaired.schedule(context)
    }

    private fun connect() {
        if (adb.isConnected) return
        // After it is switched on, adb needs a moment before it answers.
        var failure: Exception? = null
        repeat(3) {
            try { if (adb.connectTls(context, 8_000)) return } catch (e: AdbPairingRequiredException) { throw e } catch (e: Exception) { failure = e }
            Thread.sleep(500)
        }
        throw failure ?: IllegalStateException("adb didn't answer")
    }

    private fun start() {
        val secret = ByteArray(32).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
        val port = Random.nextInt(20_000, 32_000)
        check(secrets.setSync(SECRET_NAME, secret)) { "Could not save helper secret." }
        saved.edit().remove("secret").putInt("port", port).commit()
        // On its own: a line that also starts the helper would match, and end itself.
        shell("pkill -f 'helper[.]Daemon'; pm grant ${context.packageName} ${Manifest.permission.WRITE_SECURE_SETTINGS}; " +
            // The floating panel, which would otherwise take a trip to Settings.
            "appops set ${context.packageName} SYSTEM_ALERT_WINDOW allow; echo done")
        // adb writes every command to the phone's log, so the secret goes in as input.
        val output = shell(
            "read -r BARUCH_SECRET; export BARUCH_SECRET; CLASSPATH=${context.applicationInfo.sourceDir} setsid nohup " +
                "app_process / com.elashvili.baruch.helper.Daemon $port $build </dev/null >/dev/null 2>&1 & sleep 1; echo done", input = secret)
        repeat(20) {
            if (runningBuild() == build) return
            Thread.sleep(250)
        }
        error("The helper doesn't answer. $output")
    }

    /** Runs a command that ends by printing "done". */
    private fun shell(command: String, input: String? = null): String = adb.openStream("shell:$command").use { stream ->
        if (input != null) stream.openOutputStream().apply { write("$input\n".toByteArray()); flush() }
        val output = StringBuilder()
        val buffer = ByteArray(1024)
        val from = stream.openInputStream()
        try {
            while (!output.trimEnd().endsWith("done")) {
                val count = from.read(buffer)
                if (count < 0) break
                output.append(String(buffer, 0, count))
            }
        } catch (e: IOException) {
            if (output.isEmpty()) throw e  // The library reports a stream that ended as an error.
        }
        output.toString().replace(input ?: "\u0000", "").trim()
    }

    fun hasWifi(): Boolean {
        val networks = context.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION")
        return networks.allNetworks.any { networks.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true }
    }

    // MARK: Talking to it

    private class Connection(val socket: Socket, val input: DataInputStream, val output: DataOutputStream) : AutoCloseable {
        override fun close() = socket.close()
    }

    private fun open(): Connection {
        val secret = secrets[SECRET_NAME]?.also {
            if (saved.contains("secret")) saved.edit().remove("secret").apply()
        } ?: saved.getString("secret", null)?.also {
            if (secrets.setSync(SECRET_NAME, it)) saved.edit().remove("secret").commit()
        } ?: error("never started")
        val socket = Socket()
        try {
            socket.connect(InetSocketAddress("127.0.0.1", saved.getInt("port", 0)), 1_000)
            socket.soTimeout = 5_000
            val input = DataInputStream(socket.getInputStream().buffered(1 shl 14))
            val output = DataOutputStream(socket.getOutputStream())
            val key = ByteArray(32) { secret.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
            check(Link.greet(input, output, key, false)) { "Something else answers in the helper's place." }
            return Connection(socket, input, output)
        } catch (e: Exception) { socket.close(); throw e }
    }

    private fun runningBuild(): Long? = runCatching {
        open().use { it.output.writeByte(Link.PING); it.input.readLong() }
    }.getOrNull()

    /** The package of the app that has the call, if any. */
    fun caller(): String? = runCatching { open().use { it.output.writeByte(Link.WHO); it.input.readUTF() } }.getOrNull()?.takeIf(String::isNotEmpty)

    /** Gives each piece of sound (true is the user's own side, then the source's name) until `keepGoing` says no or the helper ends. */
    fun listen(kind: Side.Kind, keepGoing: () -> Boolean, onSound: (Boolean, String, ShortArray) -> Unit) = open().use { link ->
        link.output.writeByte(Link.LISTEN)
        link.output.writeUTF(kind.name)
        while (keepGoing()) {
            val isMe = link.input.readUnsignedByte() == 0
            val source = link.input.readUTF()
            onSound(isMe, source, ShortArray(link.input.readInt()) { link.input.readShort() })
        }
    }

    companion object {
        const val TAG = "Baruch"
        private const val CHANNEL = "connection"; private const val NOTE = 14; private const val SECRET_NAME = "helper-secret"

        fun tellToPair(context: Context) {
            val notes = context.getSystemService(NotificationManager::class.java)
            notes.createNotificationChannel(NotificationChannel(CHANNEL, "Connection to the phone", NotificationManager.IMPORTANCE_DEFAULT))
            notes.notify(NOTE, Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle("Baruch can't hear calls").setContentText("Tap to connect it to the phone again.")
                .setAutoCancel(true).setContentIntent(CallService.open(context)).build())
        }
    }
}
