package com.elashvili.baruch

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge

/** Shows one step of first-time setup, on a phone that is already set up: `--es step DEVELOPER`. */
class SetupActivity : ComponentActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        enableEdgeToEdge()
        for (name in listOf("development_settings_enabled", "adb_enabled", "adb_wifi_enabled"))
            android.util.Log.i(Helper.TAG, "$name: ${runCatching { android.provider.Settings.Global.getString(contentResolver, name) }}")
        val step = SetupStep.valueOf(intent.getStringExtra("step") ?: "WELCOME")
        setContent { BaruchTheme { SetupScreen(step) {} } }
    }
}
