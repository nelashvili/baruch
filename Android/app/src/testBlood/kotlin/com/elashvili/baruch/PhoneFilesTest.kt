package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import kotlin.random.Random

/** The files of saved calls: nothing in them may ever be lost. */
class PhoneFilesTest {
    private class Example(val written: String, val id: String, val reads: Boolean, val same: Any?)

    /** As every version so far wrote them, and as none did. What Swift made of each is recorded. */
    private val examples = TestPhone.fixture("saved-calls.jsonl").readLines().map(::JSONObject).filter { it.getString("call") == "read" }.mapNotNull {
        val out = it.opt("out") as? JSONObject
        Example(it.getString("in"), out?.optString("id").orEmpty(), out != null && out.has("id"), plain(out))
    }

    private fun name(id: String) = "calls/$id.json"
    /** Changes it so that it is written again. */
    private fun TestPhone.rewrite(id: String) = perform("renameCall", "id" to id, "name" to "Another title")

    @Test fun readsWhatEveryVersionWroteAndKeepsAllOfIt() {
        assertTrue(examples.count { it.reads } > 20)
        for (example in examples.filter { it.reads }) TestPhone(mapOf(name(example.id) to example.written)).use { phone ->
            phone.load(); phone.rest(1000)
            assertEquals(example.written, 1, phone.last("calls").getJSONArray("calls").length())
            assertEquals("Only opening it changes nothing", example.written, File(phone.folder, name(example.id)).readText())
            phone.rewrite(example.id)
            val was = (example.same as Map<*, *>) - "title"
            val now = plain(phone.saved(example.id)) as Map<*, *>
            assertEquals(example.written, "Another title", now["title"])
            assertEquals(example.written, was, now - "title")
        }
    }

    @Test fun leavesWhatItCannotReadAsItIs() {
        val good = examples.last { it.reads }
        val broken = examples.filter { !it.reads }.map { it.written } + (0 until good.written.length step 7).map { good.written.take(it) } + listOf("[]", "null", "\u0000", "{".repeat(100_000), "[".repeat(100_000))
        val files = broken.withIndex().associate { (i, text) -> "calls/broken $i.json" to text } + (name(good.id) to good.written)
        TestPhone(files).use { phone ->
            // Not even text.
            val bytes = Random(1).nextBytes(3000)
            File(phone.calls, "zz.json").writeBytes(bytes)
            phone.load(); phone.rest(1000)
            assertEquals(1, phone.last("calls").getJSONArray("calls").length())
            assertTrue(phone.last("calls").getString("problem"), phone.last("calls").getString("problem").startsWith("${broken.size} "))
            phone.start(); phone.say("Hello."); phone.rest(5000); phone.rewrite(good.id)
            for ((name, text) in files - name(good.id)) assertEquals(text, File(phone.folder, name).readText())
            assertArrayEquals(bytes, File(phone.calls, "zz.json").readBytes())
            assertEquals(emptyList<String>(), phone.warnings)
        }
    }

    @Test fun aFileThatCannotBeWrittenLeavesTheOldOne() {
        TestPhone().use { phone ->
            phone.load(); phone.start(); phone.say("One."); phone.rest(3000)
            val file = File(phone.calls, "${TestPhone.CALL}.json"); val before = file.readText()
            Files.setPosixFilePermissions(phone.calls.toPath(), PosixFilePermissions.fromString("r-x------"))
            phone.say("Two."); phone.rest(5000)
            assertEquals(before, file.readText())
            assertTrue(phone.told.any { it.kind == "calls" && it.json.optString("problem").isNotEmpty() })
            Files.setPosixFilePermissions(phone.calls.toPath(), PosixFilePermissions.fromString("rwx------"))
            phone.say("Three."); phone.rest(5000)
            assertEquals(listOf("One.", "Two.", "Three."), phone.transcript())
            assertEquals("rw-------", PosixFilePermissions.toString(Files.getPosixFilePermissions(file.toPath())))
            assertEquals(listOf(file.name), phone.calls.list()!!.toList())
        }
    }

    private fun TestPhone.mayWrite(may: Boolean) { Files.setPosixFilePermissions(calls.toPath(), PosixFilePermissions.fromString(if (may) "rwx------" else "r-x------")) }
    private fun TestPhone.problem() = last("calls").optString("problem")

