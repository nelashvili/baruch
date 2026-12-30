package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class ModelTest {
    @Test fun onlyTheMainWorkFollowsTheChoice() {
        for ((_, picked) in Claude.MODELS) {
            assertEquals(Claude.HAIKU, Claude.model("small", picked))
            assertEquals(Claude.SONNET, Claude.model("matter", picked))
        }
        assertEquals(listOf(Claude.SONNET, Claude.OPUS, Claude.HAIKU), Claude.MODELS.map { Claude.model("main", it.second) })
    }

    @Test fun anUnknownChoiceIsTheDefault() = assertEquals(Claude.SONNET, Claude.model("main", "something older"))
}
