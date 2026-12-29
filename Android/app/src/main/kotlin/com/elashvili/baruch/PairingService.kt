package com.elashvili.baruch

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.util.Log
import io.github.muntashirakon.adb.android.AdbMdns
import java.net.InetAddress
import java.net.NetworkInterface
import kotlin.concurrent.thread

/**
 * Pairs Baruch with its own phone. Settings hides the six-digit code as soon as the user leaves it, so the code is typed into
 * a notification on top of Settings.
 */
class PairingService : Service() {
    private var search: AdbMdns? = null
    @Volatile private var found: Pair<String, Int>? = null

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Pairing", NotificationManager.IMPORTANCE_HIGH))
        startForeground(ID, note("In Wireless debugging, tap \"Pair device with pairing code\"."), ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
        val code = intent?.let { RemoteInput.getResultsFromIntent(it) }?.getCharSequence(CODE)?.toString()?.filter(Char::isDigit)
        if (code != null) pair(code) else if (search == null) {
            search = AdbMdns(this, AdbMdns.SERVICE_TYPE_TLS_PAIRING) { host, port ->
                if (host == null || port <= 0) found = null
                else if (isThisDevice(host)) {
                    found = host.hostAddress!! to port
                    show(note("Type the six-digit code you see in Settings.", asksForCode = true))
                }
            }.also { it.start() }
        }
        return START_NOT_STICKY
    }

    private fun pair(code: String) {
        val (host, port) = found ?: return show(note("That code is no longer shown. Tap \"Pair device with pairing code\" again."))
        show(note("Pairing…"))
        thread {
            val helper = (application as BaruchApp).helper
            val text = try {
                helper.pair(host, port, code)
                val result = helper.ensureRunning()
                result.state.code?.let { Usage.problem(UsageArea.PAIRING, it, goesOn = false) }
                if (result.state == Helper.State.READY) "Baruch is paired and ready." else "Paired, but not ready yet: ${result.state} ${result.detail}"
            } catch (e: Exception) {
                Log.w(Helper.TAG, "Pairing failed", e)
                Usage.problem(UsageArea.PAIRING, UsageCode.PAIRING_FAILED, goesOn = false)
                show(note("That didn't work. Check the code and type it again.", asksForCode = found != null))
                return@thread
            }
            stopForeground(STOP_FOREGROUND_REMOVE)
            getSystemService(NotificationManager::class.java).notify(ID + 1, note(text, isOngoing = false))
            stopSelf()
        }
    }

    override fun onTimeout(startId: Int) = stopSelf()
    override fun onDestroy() { search?.stop() }

    private fun show(note: Notification) = getSystemService(NotificationManager::class.java).notify(ID, note)

    private fun note(text: String, asksForCode: Boolean = false, isOngoing: Boolean = true): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val builder = Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.note).setContentTitle("Pair Baruch").setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text)).setOngoing(isOngoing).setAutoCancel(!isOngoing).setContentIntent(open)
        if (asksForCode) {
            val reply = PendingIntent.getForegroundService(this, 1, Intent(this, PairingService::class.java), PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            builder.addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.note), "Enter code", reply)
                .addRemoteInput(RemoteInput.Builder(CODE).setLabel("Six-digit code").build()).build())
        }
        return builder.build()
    }

    /** Accepts only loopback or addresses bound to this device, never another phone on the LAN. */
    private fun isThisDevice(host: InetAddress): Boolean =
        host.isLoopbackAddress || runCatching { NetworkInterface.getByInetAddress(host) != null }.getOrDefault(false)

    companion object { private const val CHANNEL = "pairing"; private const val CODE = "code"; private const val ID = 1 }
}
