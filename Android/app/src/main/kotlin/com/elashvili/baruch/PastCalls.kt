package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/** Searches the calls saved on this phone, for lookups and the briefing. Works without any account. Claude reads what it finds, so private calls are left out. */
class PastCalls(private val folder: File, private val now: () -> String?) {
    private fun files() = folder.listFiles { file -> file.extension == "json" && file.nameWithoutExtension != now() }.orEmpty()
    val isEmpty get() = files().isEmpty()

    val tool = ReadTool("search_past_calls",
        "Searches the user's saved calls: titles, people, notes and transcripts. Gives the newest calls that have any of the words, with their notes and the lines the words are in. Without words it lists the newest calls. That a call was recent says nothing about whether it has to do with this one: use what you find only if the same people, organisation or topic come up now. When you know none of these, such as for a briefing before an unknown call, don't search here.",
        JSONObject("""{"properties":{"words":{"type":"array","items":{"type":"string"},"description":"Names or topics, one word each, in the languages the calls may have been in"}},"required":["words"],"additionalProperties":false}""")) { search(it.texts("words")) }

    fun search(words: List<String>): String {
        val wanted = words.flatMap { it.lowercase().split(' ') }.filter(String::isNotBlank)
        val calls = files().mapNotNull { file -> runCatching { JSONObject(file.readText()) }.getOrNull() }.filter { !it.optBoolean("isPrivate") }.sortedByDescending { it.optDouble("began") }
        fun hits(text: String) = text.lowercase().let { low -> wanted.count { it in low } }
        val found = if (wanted.isEmpty()) calls.take(MOST) else
            calls.map { it to hits(it.toString()) }.filter { it.second > 0 }.sortedByDescending { it.second }.take(MOST).map { it.first }
        if (found.isEmpty()) return "No calls."
        return found.joinToString("\n\n") { call ->
            // Swift counts from 2001.
            val began = LocalDateTime.ofInstant(Instant.ofEpochSecond(call.optDouble("began").toLong() + 978_307_200), ZoneId.systemDefault())
            val lines = call.list("transcript") { "${if (it.optBoolean("isMe")) "User" else it.text("name") ?: "Them"}: ${it.optString("text")}" }
            val near = if (wanted.isEmpty()) emptyList() else lines.indices.filter { hits(lines[it]) > 0 }.flatMap { it - 1..it + 1 }.distinct().filter { it in lines.indices }.take(30).map(lines::get)
            listOfNotNull("${call.optString("title").trim()}, $began, ${call.optString("appName")}", call.texts("participants").takeIf { it.isNotEmpty() }?.let { "With: ${it.joinToString()}" },
                (call.optJSONObject("final") ?: call.optJSONObject("notes"))?.let { "Notes: ${words(it)}" }, near.takeIf { it.isNotEmpty() }?.let { "Said:\n${it.joinToString("\n")}" }).joinToString("\n")
        }.take(24_000)
    }

    /** What notes say, whatever parts they have. */
    private fun words(part: Any?): String = when (part) {
        is JSONObject -> part.keys().asSequence().map { it to words(part.opt(it)) }.filter { it.second.isNotBlank() }.joinToString("; ") { "${it.first}: ${it.second}" }
        is JSONArray -> (0 until part.length()).map { words(part.opt(it)) }.filter(String::isNotBlank).joinToString(", ")
        is String -> part
        else -> ""
    }

    private companion object { const val MOST = 8 }
}
