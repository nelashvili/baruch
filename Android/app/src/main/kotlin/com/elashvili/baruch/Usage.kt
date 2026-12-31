package com.elashvili.baruch

import org.json.JSONObject

// What Baruch can say about how it is used, as Usage.swift does on the Mac. The names are the same wherever both can tell it.
// docs/details.md lists them all, and a test compares.

/** A name from a list in the code. Only enums may have it. */
interface UsageName

/**
 * A number, yes or no, or a name from a list in the code. There is no way to make one from other text, so nothing that was
 * said, written or read can end up in it. Keep it that way.
 */
class UsageValue private constructor(val plain: Any) {
    companion object {
        fun flag(value: Boolean) = UsageValue(value)
        fun number(value: Int) = UsageValue(value)
        fun <T> name(value: T) where T : Enum<T>, T : UsageName = UsageValue(value.told)

        /** From the shared code, whose own type has the same rule. A text that isn't in its lists is left out. */
        fun shared(plain: Any?): UsageValue? = when (plain) {
            is Boolean, is Int -> UsageValue(plain)
            is String -> plain.takeIf { it in SHARED_NAMES }?.let(::UsageValue)
            else -> null
        }
    }
}

/** What the shared code can tell, from Usage.swift and CallTally.swift: a test on the Mac compares. */
val SHARED_NAMES = """
    app_opened ended_badly hebrew_offer hebrew_download setting_changed update call_started call_ended notes_written report_used past_call_opened
    search_used error first_time saved_calls hebrew_keyboard hebrew_model may_record_apps may_use_microphone provider signed_in step minutes setting on
    during_call app language seconds_to_start proactive looks_things_up searches_web translates_with_ai has_names has_background files ended length
    kept fell_behind answers_suggested answers_asked answers_failed lookups_accounts lookups_web lookups_files lookups_found lookups_failed
    translated problems requests tokens topics seconds retry action area code goes_on system system_code limit limit_phrase limit_flagged knows_reset 0 1_to_5 6_to_20 over_20 start sound speech
    saving account notes live_notes answer lookup translation names briefing no_recording_permission no_microphone_permission no_microphone
    microphone_not_started no_display app_not_running app_quit no_sound unsupported_format apple_speech_unavailable words_lost whisper_missing
    whisper_not_started whisper_stopped whisper_clip_failed no_port hebrew_fell_back model_not_downloaded model_damaged not_installed not_signed_in key_refused
    usage_limit timed_out unavailable wrong_format no_answer command_not_started login_not_read tools_not_limited hooks_off tools_not_listed
    not_kept_apart no_connection overloaded server_error request_refused too_long no_model missing unreadable folder unsupported too_big no_text scanned locked keys too_many call_not_saved
    calls_not_read call_not_deleted export_failed damaged not_genuine wrong_version needs_newer_macos not_replaced other screen_capture audio_video
    network posix status user by_itself baruch_quit problem under_5_min 5_to_15_min 15_to_30_min 30_to_60_min over_60_min
    five_hour weekly one_model spending unknown spend_limit budget credit_balance usage_credits session_limit weekly_limit model_limit hit_limit rate_limit quota http_status none
    1_to_25 26_to_100 101_to_300 over_300 under_100k 100k_to_500k 500k_to_2m over_2m
""".split(Regex("\\s+")).filter(String::isNotEmpty).toSet()

val Enum<*>.told get() = name.lowercase()

enum class UsageEvent : UsageName { APP_OPENED, ENDED_BADLY, SETUP, MODELS_DOWNLOAD, SETTING_CHANGED, UPDATE, CALL_STARTED, REPORT_USED, PAST_CALL_OPENED, SEARCH_USED, ERROR }

enum class UsageKey : UsageName {
    FIRST_TIME, SAVED_CALLS, HEBREW_KEYBOARD, HEBREW_MODEL, SIGNED_IN, SETUP_STEP, AGAIN, REASON, DURING_CALL, STEP, MINUTES, SETTING, ON,
    APP, LANGUAGE, PROACTIVE, LOOKS_THINGS_UP, SEARCHES_WEB, TRANSLATES_WITH_AI, HAS_NAMES, HAS_BACKGROUND, FILES, SECONDS_TO_START, PROBLEMS,
    ACTION, AREA, CODE, GOES_ON,
}

enum class UsageStep : UsageName { STARTED, FINISHED, FAILED, FOUND, INSTALLED }
enum class UsageArea : UsageName { START, PAIRING, MODELS, SOUND, SPEECH, FILES, SAVING, UPDATE, ACCOUNT, REQUEST }

/** Every failure Baruch knows. The words shown for one can hold names or what an AI wrote, so only this is ever told. */
enum class UsageCode : UsageName {
    PHONE_TOO_OLD, MODELS_MISSING, NEEDS_DEVELOPER, NEEDS_PAIRING, NEEDS_WIFI, HELPER_FAILED, NO_CALL,
    PAIRING_FAILED, NOT_STARTED, NO_SPACE, CONNECTION_LOST, SERVER_REFUSED, DAMAGED, NOT_SAVED, HEBREW_NOT_PREPARED,
    NO_SOUND, RECORDING_STOPPED, MODEL_DAMAGED, MODELS_NOT_LOADED, WORDS_LOST,
    UNSUPPORTED, TOO_BIG, UNREADABLE, LOCKED, NEEDS_NEWER_ANDROID, RECORDING_NOT_SAVED, EXPORT_FAILED,
    NOT_GENUINE, WRONG_VERSION, NOT_REPLACED, KEY_REFUSED, NO_CONNECTION, TOO_MANY_REQUESTS, OVERLOADED, REQUEST_REFUSED, DECLINED, TOO_LONG, TIMED_OUT, OTHER,
}

