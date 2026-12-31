package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread

class UsageTest {
    @get:Rule val folder = TemporaryFolder()
    private val file by lazy { File(folder.root, "usage.json") }
    private var time = 1_800_000_000_000L
    private val sent = mutableListOf<JSONObject>()
    private var status: Int? = 200
    private fun log(isOn: Boolean = true, version: String = "0.2") = UsageLog(file, JSONObject().put("app_version", version).put("platform", "android"), isOn, { time }) { sent += JSONObject(String(it)); status }
    private fun UsageLog.tell(name: String = "search_used", vararg values: Pair<String, UsageValue>) = add(name, values.toMap())
    private fun events(batch: Int = 0) = sent[batch].getJSONArray("batch").let { all -> List(all.length(), all::getJSONObject) }
    private fun names(batch: Int = 0) = events(batch).map { it.getString("event") }

    @Test fun theFirstBatchGoesAfterAnHourAndThenOneADay() {
        val log = log()
        log.tell(); log.sendIfDue()
        assertEquals(0, sent.size)
        time += UsageLog.HOUR; log.sendIfDue()
        assertEquals(1, sent.size); assertEquals(0, log.waiting)
        log.tell(); time += UsageLog.DAY - 1; log.sendIfDue()
        assertEquals(1, sent.size)
        time += 1; log.sendIfDue()
        assertEquals(2, sent.size)
        time += UsageLog.DAY; log.sendIfDue()
        assertEquals("Nothing waits, so nothing goes", 2, sent.size)
        assertEquals(events(0)[0].getString("distinct_id"), events(1)[0].getString("distinct_id"))
    }

    @Test fun whatIsSentHasNoPlaceForMore() {
        val log = log()
        log.tell("call_started", "app" to UsageValue.name(UsageApp.WHATSAPP), "files" to UsageValue.number(2), "proactive" to UsageValue.flag(true))
        time += UsageLog.HOUR; log.sendIfDue()
        val event = events().single(); val properties = event.getJSONObject("properties")
        assertEquals(setOf("api_key", "batch"), sent[0].keys().asSequence().toSet())
        assertEquals(setOf("uuid", "event", "timestamp", "properties", "distinct_id"), event.keys().asSequence().toSet())
        assertEquals(setOf("app_version", "platform", "app", "files", "proactive", "\$process_person_profile", "\$geoip_disable"), properties.keys().asSequence().toSet())
        assertEquals("whatsapp", properties.getString("app")); assertEquals(2, properties.getInt("files"))
        assertFalse(properties.getBoolean("\$process_person_profile")); assertTrue(properties.getBoolean("\$geoip_disable"))
    }

    @Test fun itWaitsWhenTheServerIsAwayAndGivesUpWhatIsRefused() {
        val log = log(); log.tell(); time += UsageLog.HOUR
        for (away in listOf(null, 503, 429)) {
            status = away; log.sendIfDue(); assertEquals(1, log.waiting)
            val tries = sent.size; log.sendIfDue(); assertEquals("Not again at once", tries, sent.size)
            time += UsageLog.HOUR
        }
        status = 400; log.sendIfDue(); assertEquals(0, log.waiting)
    }

    @Test fun turningItOffLeavesNothing() {
        val log = log(); log.tell()
        val id = JSONObject(file.readText()).getString("id")
        log.turn(false)
        assertFalse(file.exists())
        log.tell(); time += UsageLog.DAY; log.sendIfDue()
        assertEquals(0, sent.size); assertFalse(file.exists())
        log.turn(true)
        assertFalse(id == JSONObject(file.readText()).getString("id"))
        assertEquals(0, log(isOn = false).waiting)
    }

    @Test fun beforeAnAnswerNothingIsKeptOrSent() {
        val saved = FakePreferences(); val choices = Choices(saved)
        assertNull(choices.sharesUsage); assertFalse(UsageLog.isShared(saved))
        val log = log(isOn = UsageLog.isShared(saved))
        log.begin(emptyList()); log.tell(); time += UsageLog.DAY; log.sendIfDue()
        assertEquals(0, sent.size); assertFalse(file.exists())
        assertNull("Going on without an answer is none", Choices(saved).sharesUsage)
        choices.sharesUsage = true; log.turn(true)
        log.tell("app_opened"); time += UsageLog.HOUR; log.sendIfDue()
        assertEquals(listOf("app_opened"), names())
        assertTrue(Choices(saved).sharesUsage!! && UsageLog.isShared(saved))
    }

    @Test fun noIsRememberedAndLeavesNothing() {
        val saved = FakePreferences(); val log = log(isOn = UsageLog.isShared(saved))
        Choices(saved).sharesUsage = false; log.turn(false)
        log.tell(); time += UsageLog.DAY; log.sendIfDue()
        assertEquals(false, Choices(saved).sharesUsage); assertFalse(UsageLog.isShared(saved))
        assertEquals(0, sent.size); assertFalse(file.exists())
    }

