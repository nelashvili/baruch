package com.elashvili.baruch

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.elashvili.baruch.Baruch.Listening
import kotlinx.coroutines.delay
import kotlin.concurrent.thread

class MainActivity : ComponentActivity() {
    /** What setup still needs. Looked at again whenever the user comes back from Settings. */
    private var step by mutableStateOf<SetupStep?>(null)
    private var opened by mutableStateOf<String?>(null)
    private var showsSettings by mutableStateOf(false)
    /** Back in setup, because the connection to the phone or a model is gone. */
    private var repairs by mutableStateOf(false)
    /** The user went on without answering. The next start asks again. */
    private var skipsUsage by mutableStateOf(false)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        enableEdgeToEdge()
        step = SetupStep.next(this).also(app.baruch::tellSetup)
        if (state == null) read(intent) else { opened = state.getString(CALL); showsSettings = state.getBoolean("settings"); skipsUsage = state.getBoolean("skipsUsage") }
        val baruch = app.baruch
        opened?.let(baruch::open)
        if (state == null) app.updater.begin()
        setContent {
            BaruchTheme {
                val messages = remember { SnackbarHostState() }
                LaunchedEffect(baruch.notice) { baruch.notice?.let { messages.showSnackbar(it); baruch.notice = null } }
                LaunchedEffect(baruch.choices.hidesFromSharing) {
                    if (baruch.choices.hidesFromSharing) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE) else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                // Pairing ends in a notification, and the models arrive on their own.
                LaunchedEffect(step) { while (step != null) { delay(1_000); look() } }
                // What was searched for, and how far down, when the user comes back from a call or Settings.
                val screens = rememberSaveableStateHolder()
                Box(Modifier.fillMaxSize()) {
                    val now = step
                    val isLive = baruch.listening.state == Listening.State.ON || baruch.listening.state == Listening.State.ENDING && baruch.live?.isOn == true
                    // A call that begins goes before whatever was open, and the next one starts with a new form.
                    // Not when only the phone was turned during it: Settings stay open then.
                    var wasLive by rememberSaveable { mutableStateOf(false) }
                    LaunchedEffect(isLive) {
                        if (!isLive) screens.removeState("live") else if (!wasLive) { showsSettings = false; close(); screens.removeState("home") }
                        wasLive = isLive
                    }
                    when {
                        baruch.asksAboutUsage && !skipsUsage && opened == null && !showsSettings && baruch.listening.state == Listening.State.OFF -> {
                            BackHandler { skipsUsage = true }; UsageQuestion { baruch.shareUsage(it); look() }
                        }
                        now != null && !isLive && (repairs || !baruch.choices.wasReady) -> { BackHandler(repairs) { repairs = false }; SetupScreen(now, ::look) }
                        opened != null -> { BackHandler { close() }; ReportScreen(opened!!, ::close) }
                        showsSettings -> { BackHandler { showsSettings = false }; SettingsScreen { showsSettings = false } }
                        // Its tab is still there after Settings.
                        isLive -> screens.SaveableStateProvider("live") { LiveScreen { showsSettings = true } }
                        else -> screens.SaveableStateProvider("home") { HomeScreen(now, { look(); repairs = step != null }, { showsSettings = true }) { open(it) } }
                    }
                    LossDialog()
                    SnackbarHost(messages, Modifier.align(Alignment.BottomCenter).safeDrawingPadding().padding(8.dp))
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); read(intent); opened?.let(app.baruch::open) }
    override fun onSaveInstanceState(state: Bundle) { super.onSaveInstanceState(state); state.putString(CALL, opened); state.putBoolean("settings", showsSettings); state.putBoolean("skipsUsage", skipsUsage) }
    override fun onResume() {
        super.onResume()
        app.baruch.isInFront(true)
        app.models.lookAtKeyboards()
        look()
        app.baruch.recordings.sweep()
        app.models.dropLeftovers()
        app.models.goOn()
        // So that a call begins without a wait, and is noticed at all.
        if (app.helper.isPaired) thread { app.helper.ensureRunning() }
    }

    override fun onStart() { super.onStart(); app.updater.cameBack(); app.baruch.opened() }
    override fun onStop() { super.onStop(); app.updater.left() }
    override fun onPause() { super.onPause(); app.baruch.isInFront(false) }

    private fun look() {
        step = SetupStep.next(this).also(app.baruch::tellSetup)
        if (step == null) { repairs = false; app.baruch.choices.wasReady = true }
    }
    private fun read(intent: Intent) { intent.getStringExtra(CALL)?.let { opened = it } }
    private fun open(call: String) { opened = call; app.baruch.open(call) }
    private fun close() { opened = null; app.baruch.open(null) }

    companion object { const val CALL = "call" }
}
