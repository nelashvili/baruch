package com.elashvili.baruch

import android.content.SharedPreferences
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** What the user chose, remembered. The names and defaults are the Mac app's. */
class Choices(private val saved: SharedPreferences) {
    var userName by text("userName", "")
    /** "automatic", "english" or "hebrew". */
    /** Of the notes. Automatic is the one most of the call is in. */
    var language by text("language", "automatic")
    var isProactive by flag("proactiveMode", true)
    /** One of Claude.MODELS. It stays while calls are private, for whoever comes back to it and for calls that aren't. */
    var model by text("model", "sonnet")
    /** For the next call. One that is over keeps its own mark. */
    var isPrivate by flag("privateCalls", false)
    /** What is picked under "Notes and answers": one of Claude.MODELS, or PRIVATE. */
    var pick: String
        get() = if (isPrivate) PRIVATE else model
        set(value) { isPrivate = value == PRIVATE; if (!isPrivate) model = value }
    /** The user said yes to the download of the model for private notes. */
    var wantsNotesModel by flag("wantsNotesModel", false)
    /** Over what the user asked for the speech models, until they are there: "wifi" or "any". Empty if they didn't. AfterRestart reads it by its name too. */
    var fetchesModels by text("fetchesModels", "")
    /** How long that model last took for a whole part of a call, or 0. */
    var secondsForPart by number("secondsForPart", 0)
    var looksThingsUp by flag("looksThingsUp", true)
    var searchesWeb by flag("searchesWeb", true)
    var translatesCalls by flag("translatesWithAssistant", true)
    var writesBriefing by flag("briefsBeforeCall", true)
    var tellsVoicesApart by flag("tellsVoicesApart", true)
    /** The guests of the meeting that is on help to tell who is speaking. Off until the user wants it. */
    var usesCalendarNames by flag("usesCalendarNames", false)
    /** That was offered once. */
    var offeredCalendarNames by flag("offeredCalendarNames", false)
    var hidesFromSharing by flag("hidesFromSharing", true)
    var asksWhenCallBegins by flag("asksWhenCallBegins", true)
    /** In minutes after a call. Its recording is then deleted, unless the user kept it. */
    var keepsSoundFor by number("keepsSoundFor", 10)
    var showsPanel by flag("showsPanel", true)
    var updatesAutomatically by flag("updatesAutomatically", true)
    /** Null until the user answered. UsageLog reads it by its name too. */
    var sharesUsage by answer("sharesUsage")
    /** Someone without a Hebrew keyboard asked for the Hebrew model. */
    var understandsHebrew by flag("understandsHebrew", false)
    /** A call had Hebrew in it, and there was no model to write it down. */
    var heardHebrew by flag("heardHebrew", false)
    /** The user said that it wasn't Hebrew, or that they don't need it. */
    var saidNoToHebrew by flag("saidNoToHebrew", false)
    /** The version Android last wanted the user's word for. It is asked once; after that only the button installs it. */
    var askedAboutUpdate by text("askedAboutUpdate", "")
    /** Android's number for the last installation begun. */
    var updateSession by number("updateSession", -1)

    /** First-time setup: whether the user has seen what Baruch does, and chose to go on without a key. */
    var hasBegun by flag("hasBegun", false)
    /** The user said so, where Android doesn't. */
    var hasDeveloperOptions by flag("hasDeveloperOptions", false)
    /** Setup was finished once, so past calls can be seen whatever stops working later. */
    var wasReady by flag("wasReady", false)
    var goesWithoutKey by flag("goesWithoutKey", false)
    /** For `Usage`: Baruch was opened before, and the step of setup that was last told. */
    var openedBefore by flag("openedBefore", false)
    var toldStep by text("toldStep", "")

    private fun flag(key: String, default: Boolean) = Choice(mutableStateOf(saved.getBoolean(key, default))) { saved.edit().putBoolean(key, it).apply() }
    private fun answer(key: String) = Choice(mutableStateOf(if (saved.contains(key)) saved.getBoolean(key, false) else null)) { if (it != null) saved.edit().putBoolean(key, it).apply() }
    private fun number(key: String, default: Int) = Choice(mutableStateOf(saved.getInt(key, default))) { saved.edit().putInt(key, it).apply() }
    private fun text(key: String, default: String) = Choice(mutableStateOf(saved.getString(key, default)!!)) { saved.edit().putString(key, it).apply() }

    companion object {
        const val PRIVATE = "private"
        /** What is shown, and what `pick` remembers. The code for calls of before knows no private ones. */
        fun picks(canBePrivate: Boolean) = Claude.MODELS + if (canBePrivate) listOf("Private, on this phone" to PRIVATE) else emptyList()
    }

    private class Choice<T>(private val state: MutableState<T>, private val save: (T) -> Unit) : ReadWriteProperty<Any?, T> {
        override fun getValue(thisRef: Any?, property: KProperty<*>) = state.value
        override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) { state.value = value; save(value) }
    }
}
