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
        val columns = arrayOf(Instances.EVENT_ID, Instances.TITLE, Instances.BEGIN, Instances.END, Instances.EVENT_LOCATION, Instances.DESCRIPTION, Instances.CALENDAR_DISPLAY_NAME, Instances.ALL_DAY, Instances.SELF_ATTENDEE_STATUS)
        context.contentResolver.query(uri, columns, null, null, "${Instances.BEGIN} ASC")?.use { row ->
            while (row.moveToNext() && found.size < 40) {
                fun time(column: Int) = LocalDateTime.ofInstant(java.time.Instant.ofEpochMilli(row.getLong(column)), if (row.getInt(7) == 1) ZoneId.of("UTC") else zone)
                val people = people(row.getLong(0))
                val text = listOfNotNull(
                    "${row.getString(1) ?: "(no title)"}: ${if (row.getInt(7) == 1) time(2).toLocalDate() else "${time(2)} to ${time(3)}"}, calendar ${row.getString(6)}",
                    row.getString(4)?.takeIf(String::isNotBlank)?.let { "Where: $it" }, people.takeIf(String::isNotEmpty)?.let { "With: $it" },
                    // Anyone can send an invitation, so what a new one says isn't read before the user answers it.
                    row.getString(5)?.takeIf { it.isNotBlank() && row.getInt(8) != Attendees.ATTENDEE_STATUS_INVITED }?.let { "Description: ${plain(it).take(250)}" }).joinToString("\n")
                if (words.isEmpty() || words.any { it in text.lowercase() }) found += text
            }
        }
        if (found.isEmpty()) "No events." else found.joinToString("\n\n")
    }

    /** Descriptions are often HTML, mostly links to join. */
    private fun plain(text: String) = text.replace(Regex("<[^>]*>|https?://\\S+"), " ").replace(Regex("\\s+"), " ").trim()

    private fun people(event: Long): String {
        val names = mutableListOf<String>()
        context.contentResolver.query(Attendees.CONTENT_URI, arrayOf(Attendees.ATTENDEE_NAME, Attendees.ATTENDEE_EMAIL), "${Attendees.EVENT_ID} = ?", arrayOf("$event"), null)?.use {
            while (it.moveToNext() && names.size < 10) names += listOfNotNull(it.getString(0)?.takeIf(String::isNotBlank), it.getString(1)).distinct().joinToString(" ")
        }
        return names.joinToString(", ")
    }
}
