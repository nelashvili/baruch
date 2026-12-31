package com.elashvili.baruch

import android.app.Application
import android.content.Context

class BaruchApp : Application() {
    override fun onCreate() {
        super.onCreate()
        UsageLog.begin(this)
        if (helper.isPaired) KeepPaired.schedule(this)
    }

    val helper by lazy { Helper(this) }
    /** First used on the main thread. */
    val models by lazy { Models(this, { baruch.choices.language == "hebrew" }, { baruch.choices.wasReady }, { baruch.choices.understandsHebrew }) { baruch.choices.wantsNotesModel } }
    val usage by lazy { UsageLog.of(this) }
    val updater by lazy { Updater(this) }
    /** First used on the main thread. */
    val baruch by lazy { Baruch(this) }
}

val Context.app get() = applicationContext as BaruchApp
