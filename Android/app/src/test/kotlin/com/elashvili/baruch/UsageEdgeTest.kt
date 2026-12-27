package com.elashvili.baruch

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread

/** What goes wrong while usage waits or is sent. */
class UsageEdgeTest {
    @get:Rule val folder = TemporaryFolder()
    private val file by lazy { File(folder.root, "usage.json") }
    @Volatile private var time = 1_800_000_000_000L
    private val sent = java.util.Collections.synchronizedList(mutableListOf<JSONObject>())
    @Volatile private var status: Int? = 200
    @Volatile private var during: () -> Unit = {}
    private fun log(isOn: Boolean = true) = UsageLog(file, JSONObject().put("app_version", "0.2").put("platform", "android"), isOn, { time }) { sent += JSONObject(String(it)); during(); status }
    private fun UsageLog.tell(name: String = "search_used") = add(name, emptyMap())
    private fun uuids(i: Int) = sent[i].getJSONArray("batch").let { b -> List(b.length()) { b.getJSONObject(it).getString("uuid") } }
    private fun id(i: Int) = sent[i].getJSONArray("batch").getJSONObject(0).getString("distinct_id")

    @Test fun statuses() {
        for (s in listOf(200, 204, 400, 401, 413, 302, 408, 429, 500, 503, null)) {
            file.delete(); sent.clear(); status = s
            val log = log(); log.tell(); time += UsageLog.HOUR; log.sendIfDue()
            val gone = log.waiting == 0
            time += UsageLog.HOUR - 1; log.sendIfDue(); val soon = sent.size
            status = 200; time += 2; log.sendIfDue()
            assertEquals("$s", s == null || s == 302 || s == 408 || s == 429 || s >= 500, !gone)
            assertEquals(1, soon)
            if (sent.size == 2) assertEquals(uuids(0), uuids(1))
        }
    }
    @Test fun offAndOnWhileSending() {
        val log = log(); log.tell(); time += UsageLog.HOUR
        during = { log.turn(false); assertFalse(file.exists()); log.turn(true); log.tell("call_started") }
        log.sendIfDue(); during = {}
        assertEquals(1, log.waiting)
        time += UsageLog.HOUR; log.sendIfDue()
        assertEquals("the first batch of the new ID goes after an hour", 2, sent.size)
        assertNotEquals(id(0), id(1))
    }
    @Test fun offWhileSending() {
        val log = log(); log.tell(); time += UsageLog.HOUR
        during = { log.turn(false) }; log.sendIfDue()
        assertFalse(file.exists()); assertEquals(0, log.waiting)
    }
    @Test fun eventsDuringASendStay() {
        val log = log(); repeat(500) { log.tell() }; time += UsageLog.HOUR
        during = { repeat(7) { log.tell("call_started") }; assertEquals(500, log.waiting) }
        log.sendIfDue(); during = {}
        assertEquals(7, log.waiting); assertEquals(7, log().waiting)
        time += UsageLog.DAY; log.sendIfDue(); assertTrue(uuids(0).intersect(uuids(1).toSet()).isEmpty())
    }
    @Test fun killedMidSendSendsTheSameAgain() {
        val log = log(); log.tell(); time += UsageLog.HOUR
        during = { during = {}; log().sendIfDue() }
        log.sendIfDue()
        assertEquals(2, sent.size); assertEquals(uuids(0), uuids(1))
    }
    @Test fun clock() {
        val log = log(); val t = time
        log.tell(); time = t + UsageLog.HOUR; log.sendIfDue(); assertEquals(1, sent.size)
        log.tell(); time = t - 30 * UsageLog.DAY; log.sendIfDue(); assertEquals(2, sent.size)
        log.tell(); time = t + 365 * UsageLog.DAY; log.sendIfDue(); assertEquals(3, sent.size)
        log.tell(); time = t + 100; log.sendIfDue(); assertEquals(4, sent.size)
    }
    @Test fun clockWrongDuringAFailure() {
        val log = log(); val t = time; status = 503
        log.tell(); time = t + 365 * UsageLog.DAY; log.sendIfDue()
        status = 200; time = t + 3 * UsageLog.DAY; log.sendIfDue()
        assertEquals(2, sent.size)
    }
    @Test fun damagedFiles() {
        val bad = mutableListOf<String>()
        for (text in listOf("", "{", "{}", "[]", """{"id":"x","events":[]}""", """{"id":"x","sentAt":0,"events":[1]}""", """{"id":"x","sentAt":0,"events":[{}]}""", """{"id":"x","sentAt":0,"events":null}""")) {
            sent.clear(); file.writeText(text)
            runCatching { val log = log(); log.tell(); time += UsageLog.DAY; log.sendIfDue(); check(sent.size == 1 && log.waiting == 0) }.onFailure { bad += "$text -> $it" }
        }
        assertEquals(emptyList<String>(), bad)
    }
    @Test fun restartBeforeTheFirstHour() {
        log().tell(); time += UsageLog.HOUR / 2; val b = log(); b.tell(); b.sendIfDue(); assertEquals(0, sent.size)
        time += UsageLog.HOUR / 2; b.sendIfDue(); assertEquals(2, uuids(0).size)
    }
    @Test fun crashAfterOffAndOn() {
        log().begin(emptyList()); val a = log(); a.tell("call_started"); a.turn(false); a.turn(true)
        time += 1000
        val b = log(); b.begin(listOf(UsageLog.End(time - 1, UsageEnd.LOW_MEMORY, false)))
        assertEquals(1, b.waiting)
    }
    @Test fun redirects() {
        ServerSocket(0, 2, InetAddress.getLoopbackAddress()).use { server ->
            val seen = mutableListOf<String>()
            val t = thread { repeat(2) { i -> runCatching { server.accept().use { s ->
                s.soTimeout = 1000; val b = ByteArray(4096); val n = s.getInputStream().read(b); seen += String(b, 0, n).lines().first()
                s.getOutputStream().write((if (i == 0) "HTTP/1.1 302 Found\r\nLocation: /login\r\n" else "HTTP/1.1 200 OK\r\n").plus("Content-Length: 0\r\nConnection: close\r\n\r\n").toByteArray()) } } } }
            val got = UsageLog.send("http://127.0.0.1:${server.localPort}/batch/", "{}".toByteArray()); server.close(); t.join()
            assertEquals(302, got); assertEquals(1, seen.size)
        }
    }
    @Test fun leaks() {
        for (x in listOf("Maya", "/Users/dana/a.docx", "maya@example.com", "us.zoom.maya")) {
            assertNull(UsageValue.shared(x)); assertEquals(UsageApp.OTHER, UsageApp.of(x)); assertEquals("other", UsageLog.maker(x)); assertEquals(UsageLanguage.OTHER, UsageLanguage.of(x))
        }
    }
    @Test fun everyValueIsInTheDocs() {
        val docs = File("../../docs/details.md").readText().substringAfter("\n## Usage\n").substringBefore("\n## ")
        val missing = (UsageStep.entries.map { it.told } + UsageLanguage.entries.map { it.told } + Baruch.Ending.entries.map { it.told } + UsageCode.entries.map { it.told }).filter { "`$it`" !in docs }
        assertEquals(emptyList<String>(), missing)
    }
}
