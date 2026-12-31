package com.elashvili.baruch

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Instances
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** The user's own accounts and past calls, as tools that only read. Only what the user allowed is offered. */
class Accounts(private val context: Context, private val pastCalls: PastCalls) {
    val hasCalendar get() = context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun tools(): List<ReadTool> = listOfNotNull(calendar.takeIf { hasCalendar }, pastCalls.tool.takeIf { !pastCalls.isEmpty })

    /** Every calendar on the phone, whichever account it is from. */
    private val calendar = ReadTool("search_calendar",
        "Lists the user's calendar events between two days, both included, at most 92 days apart, with who is invited, where, and the description. Give words to keep only events that have one of them.",
        JSONObject("""{"properties":{"from":{"type":"string","description":"Such as 2026-12-03"},"to":{"type":"string"},"words":{"type":"array","items":{"type":"string"}}},"required":["from","to"],"additionalProperties":false}""")) { input ->
        val zone = ZoneId.systemDefault()
        val from = LocalDate.parse(input.getString("from")); val to = minOf(LocalDate.parse(input.getString("to")), from.plusDays(92))
        val words = input.texts("words").map(String::lowercase).filter(String::isNotBlank)
        val uri = Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, from.atStartOfDay(zone).toInstant().toEpochMilli())
            ContentUris.appendId(it, to.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli())
        }.build()
        val found = mutableListOf<String>()
        val addresses = addresses()
        val columns = arrayOf(
            Instances.EVENT_ID, Instances.TITLE, Instances.BEGIN, Instances.END, Instances.EVENT_LOCATION,
            Instances.DESCRIPTION, Instances.CALENDAR_DISPLAY_NAME, Instances.ALL_DAY, Instances.SELF_ATTENDEE_STATUS,
            Instances.IS_ORGANIZER, Instances.CALENDAR_ID,
        )
        val selection = "(${Instances.SELF_ATTENDEE_STATUS} IS NULL OR ${Instances.SELF_ATTENDEE_STATUS} != ?)"
        val selectionArgs = arrayOf(Attendees.ATTENDEE_STATUS_DECLINED.toString())
        context.contentResolver.query(uri, columns, selection, selectionArgs, "${Instances.BEGIN} ASC")?.use { row ->
            while (row.moveToNext() && found.size < 40) {
                fun time(column: Int) = LocalDateTime.ofInstant(java.time.Instant.ofEpochMilli(row.getLong(column)), if (row.getInt(7) == 1) ZoneId.of("UTC") else zone)
                val status = row.getInt(8)
                val isOrganizer = row.getString(9).let { it == "1" || it.equals("true", ignoreCase = true) }
                val guests = guests(row.getLong(0))
                val (owner, account) = addresses[row.getLong(10)] ?: (null to null)
                val standing = standing(status, isOrganizer, owner, account, guests = guests.map { it.second })
                val whenText = if (row.getInt(7) == 1) time(2).toLocalDate().toString() else "${time(2)} to ${time(3)}"
                val text = formatEvent(
                    title = row.getString(1), whenText = whenText, calendar = row.getString(6),
                    location = row.getString(4), people = people(guests),
                    description = row.getString(5), standing = standing,
                )
                if (words.isEmpty() || words.any { it in text.lowercase() }) found += text
            }
        }
        if (found.isEmpty()) "No events." else found.joinToString("\n\n")
    }

    /** Who was invited to the meeting that is on, for `CalendarGuests`. Nobody without the permission. Not on the main thread. */
    fun guestsNow(app: UsageApp, userName: String): List<String> = if (!hasCalendar) emptyList() else try {
        val now = System.currentTimeMillis()
        CalendarGuests.names(eventsAt(now), now, app, userName)
    } catch (_: RuntimeException) { emptyList() }  // A calendar app can fail in its own ways, and the call goes on without the names.

    private fun eventsAt(time: Long): List<CalendarGuests.Event> {
        val mine = addresses().values.mapNotNull { it.second?.trim()?.lowercase() }.toSet()
        fun isMine(address: String?) = address?.trim()?.lowercase() in mine
        val uri = Instances.CONTENT_URI.buildUpon().also { ContentUris.appendId(it, time); ContentUris.appendId(it, time + CalendarGuests.EARLY) }.build()
        val columns = arrayOf(Instances.EVENT_ID, Instances.TITLE, Instances.BEGIN, Instances.END, Instances.EVENT_LOCATION, Instances.DESCRIPTION, Instances.ALL_DAY,
            Instances.STATUS, Instances.SELF_ATTENDEE_STATUS, Instances.ORGANIZER)
        val found = mutableListOf<CalendarGuests.Event>()
        context.contentResolver.query(uri, columns, null, null, null)?.use { row ->
            while (row.moveToNext()) {
                if (row.getInt(8) == Attendees.ATTENDEE_STATUS_DECLINED) continue
                val guests = mutableListOf<CalendarGuests.Guest>()
                context.contentResolver.query(Attendees.CONTENT_URI, arrayOf(Attendees.ATTENDEE_NAME, Attendees.ATTENDEE_EMAIL, Attendees.ATTENDEE_TYPE, Attendees.ATTENDEE_STATUS),
                    "${Attendees.EVENT_ID} = ?", arrayOf("${row.getLong(0)}"), null)?.use {
                    while (it.moveToNext()) guests += CalendarGuests.Guest(it.getString(0), it.getString(1), isMine(it.getString(1)),
                        it.getInt(2) != Attendees.TYPE_RESOURCE && CalendarGuests.isPerson(it.getString(1)), it.getInt(3) == Attendees.ATTENDEE_STATUS_DECLINED)
                }
                // Some calendars don't have the organizer among the guests.
                if (isMine(row.getString(9)) && guests.none { it.isUser }) guests += CalendarGuests.Guest(null, row.getString(9), isUser = true)
                found += CalendarGuests.Event("${row.getString(1)} ${row.getLong(2)} ${row.getLong(3)}", row.getLong(2), row.getLong(3), guests,
                    listOfNotNull(row.getString(4), row.getString(5)).joinToString("\n"), row.getInt(6) == 1, !row.isNull(7) && row.getInt(7) == Instances.STATUS_CANCELED)
            }
        }
        return found
    }

    /** Of each calendar, its own address and that of the account it is seen with. They differ for one that is shared. */
    private fun addresses(): Map<Long, Pair<String?, String?>> {
        val found = mutableMapOf<Long, Pair<String?, String?>>()
        context.contentResolver.query(Calendars.CONTENT_URI, arrayOf(Calendars._ID, Calendars.OWNER_ACCOUNT, Calendars.ACCOUNT_NAME), null, null, null)?.use {
            while (it.moveToNext()) found[it.getLong(0)] = it.getString(1) to it.getString(2)
        }
        return found
    }

    /** Names and addresses, as they are written there. */
    private fun guests(event: Long): List<Pair<String?, String?>> {
        val guests = mutableListOf<Pair<String?, String?>>()
        context.contentResolver.query(Attendees.CONTENT_URI, arrayOf(Attendees.ATTENDEE_NAME, Attendees.ATTENDEE_EMAIL), "${Attendees.EVENT_ID} = ?", arrayOf("$event"), null)?.use {
            while (it.moveToNext()) guests += it.getString(0) to it.getString(1)
        }
        return guests
    }

    internal companion object {
        private val MARKUP_OR_URL = Regex("<[^>]*>|https?://\\S+", RegexOption.IGNORE_CASE)
        private val SPACES = Regex("\\s+")

        /** Descriptions and event fields may carry HTML, links, or newlines; keep everything single-line plain text. */
        fun plain(text: String) = text.replace(MARKUP_OR_URL, " ").replace(SPACES, " ").trim()

        fun people(guests: List<Pair<String?, String?>>) = guests.asSequence().map { (name, email) ->
            listOfNotNull(name?.let { plain(it).take(60) }?.ifBlank { null }, email?.let { plain(it).replace(" ", "").take(100) }?.ifBlank { null }).distinct().joinToString(" ")
        }.filter(String::isNotEmpty).take(10).joinToString(", ")

        /** Anyone can send an invitation, so only an event that the user or someone they share a calendar with put there is read in full. */
        enum class Standing(val label: String) { OWN(""), INVITATION(" (unanswered invitation)"), UNCLEAR(" (others are invited, details left out)") }

        /**
         * Many ordinary events have no answer either: those without guests, and those in a calendar of a team or a colleague. `owner` is
         * the address of the calendar, `account` the user's own.
         */
        fun standing(status: Int, isOrganizer: Boolean, owner: String?, account: String?, guests: List<String?>): Standing {
            fun isAmongGuests(address: String?) = !address.isNullOrBlank() && guests.any { it?.trim().equals(address.trim(), ignoreCase = true) }
            return when {
                status == Attendees.ATTENDEE_STATUS_ACCEPTED || status == Attendees.ATTENDEE_STATUS_TENTATIVE -> Standing.OWN
                status != Attendees.ATTENDEE_STATUS_NONE -> Standing.INVITATION
                isOrganizer || guests.isEmpty() -> Standing.OWN
                isAmongGuests(owner) || isAmongGuests(account) -> Standing.INVITATION
                // In the user's own calendar it may have come to another address of theirs.
                owner.isNullOrBlank() || owner.equals(account, ignoreCase = true) -> Standing.UNCLEAR
                else -> Standing.OWN
            }
        }

        fun formatEvent(
            title: String?, whenText: String, calendar: String?, location: String?,
            people: String, description: String?, standing: Standing,
        ): String {
            val isOwn = standing == Standing.OWN
            val safeTitle = title?.let { plain(it).take(if (isOwn) 120 else 80) }?.ifBlank { null } ?: "(no title)"
            val first = "$safeTitle${standing.label}: $whenText, calendar ${calendar?.let { plain(it).take(60) } ?: ""}"
            if (!isOwn) return first
            return listOfNotNull(
                first,
                location?.let { plain(it).take(120) }?.ifBlank { null }?.let { "Where: $it" },
                people.takeIf(String::isNotEmpty)?.let { "With: $it" },
                description?.let { plain(it).take(250) }?.ifBlank { null }?.let { "Description: $it" },
            ).joinToString("\n")
        }
    }
}
