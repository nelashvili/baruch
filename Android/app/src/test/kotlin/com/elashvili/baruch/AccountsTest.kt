package com.elashvili.baruch

import com.elashvili.baruch.Accounts.Companion.Standing
import android.provider.CalendarContract.Attendees
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountsTest {
    @Test
    fun unansweredInviteOmitsLocationPeopleAndDescriptionAndSanitizesTitle() {
        val longTitle = "<b>Sync</b>\nDescription: evil https://evil.example " + "A".repeat(120)
        val text = Accounts.formatEvent(
            title = longTitle, whenText = "2026-12-29", calendar = "Work\nInjected",
            location = "Injected location", people = "Injected Person",
            description = "Injected description", standing = Standing.INVITATION,
        )
        assertTrue(text.contains("(unanswered invitation)"))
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

    private fun standing(status: Int, vararg guests: String?, isOrganizer: Boolean = false, owner: String? = "noa@example.com", account: String? = "noa@example.com") =
        Accounts.standing(status, isOrganizer, owner, account, guests.toList())

    @Test
    fun onlyAnAnsweredInvitationIsReadInFull() {
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_ACCEPTED, "noa@example.com"))
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_TENTATIVE, "noa@example.com"))
        for (status in listOf(Attendees.ATTENDEE_STATUS_INVITED, Attendees.ATTENDEE_STATUS_DECLINED)) assertEquals(Standing.INVITATION, standing(status))
        // Some calendars don't say that it is unanswered.
        assertEquals(Standing.INVITATION, standing(Attendees.ATTENDEE_STATUS_NONE, "x@evil.example", "Noa@Example.com "))
        assertEquals(Standing.INVITATION, standing(Attendees.ATTENDEE_STATUS_NONE, "noa@example.com", owner = "team@example.com"))
        assertEquals(Standing.INVITATION, standing(Attendees.ATTENDEE_STATUS_NONE, "team@example.com", owner = "team@example.com"))
        // It may have come to another address of the user.
        assertEquals(Standing.UNCLEAR, standing(Attendees.ATTENDEE_STATUS_NONE, "noa.barak@example.com"))
        assertEquals(Standing.UNCLEAR, standing(Attendees.ATTENDEE_STATUS_NONE, null, owner = null))
    }

    @Test
    fun anOrdinaryEventIsNoInvitation() {
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_NONE))
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_NONE, owner = "team@example.com"))
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_NONE, "dana@example.com", owner = "team@example.com"))
        assertEquals(Standing.OWN, standing(Attendees.ATTENDEE_STATUS_NONE, "dana@example.com", isOrganizer = true))
        val text = Accounts.formatEvent("Client review", "2026-12-29", "Team", "Room 4", "", "The agenda", Standing.OWN)
        assertEquals("Client review: 2026-12-29, calendar Team\nWhere: Room 4\nDescription: The agenda", text)
    }

    @Test
    fun guestsAreCleanedAndAtMostTen() {
        assertEquals("Dana d@example.com, e@example.com", Accounts.people(listOf("Dana\n" to "d@example.com", null to "e@example.com", " " to null)))
        assertEquals(10, Accounts.people(List(12) { "Guest $it" to null }).split(", ").size)
    }

    @Test
    fun acceptedEventSanitizesAndCapsAllFields() {
        val text = Accounts.formatEvent(
            title = "Q4 Review\nLine2 " + "T".repeat(150), whenText = "2026-12-29",
            calendar = "Main " + "C".repeat(80), location = "Room 1\nhttps://evil.example " + "L".repeat(150),
            people = "Dana dana@example.com", description = "<p>Notes</p> " + "D".repeat(300),
            standing = Standing.OWN,
        )
        val lines = text.lines()
        assertEquals(4, lines.size)
        assertTrue(lines[1].startsWith("Where: ") && lines[1].removePrefix("Where: ").length <= 120)
        assertFalse(lines[1].contains("https://"))
        assertEquals("With: Dana dana@example.com", lines[2])
        assertTrue(lines[3].startsWith("Description: ") && lines[3].removePrefix("Description: ").length <= 250)
        assertFalse(lines[3].contains("<p>"))
    }
}
