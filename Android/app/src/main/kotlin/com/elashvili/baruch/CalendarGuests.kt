package com.elashvili.baruch

/**
 * The guests of the meeting that is on now, as names that are likely to be said in the call. Whoever was invited may not be there, so these only
 * help to tell who is speaking: they are never shown, saved or put in the title. CalendarGuests.swift has the same rules for the Mac.
 */
object CalendarGuests {
    data class Guest(val name: String?, val address: String?, val isUser: Boolean = false, val isPerson: Boolean = true, val hasDeclined: Boolean = false)

    /** `id` is the same for the same meeting in two calendars. `text` is where it says how to join. */
    data class Event(val id: String, val starts: Long, val ends: Long, val guests: List<Guest>, val text: String = "", val isAllDay: Boolean = false, val isCancelled: Boolean = false)

    /** Someone can be a little early, in milliseconds. After its end it is another call. */
    const val EARLY = 5 * 60_000L
    /** In a larger meeting several people have the same first name, and most say nothing. */
    const val MOST = 30

    private val LINKS = mapOf(UsageApp.ZOOM to listOf("zoom.us/", "zoomgov.com/"), UsageApp.GOOGLE_MEET to listOf("meet.google.com/"),
        UsageApp.TEAMS to listOf("teams.microsoft.com/", "teams.live.com/"), UsageApp.WEBEX to listOf("webex.com/"))
    private fun services(text: String) = LINKS.filterValues { links -> links.any { text.contains(it, ignoreCase = true) } }.keys

    /** A meeting with a link to another app isn't this call. A browser can have any of them. */
    private fun fits(text: String, app: UsageApp) = app == UsageApp.BROWSER || app == UsageApp.MICROPHONE || services(text).let { it.isEmpty() || app in it }

    /** The names, or none unless exactly one meeting can be this call. */
    fun names(events: List<Event>, time: Long, app: UsageApp, userName: String): List<String> {
        val fitting = events.filter { event ->
            !event.isAllDay && !event.isCancelled && event.starts - EARLY <= time && time < event.ends
                // Also colleagues' calendars can be there, with meetings of theirs.
                && event.guests.any { it.isUser && !it.hasDeclined } && event.guests.any { !it.isUser && it.isPerson && !it.hasDeclined } && fits(event.text, app)
        }.distinctBy { it.id }
        val event = fitting.singleOrNull() ?: fitting.filter { app != UsageApp.MICROPHONE && services(it.text).isNotEmpty() }.singleOrNull() ?: return emptyList()
        return event.guests.filter { !it.isUser && it.isPerson && !it.hasDeclined }.mapNotNull { readable(it.name) }
            .filter { !it.equals(userName.trim(), ignoreCase = true) }.distinct().takeIf { it.size <= MOST } ?: emptyList()
    }

    private val EXTRA = Regex("\\s*[(\\[|].*$"); private val SPACES = Regex("\\s+")

    /** Without what comes after it in a company's address book, and "Levi, Dana" the right way round. Null for an address. */
    fun readable(name: String?): String? {
        val plain = (name ?: return null).replace(SPACES, " ").replace(EXTRA, "")
        val parts = plain.split(",").map(String::trim).filter(String::isNotEmpty)
        return (if (parts.size == 2) "${parts[1]} ${parts[0]}" else plain).trim().takeIf { it.length in 2..60 && it.any(Char::isLetter) && '@' !in it }
    }

    fun isPerson(address: String?) = listOf("@resource.calendar.google.com", "@group.calendar.google.com").none { address?.trim()?.endsWith(it, ignoreCase = true) == true }
}