    @Test fun whoeverUsedTheSwitchIsntAskedAgain() {
        for (isOn in listOf(true, false)) {
            val saved = FakePreferences(mutableMapOf("sharesUsage" to isOn))
            assertEquals(isOn, Choices(saved).sharesUsage); assertEquals(isOn, UsageLog.isShared(saved))
        }
    }

    @Test fun whatAnEarlierVersionLeftWaitsForTheAnswer() {
        for (answer in listOf(true, false)) {
            sent.clear()
            log(version = "0.1").apply { begin(emptyList()); tell("call_ended") }
            val left = file.readText()
            time += UsageLog.DAY
            val log = log(isOn = UsageLog.isShared(FakePreferences()))
            log.begin(emptyList()); log.tell(); log.sendIfDue()
            assertEquals(0, sent.size); assertEquals(left, file.readText())
            log.turn(answer); log.sendIfDue()
            assertEquals(answer, file.exists()); assertEquals(if (answer) 1 else 0, sent.size)
            if (answer) { assertEquals(listOf("call_ended"), names()); assertEquals(JSONObject(left).getString("id"), events()[0].getString("distinct_id")) }
            log.turn(false)
        }
    }

    @Test fun itOutlivesTheAppAndADamagedFile() {
        log().apply { repeat(UsageLog.MOST + 20) { tell() } }
        assertEquals(UsageLog.MOST, log().waiting)
        file.writeText("{")
        assertEquals(0, log().waiting)
    }

    @Test fun anEndDuringACallIsBadWhateverItWas() {
        log().begin(emptyList())
        val log = log()
        log.tell("call_started")
        val low = UsageLog.End(time + 5, UsageEnd.LOW_MEMORY, false); val crash = UsageLog.End(time + 3, UsageEnd.CRASH, true); val old = UsageLog.End(time - 5, UsageEnd.CRASH, true)
        time += UsageLog.HOUR
        log(version = "0.3").apply { begin(listOf(low, crash, old)); begin(listOf(low, crash, old)); sendIfDue() }
        assertEquals(listOf("call_started", "ended_badly", "ended_badly", "update"), names())
        val ends = events().filter { it.getString("event") == "ended_badly" }.map { it.getJSONObject("properties") }
        assertEquals(listOf("low_memory" to true, "crash" to false), ends.map { it.getString("reason") to it.getBoolean("during_call") })
    }

    @Test fun anIdleAppThatAndroidEndsIsFine() {
        log().begin(emptyList())
        log().apply { begin(listOf(UsageLog.End(time + 5, UsageEnd.LOW_MEMORY, false))); assertEquals(0, waiting) }
    }

    @Test fun textFromTheSharedCodeIsLeftOut() {
        for (text in listOf("Maya said so", "maya@example.com", "שלום", "", "maya", "a".repeat(31))) assertNull(UsageValue.shared(text))
        assertEquals("by_itself", UsageValue.shared("by_itself")!!.plain)
        val told = mutableListOf<Pair<String, Map<String, UsageValue>>>()
        Usage.report = { name, values -> told += name to values }
        try {
            Usage.shared(JSONObject("""{"name":"call_ended","values":{"ended":"user","answers_asked":"1_to_5","kept":true,"title":"Lunch with Maya","area":"maya","maya":true}}"""), mapOf(UsageKey.PROBLEMS to UsageValue.number(1)))
            Usage.shared(JSONObject("""{"name":"maya","values":{}}"""))
            Usage.forgetProblems()
            repeat(3) { Usage.problem(UsageArea.SOUND, UsageCode.NO_SOUND) }
            assertEquals(1, Usage.problemCount)
        } finally { Usage.report = { _, _ -> }; Usage.forgetProblems() }
        assertEquals(setOf("ended", "answers_asked", "kept", "problems"), told[0].second.keys)
        assertEquals(listOf("call_ended", "error"), told.map { it.first })  // Nothing of an event that isn't known.
    }

    @Test fun everythingIsInTheDocs() {
        val docs = File("../../docs/details.md").readText().substringAfter("\n## Usage\n").substringBefore("\n## ")
        val all = UsageEvent.entries.map { it.told } + UsageKey.entries.map { it.told } + UsageCode.entries.map { it.told } + UsageArea.entries.map { it.told } +
            UsageSetting.entries.map { it.told } + UsageAction.entries.map { it.told } + UsageApp.entries.map { it.told } + UsageEnd.entries.map { it.told } + SetupStep.entries.map { it.told } + listOf("phone_maker")
        assertEquals(emptyList<String>(), all.filter { "`$it`" !in docs })
    }