    @Test fun aCallThatCouldNotBeSavedIsSavedLaterByItself() {
        TestPhone().use { phone ->
            phone.load(); phone.calls.mkdirs(); phone.mayWrite(false)
            phone.start(); phone.say("One."); phone.rest(3000)
            assertTrue(phone.problem(), phone.problem().startsWith("This call couldn't be saved"))
            phone.mayWrite(true); phone.rest(3000)
            assertEquals("Nothing new was said", listOf("One."), phone.transcript())
            assertEquals("", phone.problem())
            // Full again until after the end.
            phone.mayWrite(false)
            phone.say("Two."); phone.perform("stop", "text" to "user"); phone.rest(100_000)
            assertEquals(listOf("One."), phone.transcript())
            phone.perform("renameCall", "id" to TestPhone.CALL, "name" to "The newest title"); phone.rest(1000)
            assertTrue(phone.problem().isNotEmpty())
            phone.mayWrite(true); phone.rest(31_000)
            assertEquals(listOf("One.", "Two."), phone.transcript())
            assertEquals("The newest title", phone.saved().getString("title"))
            assertEquals("", phone.problem())
            // Once is enough.
            File(phone.calls, "${TestPhone.CALL}.json").writeText("as it is"); phone.rest(200_000)
            assertEquals("as it is", File(phone.calls, "${TestPhone.CALL}.json").readText())
        }
    }

    @Test fun aCallThatStaysUnsavedIsToldOnce() {
        TestPhone().use { phone ->
            fun times() = phone.told.count { it.kind == "usage" && it.json.getJSONObject("values").optString("code") == "call_not_saved" }
            phone.load(); phone.calls.mkdirs(); phone.mayWrite(false)
            phone.start(); phone.say("One."); phone.perform("stop", "text" to "user"); phone.rest(100_000)
            assertEquals(1, times())
            // What failed counts again from here, but this is still the same failure.
            phone.start("AAAAAAAA-0000-4000-8000-000000000002"); phone.rest(100_000)
            assertEquals(1, times())
            phone.say("Two."); phone.rest(100_000)
            assertEquals(2, times())
        }
    }

    @Test fun whatIsNotSavedIsNamedAndTheEndSaysSo() {
        val keyless = TestPhone.settings().put("hasKey", false)
        fun TestPhone.unsaved() = last("calls").texts("unsaved")
        for (isFull in listOf(false, true)) TestPhone(settings = keyless).use { phone ->
            phone.load(); phone.calls.mkdirs(); phone.mayWrite(!isFull)
            phone.start(); phone.say("One."); phone.perform("stop", "text" to "user")
            // Not before it is known. Nothing came of it yet that could still fail.
            assertEquals(1, phone.told.count { it.kind == "done" })
            assertEquals(isFull, phone.last("done").optBoolean("isUnsaved"))
            assertTrue(phone.last("done").getBoolean("isSaved"))
            phone.rest(1000)
            assertEquals(if (isFull) listOf(TestPhone.CALL) else emptyList(), phone.unsaved())
            assertEquals("Only told when it is so", isFull, phone.last("calls").has("unsaved"))
            phone.mayWrite(true); phone.perform("saveAgain"); phone.rest(200)
            assertEquals(emptyList<String>(), phone.unsaved())
            assertEquals(listOf("One."), phone.transcript())
            assertEquals(1, phone.told.count { it.kind == "done" })
        }
    }

    @Test fun aCallCanBeOpenedAgain() = TestPhone(mapOf(name(examples.first { it.reads }.id) to examples.first { it.reads }.written)).use { phone ->
        val id = examples.first { it.reads }.id
        phone.load(); phone.rest(1000)
        // After a while, and before anyone was told that it was closed.
        for (wait in listOf(5000L, 0L, 50L, 5000L)) {
            val before = phone.told.count { it.kind == "report" }
            phone.perform("open", "id" to id); phone.rest(3000)
            assertEquals("Told each time", before + 1, phone.told.count { it.kind == "report" })
            assertEquals(id, phone.last("report").getJSONObject("call").getString("id"))
            phone.perform("open"); phone.rest(wait)
        }
    }

    @Test fun openingItTriesAtOnceAndOtherCallsDoNotHideTheProblem() {
        val good = examples.last { it.reads }
        TestPhone(mapOf(name(good.id) to good.written, "calls/broken.json" to "{ no call")).use { phone ->
            phone.load(); phone.mayWrite(false)
            phone.start(); phone.say("One."); phone.perform("stop", "text" to "user"); phone.rest(3000)
            phone.mayWrite(true)
            phone.rewrite(good.id); phone.rest(1000)
            assertTrue("The other one still isn't saved", phone.problem().startsWith("This call couldn't be saved"))
            phone.perform("open", "id" to TestPhone.CALL); phone.rest(1000)
            assertEquals(listOf("One."), phone.transcript())
            assertEquals("", phone.problem())
            assertEquals("{ no call", File(phone.calls, "broken.json").readText())
        }
    }

