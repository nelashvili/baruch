package com.elashvili.baruch

import android.content.Context
import android.view.inputmethod.InputMethodManager

/** Whether this person probably speaks Hebrew: only then is its model, two thirds of the download, part of setting up. */
object HebrewUse {
    fun isLikely(context: Context) = hasKeyboard(context) || context.resources.configuration.locales.let { all -> List(all.size()) { all[it].language } }.any(::isHebrew)

    /** A keyboard that is switched on, also when another is in use. */
    fun hasKeyboard(context: Context): Boolean = runCatching {
        val keyboards = context.getSystemService(InputMethodManager::class.java)
        keyboards.enabledInputMethodList.any { keyboard -> keyboards.getEnabledInputMethodSubtypeList(keyboard, true).any { isHebrew(it.languageTag) || @Suppress("DEPRECATION") isHebrew(it.locale) } }
    }.getOrDefault(false)

    /** From "he", "he-IL" or "iw_IL": Android still uses the old code in places. */
    fun isHebrew(tag: String) = tag.split('-', '_').first().lowercase() in setOf("he", "iw")
}