    @Test fun aClockSetBackDoesntHoldItUp() {
        val log = log(); time += UsageLog.HOUR * 200; status = null
        log.tell(); log.sendIfDue()
        time -= UsageLog.HOUR * 100; status = 200
        log.sendIfDue()
        assertEquals(2, sent.size)
        assertEquals(0, log.waiting)
    }

    @Test fun onlyThePublishedAppIsBaruchs() {
        val middle = "0".repeat(50)
        assertTrue(UsageLog.isBaruchs("8ff70f55" + middle + "f448a5"))
        assertFalse(UsageLog.isBaruchs("8ff70f56" + middle + "f448a5") || UsageLog.isBaruchs("8ff70f55f448a5"))
    }

    @Test fun onlyKnownNamesAreGiven() {
        assertEquals(listOf(UsageApp.PHONE, UsageApp.WHATSAPP, UsageApp.OTHER, UsageApp.OTHER), listOf("com.android.phone", "com.whatsapp", "com.example.secret", null).map(UsageApp::of))
        assertEquals(listOf("samsung", "other"), listOf("Samsung", "Rare Phones").map(UsageLog::maker))
        assertEquals("2026-12-27T00:00:00Z", UsageLog.day(java.time.Instant.parse("2026-12-27T23:41:07Z").toEpochMilli()))
        assertEquals(listOf("0", "1_to_5", "6_to_20", "over_20"), listOf(0, 5, 6, 21).map { amount(it).plain })
    }

    @Test fun itIsPostedAsJSONWithoutTheKindOfPhone() {
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            var request = ""
            val answer = thread { server.accept().use { socket ->
                val from = socket.getInputStream()
                while (!request.endsWith("{}")) request += from.read().toChar()
                socket.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            } }
            assertEquals(200, UsageLog.send("http://127.0.0.1:${server.localPort}/batch/", "{}".toByteArray()))
            answer.join()
            assertTrue(request, request.startsWith("POST /batch/ ") && "User-Agent: Baruch\r\n" in request && "Content-Type: application/json" in request)
        }
        assertNull(UsageLog.send("http://127.0.0.1:1/", "{}".toByteArray()))
    }

    @Test fun aSettingChangedDuringACallSaysSo() {
        val told = mutableListOf<Any?>()
        Usage.report = { _, values -> told += values["during_call"]?.plain }
        try {
            Usage.changed(UsageSetting.AI_KEY, true)
            Usage.isInCall = { true }
            Usage.changed(UsageSetting.AI_KEY, true)
            assertEquals(listOf<Any?>(false, true), told)
        } finally { Usage.report = { _, _ -> }; Usage.isInCall = { false } }
    }
}

class HebrewTest {
    @Test fun hebrewIsKnownByBothItsCodes() {
        assertTrue(listOf("he", "he-IL", "iw_IL", "iw").all(HebrewUse::isHebrew))
        assertTrue(listOf("en-IL", "hr", "", "yi").none(HebrewUse::isHebrew))
    }

    @Test fun aHebrewKeyboardAddedLaterStopsNoCalls() {
        assertTrue(ModelNeeds.needsHebrew(isPicked = false, isLikely = true, wasReady = false))
        assertFalse(ModelNeeds.needsHebrew(isPicked = false, isLikely = true, wasReady = true))
        assertTrue(ModelNeeds.needsHebrew(isPicked = true, isLikely = false, wasReady = false))
        assertFalse("Hebrew notes of an English call", ModelNeeds.needsHebrew(isPicked = true, isLikely = false, wasReady = true))
    }

    private val all = listOf("parakeet", ModelNeeds.HEBREW)
    @Test fun onlyThoseWhoSpeakHebrewWaitForItsModel() {
        val english = ModelNeeds(setOf("parakeet"), needed = false, wanted = false)
        assertTrue(english.isReady(all)); assertFalse(english.isMissing(ModelNeeds.HEBREW)); assertFalse(english.hasHebrew)
        val hebrew = ModelNeeds(setOf("parakeet"), needed = true, wanted = false)
        assertFalse(hebrew.isReady(all)); assertTrue(hebrew.isMissing(ModelNeeds.HEBREW))
        val asked = ModelNeeds(setOf("parakeet"), needed = false, wanted = true)
        assertTrue("Calls in English go on", asked.isReady(all)); assertTrue(asked.isMissing(ModelNeeds.HEBREW))
        val before = ModelNeeds(all.toSet(), needed = false, wanted = false)
        assertTrue("One that is there stays in use", before.isReady(all) && before.hasHebrew)
        assertFalse(ModelNeeds(emptySet(), needed = false, wanted = false).isReady(all))
    }

    @Test fun aFewMisheardClipsAreNotHebrew() {
        assertFalse(LiveTranscriber.wasInHebrew(2, 3)); assertFalse(LiveTranscriber.wasInHebrew(5, 100))
        assertTrue(LiveTranscriber.wasInHebrew(3, 12))
    }
}
