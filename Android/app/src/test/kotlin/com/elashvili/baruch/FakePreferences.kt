package com.elashvili.baruch

import android.content.SharedPreferences

/** What is remembered, in memory. `saved` stays when the app ends. */
class FakePreferences(val saved: MutableMap<String, Any?> = mutableMapOf()) : SharedPreferences, SharedPreferences.Editor {
    override fun getAll() = saved
    override fun getString(key: String, default: String?) = saved[key] as String? ?: default
    override fun getStringSet(key: String, default: MutableSet<String>?) = default
    override fun getInt(key: String, default: Int) = saved[key] as Int? ?: default
    override fun getLong(key: String, default: Long) = saved[key] as Long? ?: default
    override fun getFloat(key: String, default: Float) = saved[key] as Float? ?: default
    override fun getBoolean(key: String, default: Boolean) = saved[key] as Boolean? ?: default
    override fun contains(key: String) = key in saved
    override fun edit() = this
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun putString(key: String, value: String?) = apply { saved[key] = value }
    override fun putStringSet(key: String, value: MutableSet<String>?) = apply { saved[key] = value }
    override fun putInt(key: String, value: Int) = apply { saved[key] = value }
    override fun putLong(key: String, value: Long) = apply { saved[key] = value }
    override fun putFloat(key: String, value: Float) = apply { saved[key] = value }
    override fun putBoolean(key: String, value: Boolean) = apply { saved[key] = value }
    override fun remove(key: String) = apply { saved -= key }
    override fun clear() = apply { saved.clear() }
    override fun commit() = true
    override fun apply() {}
}