enum class UsageSetting : UsageName {
    PROACTIVE, LOOKS_THINGS_UP, SEARCHES_WEB, TRANSLATES_WITH_AI, SHOWS_PANEL, HIDES_FROM_SHARING, ASKS_WHEN_CALL_BEGINS, TELLS_VOICES_APART, UPDATES_AUTOMATICALLY, KEEPS_SOUND, UNDERSTANDS_HEBREW, AI_KEY,
}
enum class UsageAction : UsageName { COPY, SHARE, EXPORT, DELETE, RETRY, SHARE_RECORDING, EXPORT_RECORDING, KEEP_RECORDING, DELETE_RECORDING }

/** The apps that are told apart. Any other is only "other". */
enum class UsageApp : UsageName {
    PHONE, WHATSAPP, GOOGLE_MEET, ZOOM, TEAMS, SLACK, WEBEX, BROWSER, OTHER, MICROPHONE;

    companion object {
        fun of(caller: String?) = when (caller) {
            "com.google.android.dialer", "com.android.server.telecom", "com.android.phone", "com.samsung.android.dialer", "android" -> PHONE
            "com.whatsapp", "com.whatsapp.w4b" -> WHATSAPP
            "com.google.android.apps.tachyon", "com.google.android.apps.meetings" -> GOOGLE_MEET
            "us.zoom.videomeetings" -> ZOOM
            "com.microsoft.teams" -> TEAMS
            "com.Slack" -> SLACK
            "com.cisco.webex.meetings" -> WEBEX
            "com.android.chrome", "org.mozilla.firefox", "com.sec.android.app.sbrowser", "com.microsoft.emmx", "com.brave.browser" -> BROWSER
            else -> OTHER
        }
    }
}

enum class UsageLanguage : UsageName {
    AUTOMATIC, ENGLISH, HEBREW, OTHER;
    companion object { fun of(chosen: String) = entries.find { it.told == chosen } ?: OTHER }
}

/** How many, roughly. The exact number could help tell a call or a person from others. */
fun amount(count: Int) = UsageValue.shared(when { count == 0 -> "0"; count <= 5 -> "1_to_5"; count <= 20 -> "6_to_20"; else -> "over_20" })!!

/** Where the app tells what happened. From any thread. It goes nowhere unless `report` is set. */
object Usage {
    /** The event's name, and its values by name. */
    @Volatile var report: (String, Map<String, UsageValue>) -> Unit = { _, _ -> }
    /** What went wrong in the current call, each told once: some failures come back every second. */
    private val told = HashSet<Pair<UsageArea, UsageCode>>()
    val problemCount get() = synchronized(told) { told.size }

    fun tell(event: UsageEvent, vararg values: Pair<UsageKey, UsageValue>) = report(event.told, values.associate { (key, value) -> key.told to value })
    fun used(action: UsageAction) = tell(UsageEvent.REPORT_USED, UsageKey.ACTION to UsageValue.name(action))
    /** Settings can be opened during a call too. */
    @Volatile var isInCall: () -> Boolean = { false }
    fun changed(setting: UsageSetting, isOn: Boolean, duringCall: Boolean = isInCall()) =
        tell(UsageEvent.SETTING_CHANGED, UsageKey.SETTING to UsageValue.name(setting), UsageKey.ON to UsageValue.flag(isOn), UsageKey.DURING_CALL to UsageValue.flag(duringCall))

    /** Before each call, so what failed in the last one counts again. */
    fun forgetProblems() = synchronized(told) { told.clear() }

    /** `goesOn` is whether what the user was doing carried on. */
    fun problem(area: UsageArea, code: UsageCode, goesOn: Boolean = true) {
        if (synchronized(told) { told.add(area to code) }) tell(UsageEvent.ERROR, UsageKey.AREA to UsageValue.name(area), UsageKey.CODE to UsageValue.name(code), UsageKey.GOES_ON to UsageValue.flag(goesOn))
    }

    /** What the shared code told: see Bridge.swift. `more` is what only Kotlin knows of it. */
    fun shared(json: JSONObject, more: Map<UsageKey, UsageValue> = emptyMap()) {
        val name = json.getString("name").takeIf { UsageValue.shared(it) != null } ?: return
        val values = json.getJSONObject("values")
        report(name, values.keys().asSequence().filter { it in SHARED_NAMES }.mapNotNull { key -> UsageValue.shared(values.get(key))?.let { key to it } }.toMap() + more.mapKeys { it.key.told })
    }
}

/** A failure that knows its code. Its message is for the user. `mayPass` is whether trying again later may help. */
class Failed(message: String, val code: UsageCode, val mayPass: Boolean = false) : java.io.IOException(message)
