package com.elashvili.baruch

import com.elashvili.baruch.CalendarGuests.Event
import com.elashvili.baruch.CalendarGuests.Guest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of CalendarGuestsTests.swift. */
class CalendarGuestsTest {
    private val now = 1_790_000_000_000
    private val none = emptyList<String>()
    private fun guest(name: String?, isUser: Boolean = false, isPerson: Boolean = true, hasDeclined: Boolean = false) = Guest(name, null, isUser, isPerson, hasDeclined)
    private fun event(guests: List<Guest> = listOf(guest("Noa", isUser = true), guest("Dana Levi")), id: String = "1", from: Int = -10, to: Int = 20, text: String = "") =
        Event(id, now + from * 60_000L, now + to * 60_000L, guests, text)
    private fun names(vararg events: Event, app: UsageApp = UsageApp.ZOOM) = CalendarGuests.names(events.toList(), now, app, "Noa Katz")

    @Test fun onlyAMeetingThatIsOn() {
        assertEquals(listOf("Dana Levi"), names(event()))
        assertEquals(none, names())
        assertEquals(listOf("Dana Levi"), names(event(from = 4, to = 30)))
        for (other in listOf(event(from = 6, to = 30), event(from = -30, to = 0), event().copy(isAllDay = true), event().copy(isCancelled = true))) assertEquals(none, names(other))
    }

    @Test fun onlyAMeetingOfTheUser() {
        assertEquals(none, names(event(listOf(guest("Dana Levi"), guest("Tom")))))
        assertEquals(none, names(event(listOf(guest("Noa", isUser = true, hasDeclined = true), guest("Dana Levi")))))
        assertEquals(none, names(event(listOf(guest("Noa", isUser = true)))))
        assertEquals(none, names(event(emptyList())))
    }

    @Test fun ofSeveralOnlyTheOneWithTheLink() {
        val tom = listOf(guest(null, isUser = true), guest("Tom")); val zoom = "Join: https://acme.zoom.us/j/123"; val meet = "https://meet.google.com/abc-defg-hij"
        assertEquals(none, names(event(), event(tom, "2")))
        assertEquals(listOf("Tom"), names(event(), event(tom, "2", text = zoom)))
        assertEquals(none, names(event(text = zoom), event(tom, "2", text = zoom)))
        assertEquals(listOf("Tom"), names(event(text = meet), event(tom, "2")))
        assertEquals(none, names(event(text = meet)))
        assertEquals(listOf("Dana Levi"), names(event(text = meet), app = UsageApp.BROWSER))
        assertEquals(none, names(event(text = zoom), app = UsageApp.WHATSAPP))
        assertEquals(listOf("Dana Levi"), names(event(text = "https://teams.microsoft.com/l/meetup-join/1"), app = UsageApp.TEAMS))
        assertEquals(none, names(event(), event(tom, "2", text = zoom), app = UsageApp.MICROPHONE))
        assertEquals(listOf("Dana Levi"), names(event(text = zoom), app = UsageApp.MICROPHONE))
        assertEquals(listOf("Dana Levi"), names(event(), event()))
    }

    @Test fun onlyPeopleWhoMayComeAndHaveAName() {
        assertEquals(listOf("Dana Levi", "דנה כהן", "Maya"), names(event(listOf(guest("Noa", isUser = true), guest("Levi, Dana (Acme)"), guest("Board Room", isPerson = false), guest("Tom", hasDeclined = true),
            guest("rafi@example.com"), guest(""), guest(null), guest("noa  katz"), guest("דנה  כהן"), guest("דנה כהן"), guest("Maya | Acme")))))
        val many = listOf(guest(null, isUser = true)) + (1..30).map { guest("Guest $it") }
        assertEquals(30, names(event(many)).size)
        assertEquals(none, names(event(many + guest("One more"))))
    }

    @Test fun roomsAndGroupsAreNoPeople() {
        assertFalse(CalendarGuests.isPerson("c_18@resource.calendar.google.com"))
        assertFalse(CalendarGuests.isPerson("team@group.calendar.google.com"))
        assertTrue(CalendarGuests.isPerson("dana@example.com") && CalendarGuests.isPerson(null))
    }
}
