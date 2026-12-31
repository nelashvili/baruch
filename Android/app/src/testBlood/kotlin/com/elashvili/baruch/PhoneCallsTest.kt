package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Whole calls, as the Swift bridge did them (shared/record), done again by the Blood core: everything that goes to the screen and to the AI, and
 * every saved file. More of them with -PphoneCalls=<file>.
 */
class PhoneCallsTest {
    @Test fun doesWhatSwiftDid() {
        var count = 0
        val wrong = mutableListOf<String>()
        for (file in listOfNotNull(TestPhone.fixture("phone-calls.jsonl"), System.getProperty("phoneCalls")?.let(::File))) file.forEachLine { line ->
            // The phone writes only English and Hebrew. A call that a Mac wrote in German gets English dates.
            val call = JSONObject(line.replace("23. Mai 2026", "May 23, 2026").replace(" um 16:09 · 2 Std., 2 Min.", " at 4:09\u202fPM · 2 hr, 2 min"))
            count++
            Replay(call).firstDifference()?.let { wrong += "${call.getString("name")}, $it" }
        }
        assertTrue(count > 0)
        assertEquals("${wrong.size} of $count calls differ", "", wrong.joinToString("\n").take(20_000))
    }
}

private class Replay(call: JSONObject) {
    /** One thing that happened. `id` is that of a request, `name` of a file. */
    private data class Thing(val kind: String, val id: Int, val name: String, val body: Any?)

    private val texts = call.getJSONArray("texts").let { all -> List(all.length()) { all.getString(it) } }
    private val log = call.getJSONArray("log").let { all -> List(all.length()) { all.getJSONArray(it) } }.groupBy { it.getInt(0) }.mapValues { it.value.map(::thing) }
    private val phone = call.getJSONObject("files").let { files ->
        val settings = log.getValue(0).first { it.kind == "perform" && command(it)["kind"] == "setUp" }.body as Map<*, *>
        TestPhone(files.keys().asSequence().associateWith { files.getString(it) }, JSONObject(settings["settings"] as Map<*, *>), call.getString("zone"))
    }
    /** Ids are drawn, so each recorded one stands for whichever came in its place first. */
    private val ids = mutableMapOf<String, String>()
    private val requests = mutableMapOf<Int, Int>()
    private val shown = mutableMapOf<String, Map<*, *>>()
    private var files = texts()

    private fun thing(entry: JSONArray): Thing {
        val kind = entry.getString(1)
        return when (kind) {
            "ask", "reply", "cancel" -> Thing(kind, entry.getInt(2), "", plain(entry.opt(3)))
            "file" -> Thing(kind, 0, entry.getString(2), plain(entry.opt(3)))
            else -> Thing(kind, 0, "", plain(entry.get(2)))
        }
    }
    private fun command(of: Thing) = of.body as Map<*, *>
    private fun texts() = (listOf(File(phone.folder, "my-voice.json")) + phone.calls.listFiles().orEmpty().sorted()).filter { it.isFile }.associate { it.relativeTo(phone.folder).path to it.readText() }

    fun firstDifference(): String? = phone.use {
        for (step in 0..log.keys.max()) difference(step)?.let { return "step $step: $it" }
        null
    }

    /** Swift never asked about tech words. The answer is that there are none, and nothing else in the call may change. */
    private fun answerAboutJargon() {
        while (true) {
            val ask = phone.asks.find { it.json.getString("instructions").startsWith("Speech recognition wrote down") } ?: return
            phone.told -= ask
            asksAboutJargon++
            phone.reply(ask.id, JSONObject().put("text", "[]").put("isEnd", true))
        }
    }
    private var asksAboutJargon = 0
    private fun withoutRequests(usage: Any?): Any? = (usage as Map<*, *>).mapValues { (name, values) -> if (name == "values") (values as Map<*, *>) - "requests" else values }

    private fun difference(step: Int): String? {
        val begin = 1_000_000L + step * 500
        phone.until(begin, ::answerAboutJargon)
        val all = log[step].orEmpty()
        val come = all.filter { it.kind == "perform" || it.kind == "reply" }
        // What Swift does in the same instant: a command before a reply, and a file after the rest.
        for (thing in come.sortedBy { if (it.kind == "reply") 2 else if (command(it)["kind"] == "addFile") 1 else 0 }) {
            if (thing.kind == "reply") { phone.reply(requests[thing.id] ?: thing.id, JSONObject(back(thing.body) as Map<*, *>)); continue }
            val command = command(thing)
            if (command["kind"] == "setUp") continue
            phone.perform(JSONObject(back(command) as Map<*, *>))
        }
        if (step == 0) phone.load()
        phone.until(begin + 400, ::answerAboutJargon)
        val now = texts()
        val changed = (now.filter { files[it.key] != it.value }.map { Thing("file", 0, it.key, runCatching { plain(JSONObject(it.value)) }.getOrDefault(it.value)) } +
            (files.keys - now.keys).map { Thing("file", 0, it, null) })
        files = now
        phone.until(begin + 499, ::answerAboutJargon)
        var wanted = all - come.toSet()
        val got = told(wanted).toMutableList().apply { addAll(changed) }
        // Swift only said it with the next change.
        if (got.none { it.kind == "live" } && wanted.any { it.kind == "live" && it.body == mapOf("knowsMyVoice" to false) }) wanted = wanted.filter { it.kind != "live" }
        phone.told.clear()
        return compare(come, wanted, got)
    }

