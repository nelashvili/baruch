package com.elashvili.baruch

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract.Attendees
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
        val columns = arrayOf(
            Instances.EVENT_ID, Instances.TITLE, Instances.BEGIN, Instances.END, Instances.EVENT_LOCATION,
            Instances.DESCRIPTION, Instances.CALENDAR_DISPLAY_NAME, Instances.ALL_DAY, Instances.SELF_ATTENDEE_STATUS,
            Instances.IS_ORGANIZER,
        )
        val selection = "(${Instances.SELF_ATTENDEE_STATUS} IS NULL OR ${Instances.SELF_ATTENDEE_STATUS} != ?)"
        val selectionArgs = arrayOf(Attendees.ATTENDEE_STATUS_DECLINED.toString())
        context.contentResolver.query(uri, columns, selection, selectionArgs, "${Instances.BEGIN} ASC")?.use { row ->
            while (row.moveToNext() && found.size < 40) {
                fun time(column: Int) = LocalDateTime.ofInstant(java.time.Instant.ofEpochMilli(row.getLong(column)), if (row.getInt(7) == 1) ZoneId.of("UTC") else zone)
                val status = row.getInt(8)
                val isOrganizer = row.getString(9).let { it == "1" || it.equals("true", ignoreCase = true) }
                val trusted = isTrusted(status, isOrganizer)
                val whenText = if (row.getInt(7) == 1) time(2).toLocalDate().toString() else "${time(2)} to ${time(3)}"
                val text = formatEvent(
                    title = row.getString(1), whenText = whenText, calendar = row.getString(6),
                    location = row.getString(4), people = if (trusted) people(row.getLong(0)) else "",
                    description = row.getString(5), status = status, isOrganizer = isOrganizer,
                ) ?: continue
                if (words.isEmpty() || words.any { it in text.lowercase() }) found += text
            }
        }
        if (found.isEmpty()) "No events." else found.joinToString("\n\n")
    }

    private fun people(event: Long): String {
        val names = mutableListOf<String>()
        context.contentResolver.query(Attendees.CONTENT_URI, arrayOf(Attendees.ATTENDEE_NAME, Attendees.ATTENDEE_EMAIL), "${Attendees.EVENT_ID} = ?", arrayOf("$event"), null)?.use {
            while (it.moveToNext() && names.size < 10) {
                val name = it.getString(0)?.let { value -> plain(value).take(60) }?.ifBlank { null }
                val email = it.getString(1)?.let { value -> plain(value).replace(" ", "").take(100) }?.ifBlank { null }
                val entry = listOfNotNull(name, email).distinct().joinToString(" ")
                if (entry.isNotEmpty()) names += entry
            }
        }
        return names.joinToString(", ")
    }

    internal companion object {
        private val MARKUP_OR_URL = Regex("<[^>]*>|https?://\\S+", RegexOption.IGNORE_CASE)
        private val SPACES = Regex("\\s+")

        /** Descriptions and event fields may carry HTML, links, or newlines; keep everything single-line plain text. */
        fun plain(text: String) = text.replace(MARKUP_OR_URL, " ").replace(SPACES, " ").trim()

        /** Anyone can send an invitation; only events the user accepted, marked tentative, or organized are read in full. */
        fun isTrusted(status: Int, isOrganizer: Boolean) =
            status == Attendees.ATTENDEE_STATUS_ACCEPTED ||
                status == Attendees.ATTENDEE_STATUS_TENTATIVE ||
                (status == Attendees.ATTENDEE_STATUS_NONE && isOrganizer)

        fun formatEvent(
            title: String?, whenText: String, calendar: String?, location: String?,
            people: String, description: String?, status: Int, isOrganizer: Boolean,
        ): String? {
            if (status == Attendees.ATTENDEE_STATUS_DECLINED) return null
            val trusted = isTrusted(status, isOrganizer)
            val safeTitle = title?.let { plain(it).take(if (trusted) 120 else 80) }?.ifBlank { null } ?: "(no title)"
            val safeCalendar = calendar?.let { plain(it).take(60) } ?: ""
            if (!trusted) return "$safeTitle (unanswered invitation): $whenText, calendar $safeCalendar"
            return listOfNotNull(
                "$safeTitle: $whenText, calendar $safeCalendar",
                location?.let { plain(it).take(120) }?.ifBlank { null }?.let { "Where: $it" },
                people.takeIf(String::isNotEmpty)?.let { "With: $it" },
                description?.let { plain(it).take(250) }?.ifBlank { null }?.let { "Description: $it" },
            ).joinToString("\n")
        }
    }
}
