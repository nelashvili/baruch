package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class PastCallsTest {
    private val folder = Files.createTempDirectory("calls").toFile().apply { deleteOnExit() }
    private fun save(id: String, title: String, said: String, began: Int) = java.io.File(folder, "$id.json").writeText(
        """{"id":"$id","title":"$title","began":$began,"appName":"Zoom","participants":["Dana"],"final":{"summary":"About $title","tasks":[{"task":"Pay"}]},"transcript":[{"isMe":false,"name":"Dana","text":"$said"}]}""")

    @Test fun findsWordsAndLeavesOutTheCallGoingOn() {
        save("A", "Posters", "The invoice is 340 dollars", 820000000); save("B", "Lunch", "See you at noon", 820000100); save("NOW", "Now", "What was the invoice?", 820000200)
        val calls = PastCalls(folder) { "NOW" }
        val found = calls.search(listOf("invoice"))
        assertTrue(found, "Dana: The invoice is 340 dollars" in found && "task: Pay" in found)
        assertFalse(found, "Lunch" in found || "What was" in found)
        assertTrue(calls.search(emptyList()).startsWith("Lunch"))
        assertEquals("No calls.", calls.search(listOf("zebra")))
    }

    /** Claude reads whatever this finds. */
    @Test fun aPrivateCallIsNeverFound() {
        save("A", "Posters", "The invoice is 340 dollars", 820000000)
        java.io.File(folder, "P.json").writeText("""{"id":"P","isPrivate":true,"title":"PRIVOTTER","began":830000000,"participants":["Dana"],"transcript":[{"isMe":false,"text":"The invoice is PRIVOTTER"}]}""")
        val calls = PastCalls(folder) { null }
        for (words in listOf(listOf("invoice"), listOf("PRIVOTTER"), listOf("Dana"), emptyList())) assertFalse("$words", "PRIVOTTER" in calls.search(words))
        assertTrue("Posters" in calls.search(emptyList()))
    }
}
