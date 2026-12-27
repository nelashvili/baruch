package com.elashvili.baruch

import android.app.Application
import android.content.Context

class BaruchApp : Application() {
    override fun onCreate() {
        super.onCreate()
        if (helper.isPaired) KeepPaired.schedule(this)
    }

    val helper by lazy { Helper(this) }
    val models by lazy { Models(this) }
    val updater by lazy { Updater(this) }
    /** First used on the main thread. */
    val baruch by lazy { Baruch(this) }
}

val Context.app get() = applicationContext as BaruchApp