    @Test fun aDeletedCallDoesNotComeBackAndItIsNotTriedAllTheTime() {
        TestPhone().use { phone ->
            phone.load(); phone.calls.mkdirs(); phone.mayWrite(false)
            phone.start(); phone.say("One."); phone.perform("stop", "text" to "user"); phone.rest(60_000)
            // How often the time comes with nothing else to do.
            var times = 0; val end = phone.ms + 600_000
            phone.until(end) { times++ }
            assertTrue("$times times in ten minutes", times in 10..100)
            phone.perform("delete", "ids" to JSONArray(listOf(TestPhone.CALL))); phone.rest(1000)
            assertEquals("", phone.problem())
            phone.mayWrite(true); phone.rest(200_000)
            assertEquals(emptyList<String>(), phone.calls.list()!!.toList())
        }
    }

    /** Not every failure of a file is an IOException. Here the path itself is refused. */
    @Test fun whateverGoesWrongWithAFileIsToldAndTheCallGoesOn() {
        val told = mutableListOf<Pair<String, JSONObject>>()
        val temporary = Files.createTempDirectory("phone").toFile()
        var ms = 1_000_000L
        val core = PhoneCore(File(temporary, "not\u0000allowed"), TestPhone.settings(), temporary, { ms }, { 1_790_000_000 + ms / 1000.0 }, warn = {}) { kind, _, body -> told += kind to JSONObject(String(body)) }
        fun perform(command: JSONObject) = core.perform(command.toString().toByteArray())
        fun rest() = repeat(10) { ms += 500; core.pass() }
        try {
            while (core.load()) { /* there is none */ }
            perform(JSONObject().put("kind", "start").put("start", JSONObject().put("id", TestPhone.CALL).put("appName", "Zoom").put("participants", JSONArray()).put("background", "").put("microphoneOnly", false)))
            for (text in listOf("One.", "Two.")) {
                perform(JSONObject().put("kind", "line").put("line", JSONObject().put("isMe", false).put("text", text).put("began", 1_790_000_000 + ms / 1000.0).put("ended", 1_790_000_001 + ms / 1000.0).put("language", "english")))
                rest()
            }
            assertTrue(told.last { it.first == "calls" }.second.getString("problem").startsWith("This call couldn't be saved: "))
            assertEquals(2, told.last { it.first == "lines" }.second.getJSONArray("lines").length())
            perform(JSONObject().put("kind", "stop").put("text", "user")); rest()
            perform(JSONObject().put("kind", "delete").put("ids", JSONArray(listOf(TestPhone.CALL)))); rest()
            assertEquals("What can't be deleted stays", 1, told.last { it.first == "calls" }.second.getJSONArray("calls").length())
        } finally {
            core.close()
            temporary.deleteRecursively()
        }
    }

    @Test fun anyTextComesThroughUnchanged() {
        val texts = listOf("🙂👩🏽‍🚀 and 𝒳", "שלום, \"מה\" קורה?", "a\\b/c\u2028d", "nul \u0001 tab\t.", "é e\u0301 İ ß", "<script>&amp;</script>")
        TestPhone().use { phone ->
            phone.load(); phone.start()
            for (text in texts) { phone.say(text, isMe = true); phone.rest(4000) }
            assertEquals(texts, phone.last("lines").getJSONArray("lines").let { all -> List(all.length()) { all.getJSONObject(it).getString("text") } })
            assertEquals(texts, phone.transcript())
        }
    }

    @Test fun aHundredLongCallsOpenAndTheNextOneIsQuick() {
        val line = JSONObject().put("isMe", false).put("text", "What did we agree with Dana about the discount for the renewal in March?")
        fun id(call: Int, line: Int) = "%08X-0000-4000-8000-%012X".format(call, line)
        val files = (1..100).associate { call ->
            val lines = JSONArray((1..1000).map { JSONObject(line.toString()).put("id", id(call, it)).put("time", 800_000_000 + it) })
            name(id(call, 0)) to JSONObject().put("id", id(call, 0)).put("title", "Call $call").put("appName", "Zoom").put("began", 800_000_000 + call).put("duration", 3600).put("isHebrew", false)
                .put("userName", "").put("participants", JSONArray()).put("background", "").put("transcript", lines).put("notes", JSONObject("""{"summary":"S","decisions":[],"followUps":[]}""")).toString()
        }
        TestPhone(files).use { phone ->
            val begin = System.nanoTime()
            phone.load(); phone.rest(1000)
            val loaded = System.nanoTime()
            assertEquals(100, phone.last("calls").getJSONArray("calls").length())
            phone.start()
            repeat(200) { phone.say("And line $it of this one, which is as long as people talk before they stop.", isMe = it % 2 == 0); phone.rest(2000) }
            val talked = System.nanoTime()
            println("Loading 100 calls: ${(loaded - begin) / 1_000_000} ms. 400 seconds of talk: ${(talked - loaded) / 1_000_000} ms")
            assertTrue((talked - loaded) / 1_000_000 < 20_000)
        }
    }
}
