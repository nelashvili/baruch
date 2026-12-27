package com.elashvili.baruch

import com.elashvili.baruch.CallLanguage.ENGLISH
import com.elashvili.baruch.CallLanguage.HEBREW
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LanguageTest {
    /** What the models really gave for pieces of a test call. */
    @Test fun tellsTheLanguagesOfARealCallApart() {
        val call = LanguageDetector()
        assertEquals(HEBREW, call.decide("Yeah.", 0.472f) { 0.054f })
        assertEquals(ENGLISH, call.decide("Already on call, so the one just started it.", 0.925f) { 0.689f })
        assertEquals(HEBREW, call.decide("Has Dennis Ad?", 0.415f) { 0.019f })
        assertEquals(HEBREW, call.decide("The move angle is", 0.496f) { 0.628f })
        assertEquals(ENGLISH, call.decide("I don't know. Tough in English.", 0.928f) { 0.804f })
        assertEquals(HEBREW, call.decide("There you go. So the bleed.", 0.628f) { 0.158f })
        assertEquals(HEBREW, call.decide("Introduction to Bell Bangit by speaker.", 0.706f) { 0.016f })
        assertEquals(ENGLISH, call.decide("Okay, thank you so much.", 0.945f) { 0.923f })
    }

    @Test fun nothingHeardInEnglishIsHebrew() = assertEquals(HEBREW, LanguageDetector().decide("", 0f) { 0.95f })

    @Test fun asksForASecondOpinionOnlyInDoubt() {
        fun asked(text: String, sureness: Float): Boolean {
            var asked = false
            LanguageDetector().decide(text, sureness) { asked = true; 0f }
            return asked
        }
        assertFalse(asked("", 0f))
        assertFalse(asked("I don't know. Tough in English.", 0.93f))
        assertTrue(asked("There you go.", 0.63f))
    }

    @Test fun aTermInEnglishStaysPartOfTheHebrew() {
        val call = LanguageDetector()
        call.decide("", 0f) { 0f }
        assertEquals(HEBREW, call.decide("Pull request.", 0.95f) { 0.9f })
        assertEquals(ENGLISH, call.decide("Let's look at it.", 0.95f) { 0.9f })
    }

    @Test fun anUnclearWordStaysInTheLanguageOfTheCall() {
        val call = LanguageDetector()
        assertEquals(HEBREW, call.decide("Right.", 0.8f) { 0.3f })
        assertEquals(ENGLISH, LanguageDetector().decide("Right.", 0.8f, hint = ENGLISH) { 0.3f })
    }

    /** It could also be a strong accent, when English is expected. */
    @Test fun unclearSpeechCountsAsTheEnglishExpectedUntilSomeoneSpeaksHebrew() {
        assertEquals(HEBREW, LanguageDetector().decide("We could start on Monday.", 0.7f) { 0.4f })
        val call = LanguageDetector(expected = ENGLISH)
        assertEquals(ENGLISH, call.decide("We could start on Monday.", 0.7f) { 0.4f })
        assertEquals(HEBREW, call.decide("", 0f) { 0f })
        assertEquals(HEBREW, call.decide("We could start on Monday.", 0.7f) { 0.4f })
        assertEquals(HEBREW, LanguageDetector(expected = ENGLISH).decide("We could start on Monday.", 0.7f, hint = HEBREW) { 0.4f })
    }

    @Test fun hebrewIsHeardInACallExpectedToBeInEnglishAndTheOtherWayAround() {
        assertEquals(HEBREW, LanguageDetector(expected = ENGLISH).decide("The move angle is", 0.496f) { 0.1f })
        assertEquals(ENGLISH, LanguageDetector(expected = HEBREW).decide("Okay, thank you so much.", 0.945f) { 0.923f })
    }

    @Test fun dropsThanksThatNobodySaid() {
        for (text in listOf("תודה רבה.", " תודה רבה!", "Thank you.")) assertTrue(WhisperText.isMadeUp(text))
        for (text in listOf("תודה רבה, נדבר מחר בעשר.", "כן.")) assertFalse(WhisperText.isMadeUp(text))
    }

    @Test fun cutsAWordSaidOverAndOver() {
        assertEquals("לה לה וכאילו עושה לך", WhisperText.withoutLoops("לה לה לה לה לה לה וכאילו עושה לך"))
        assertEquals("כן, כן,", WhisperText.withoutLoops("כן, כן, כן, כן, כן."))
        assertEquals("very very good", WhisperText.withoutLoops("very very good"))
    }
}
