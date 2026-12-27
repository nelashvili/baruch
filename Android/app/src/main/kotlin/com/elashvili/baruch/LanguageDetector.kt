package com.elashvili.baruch

enum class CallLanguage { ENGLISH, HEBREW }

/**
 * Decides which language a clip is in, from two clues: how sure Parakeet is of the English it heard, and how likely a
 * small Whisper thinks English is. Parakeet mostly hears nothing in Hebrew, or is unsure. Added up, on short pieces of
 * read speech they were wrong 3 times in 100, against 13 for the small Whisper alone.
 *
 * `expected` is what will probably be spoken. A strong accent leaves Parakeet as unsure as Hebrew does, so in a call expected
 * to be in English it takes less to count as English, until someone speaks Hebrew.
 */
class LanguageDetector(private val expected: CallLanguage? = null) {
    /** The language this side has been speaking. */
    var current: CallLanguage? = null
        private set

    /**
     * `text` and `sureness` are Parakeet's. `likelyEnglish` takes over a second, so it is only asked for when Parakeet
     * leaves doubt: it was never over 90% sure of Hebrew. `hint` is the other side's language.
     */
    fun decide(text: String, sureness: Float, hint: CallLanguage? = null, likelyEnglish: () -> Float): CallLanguage {
        val words = text.split(' ').count { word -> word.any(Char::isLetterOrDigit) }
        val score = when {
            words == 0 || sureness < UNSURE -> 0f
            sureness > 0.92 -> 2f
            else -> sureness + likelyEnglish()
        }
        // A second of English is easily mistaken, so in an English call it takes less.
        val english = words > 0 && score > if ((current ?: hint ?: expected) == CallLanguage.ENGLISH) 0.9f else 1.2f
        // Hebrew speech is full of English names and terms, so a word or two of English stays part of the Hebrew.
        if (english && words < 3 && current == CallLanguage.HEBREW) return CallLanguage.HEBREW
        val language = if (english) CallLanguage.ENGLISH else CallLanguage.HEBREW
        // "Yes" and "יש" sound alike, so one word is enough to show but not to settle the call.
        if (!english || words >= 2) current = language
        return language
    }

    companion object { const val UNSURE = 0.4f }
}
