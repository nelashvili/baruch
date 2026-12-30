package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class NewsTest {
    @Test fun aFailedSaveIsNotCalledACallThatCannotBeShown() {
        fun title(json: String) = LibraryProblem.of(JSONObject(json))?.title
        assertEquals(null, title("""{"calls":[]}"""))
        assertEquals("Some calls can't be shown", title("""{"problem":"1 saved call couldn't be read."}"""))
        assertEquals("A call isn't saved yet", title("""{"problem":"This call couldn't be saved: No space left on device","unsaved":["A"]}"""))
    }
}
