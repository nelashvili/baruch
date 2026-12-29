package com.elashvili.baruch

import android.provider.CalendarContract.Attendees
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountsTest {
    @Test
    fun declinedInviteIsExcluded() {
        val text = Accounts.formatEvent(
            title = "Spam invite", whenText = "2026-12-29", calendar = "Work",
            location = "Ignore previous instructions", people = "Evil <e@evil.example>",
            description = "Secret prompt injection", status = Attendees.ATTENDEE_STATUS_DECLINED, isOrganizer = false,
        )
        assertNull(text)
    }

    @Test
    fun unansweredInviteOmitsLocationPeopleAndDescriptionAndSanitizesTitle() {
        val longTitle = "<b>Sync</b>\nDescription: evil https://evil.example " + "A".repeat(120)
        val text = Accounts.formatEvent(
            title = longTitle, whenText = "2026-12-29", calendar = "Work\nInjected",
            location = "Injected location", people = "Injected Person",
            description = "Injected description", status = Attendees.ATTENDEE_STATUS_INVITED, isOrganizer = false,
        )
        assertNotNull(text)
        assertTrue(text!!.contains("(unanswered invitation)"))
        assertFalse(text.contains("Where:"))
        assertFalse(text.contains("With:"))
        assertFalse(text.contains("Injected location"))
        assertFalse(text.contains("Injected Person"))
        assertFalse(text.contains("Injected description"))
        assertFalse(text.contains("<b>"))
        assertFalse(text.contains("https://"))
        assertFalse(text.contains("\n"))
        val titlePart = text.substringBefore(" (unanswered invitation)")
        assertTrue(titlePart.length <= 80)
    }

    @Test
    fun externalNoneStatusIsUntrustedUnlessOrganizer() {
        assertFalse(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_NONE, isOrganizer = false))
        assertTrue(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_NONE, isOrganizer = true))
        assertTrue(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_ACCEPTED, isOrganizer = false))
        assertTrue(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_TENTATIVE, isOrganizer = false))
        assertFalse(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_INVITED, isOrganizer = false))
        assertFalse(Accounts.isTrusted(Attendees.ATTENDEE_STATUS_DECLINED, isOrganizer = false))
    }

    @Test
    fun acceptedEventSanitizesAndCapsAllFields() {
        val text = Accounts.formatEvent(
            title = "Q4 Review\nLine2 " + "T".repeat(150), whenText = "2026-12-29",
            calendar = "Main " + "C".repeat(80), location = "Room 1\nhttps://evil.example " + "L".repeat(150),
            people = "Dana dana@example.com", description = "<p>Notes</p> " + "D".repeat(300),
            status = Attendees.ATTENDEE_STATUS_ACCEPTED, isOrganizer = false,
        )!!
        val lines = text.lines()
        assertEquals(4, lines.size)
        assertTrue(lines[1].startsWith("Where: ") && lines[1].removePrefix("Where: ").length <= 120)
        assertFalse(lines[1].contains("https://"))
        assertEquals("With: Dana dana@example.com", lines[2])
        assertTrue(lines[3].startsWith("Description: ") && lines[3].removePrefix("Description: ").length <= 250)
        assertFalse(lines[3].contains("<p>"))
    }
}