    /** Of what the screen shows only the last, and of that what changed, as in the recording. */
    private fun told(wanted: List<Thing>): List<Thing> {
        val states = setOf("live", "lines", "calls", "report")
        val others = phone.told.filter { it.kind !in states }.map { Thing(it.kind, it.id, "", if (it.kind == "cancel") null else asked(it)) }
        return others + phone.told.filter { it.kind in states }.groupBy { it.kind }.mapNotNull { (kind, all) ->
            val old = shown[kind].orEmpty()
            val new = (plain(JSONObject(all.last().json.toString().replace(phone.folder.path, "/folder"))) as Map<*, *>).toMutableMap()
            if ("knowsMyVoice" in old && new["knowsMyVoice"] != old["knowsMyVoice"] && wanted.none { it.kind == kind && "knowsMyVoice" in command(it) }) new["knowsMyVoice"] = old["knowsMyVoice"]
            shown[kind] = new
            val changes = (new.keys + old.keys).filter { it !in new || it !in old || new[it] != old[it] }.associateWith { new[it] }
            if (changes.isEmpty()) null else Thing(kind, 0, "", changes)
        }
    }

    private fun asked(told: TestPhone.Told): Any? {
        val body = (plain(told.json) as Map<*, *>).toMutableMap()
        if (told.kind != "ask") return body
        val paths = Regex("(?<=\nTranscript: )/.*").findAll(body["prompt"] as String).map { it.value }.toList()
        // Swift wrote them where the recording can't know.
        for (path in paths) body["prompt"] = (body["prompt"] as String).replace(path, "/earlier/${File(path).name}")
        if (paths.isNotEmpty()) body["transcripts"] = paths.map { File(it).readText() }
        for (name in listOf("instructions", "schema")) body[name]?.let { text -> body[name] = texts.indexOf(text).toDouble() }
        return body
    }

    private fun compare(come: List<Thing>, wanted: List<Thing>, got: List<Thing>): String? {
        for (kind in listOf("live", "lines", "ask", "cancel", "file", "calls", "report", "usage", "done", "shared", "fileProblem", "problem")) {
            var a = wanted.filter { it.kind == kind }.sortedBy { it.name }
            var b = got.filter { it.kind == kind }.sortedBy { it.name }
            if (kind == "ask") {
                // The order within an instant isn't Swift's to promise either.
                val left = b.toMutableList()
                val pairs = a.map { ask -> ask to left.firstOrNull { difference(ask.body, it.body) == null }?.also(left::remove) }
                for ((ask, mine) in pairs) if (mine != null) requests[ask.id] = mine.id
                a = pairs.filter { it.second == null }.map { it.first }
                b = left
            }
            if (kind == "cancel") {
                val ended = come.filter { it.kind == "reply" && ("isEnd" in command(it) || "error" in command(it)) }.map { requests[it.id] ?: it.id }
                a = a.map { it.copy(id = requests[it.id] ?: it.id) }.sortedBy { it.id }
                b = b.filter { it.id in a.map(Thing::id) || it.id !in ended }.sortedBy { it.id }
                if (a.map { it.id } != b.map { it.id }) return "cancelled ${b.map { it.id }}, not ${a.map { it.id }}"
                continue
            }
            for (i in 0 until maxOf(a.size, b.size)) {
                val want = a.getOrNull(i) ?: return "too much, $kind: ${b[i].body.toString().take(900)}"
                val have = b.getOrNull(i) ?: return "missing, $kind: ${want.body.toString().take(900)}"
                // How a message can't be read is said in other words. Nobody but the log sees it.
                if (kind == "problem") { if (("Reply" in want.body.toString()) != ("Reply" in have.body.toString())) return "a problem: ${have.body}"; continue }
                // They count as requests, of which only a rough number is told.
                if (kind == "usage" && asksAboutJargon > 0) { if (difference(withoutRequests(want.body), withoutRequests(have.body)) == null) continue }
                if (want.name != have.name) return "$kind ${have.name}, not ${want.name}"
                difference(want.body, have.body)?.let { return "$kind$it" }
            }
        }
        return null
    }

    private fun difference(want: Any?, got: Any?): String? = when {
        want is String && got is String -> if (sameText(want, got)) null else {
            val at = maxOf(0, want.commonPrefixWith(got).length - 60)
            ":\n want ${want.drop(at).take(400)}\n got  ${got.drop(at).take(400)}"
        }
        want is List<*> && got is List<*> -> want.zip(got).firstNotNullOfOrNull { (a, b) -> difference(a, b)?.let { "[]$it" } } ?: if (want.size == got.size) null else ": ${got.size} items, not ${want.size}"
        want is Map<*, *> && got is Map<*, *> -> (want.keys + got.keys).firstNotNullOfOrNull { name ->
            if (name !in want || name !in got) ".$name: only in ${if (name in want) "Swift's" else "Blood's"}: ${(want[name] ?: got[name]).toString().take(300)}" else difference(want[name], got[name])?.let { ".$name$it" }
        }
        want == got -> null
        else -> ": ${got.toString().take(300)}, not ${want.toString().take(300)}"
    }

    private fun sameText(want: String, got: String): Boolean {
        if (want == got) return true
        if (ID.split(want) != ID.split(got)) return false
        return ID.findAll(want).map { it.value }.zip(ID.findAll(got).map { it.value }).all { (a, b) ->
            a == b || a.startsWith("00000000-0000-4000-A000") && (ids[a] ?: b.takeIf { it !in ids.values }?.also { ids[a] = it }) == b
        }
    }

    /** What the test says to the core has the core's ids in it. */
    private fun back(value: Any?): Any? = when (value) {
        is String -> ID.replace(value) { ids[it.value] ?: it.value }
        is List<*> -> value.map(::back)
        is Map<*, *> -> value.mapValues { back(it.value) }
        else -> value
    }

    private companion object { val ID = Regex("[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}") }
}
