package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class NewsTest {
    /** Its own direction ends with it, or "1 min · Zoom" after a Hebrew date becomes "min · Zoom 1". */
    @Test fun aHebrewDateDoesNotTurnWhatIsBesideIt() {
        val before = java.util.Locale.getDefault()
        try {
            java.util.Locale.setDefault(java.util.Locale.forLanguageTag("he-IL"))
            val line = "${date(java.time.Instant.ofEpochSecond(1_798_644_368))} · 1 min · Zoom"
            val directions = java.text.Bidi(line, java.text.Bidi.DIRECTION_DEFAULT_LEFT_TO_RIGHT)
            assertEquals(line, 0, directions.baseLevel)
            assertEquals(line, 0, directions.getLevelAt(line.indexOf("1 min")))
        } finally { java.util.Locale.setDefault(before) }
    }
    @Test fun aFailedSaveIsNotCalledACallThatCannotBeShown() {
        fun title(json: String) = LibraryProblem.of(JSONObject(json))?.title
        assertEquals(null, title("""{"calls":[]}"""))
        assertEquals("Some calls can't be shown", title("""{"problem":"1 saved call couldn't be read."}"""))
        assertEquals("A call isn't saved yet", title("""{"problem":"This call couldn't be saved: No space left on device","unsaved":["A"]}"""))
    }
}
