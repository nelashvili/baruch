package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.PosixFilePermissions
import java.security.SecureRandom
import java.time.Instant
import java.time.ZoneId

/**
 * Holds the Blood core and does what it wants done: news, and the files of saved calls. The core decides everything else, and when to come back.
 * All of it on one thread, the one of CallCore.kt.
 */
class PhoneCore(
    private val folder: File, settings: JSONObject, temporary: File,
    /** In milliseconds. It never goes back, and goes on while the phone sleeps. */
    private val clock: () -> Long,
    private val date: () -> Double = { System.currentTimeMillis() / 1000.0 },
    private val zone: () -> ZoneId = ZoneId::systemDefault,
    private val warn: (String) -> Unit, private val tell: (String, Int, ByteArray) -> Unit,
) {
    private class Event(val kind: Kind, val id: Long = 0, val name: String = "", val body: ByteArray = byteArrayOf())
    /** In the order of exports_phone.blood. */
    private enum class Kind { PERFORM, REPLY, SAVED, LOADED, MY_VOICE, WROTE, DELETED, ZONE, TICK, NEWS }

    private val handle: Long
    private var knownZone = zone()
    /** When to come back at the latest, by `clock`. -1 for never. */
    private var wakeAt = clock()
    /** Saved calls that aren't read yet. Null once all are. */
    private var saved: ArrayDeque<File>?

    init {
        val calls = File(folder, "calls").listFiles().orEmpty()
        saved = ArrayDeque(calls.filter { it.name.endsWith(".json") }.sorted())
        calls.filter { it.name.endsWith(PART) }.forEach(File::delete)
        val earlier = File(temporary, "BaruchEarlierCalls")
        earlier.deleteRecursively()  // Of a Baruch that was stopped in the middle of a run.
        val seed = SecureRandom().let { random -> List(4) { random.nextInt() and Int.MAX_VALUE } }
        val setUp = JSONObject().put("settings", settings).put("folder", folder.path).put("transcripts", "$earlier/1-").put("seed", JSONArray(seed)).put("zone", changes(knownZone))
        handle = create(setUp.toString().toByteArray(), clock(), date())
        check(handle != 0L) { "The core can't start" }
        File(folder, MY_VOICE).takeIf(File::exists)?.let { step(Event(Kind.MY_VOICE, body = bytes(it))) }
    }

    fun perform(command: ByteArray) = step(Event(Kind.PERFORM, body = command))
    fun reply(request: Int, reply: ByteArray) = step(Event(Kind.REPLY, request.toLong(), body = reply))

    /** Reads one more of the saved calls. False when there is none left. */
    fun load(): Boolean {
        val file = (saved ?: return false).removeFirstOrNull()
        if (file != null) step(Event(Kind.SAVED, body = bytes(file))) else { saved = null; step(Event(Kind.LOADED)) }
        return true
    }

    /** Does what is due, and returns how long there is nothing more to do. Null for as long as nothing happens. */
    fun pass(): Long? {
        if (zone() != knownZone) {
            knownZone = zone()
            step(Event(Kind.ZONE, body = changes(knownZone).toString().toByteArray()))
        }
        if (wakeAt in 0..clock()) step(Event(Kind.TICK))
        // What is still due then is news.
        if (wakeAt in 0..clock()) step(Event(Kind.NEWS))
        return if (wakeAt < 0) null else maxOf(0, wakeAt - clock())
    }

    /** Only tests do. In the app there is one for as long as it runs. */
    fun close() = close(handle)

    /** One that can't be read isn't JSON either, so the core counts it with those. */
    private fun bytes(file: File) = runCatching(file::readBytes).getOrDefault(byteArrayOf())

    /** A step that stops with a trap has changed nothing. It is tried again, and then with only what mustn't be lost. */
    private fun step(event: Event) {
        for (care in 0..3) {
            val why = IntArray(1)
            val out = step(handle, packed(event), care, why)
            if (out == null) { warn("The core stopped with ${why[0]} at ${event.kind}, $care"); continue }
            return carryOut(ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN))
        }
        // Skipped. Whatever is due would stop again at once.
        wakeAt = clock() + 2000
    }

    private fun packed(event: Event): ByteArray {
        val out = ByteArrayOutputStream(event.body.size + 64)
        fun count(value: Long) {
            var rest = value
            while (rest and 0x7f.inv() != 0L) { out.write((rest and 0x7f or 0x80).toInt()); rest = rest ushr 7 }
            out.write(rest.toInt())
        }
        fun number(value: Long) = count(value shl 1 xor (value shr 63))
        number(clock())
        out.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putDouble(date()).array())
        out.write(event.kind.ordinal)
        number(event.id)
        for (bytes in listOf(event.name.toByteArray(), event.body)) { count(bytes.size.toLong()); out.write(bytes) }
        return out.toByteArray()
    }

    private fun carryOut(wish: ByteBuffer) {
        fun count(): Long {
            var value = 0L; var shift = 0
            while (true) { val byte = wish.get().toLong(); value = value or (byte and 0x7f shl shift); shift += 7; if (byte >= 0) return value }
        }
        fun number() = count().let { it ushr 1 xor -(it and 1) }
        fun bytes() = ByteArray(count().toInt()).also(wish::get)
        wakeAt = number()
        val results = mutableListOf<Event>()
        repeat(count().toInt()) {
            val kind = wish.get().toInt(); val id = number(); val name = String(bytes()); val body = bytes()
            when (kind) {
                0 -> tell(name, id.toInt(), body)
                1 -> results += result(Kind.WROTE, name) { write(File(folder, name), body) }
                2 -> results += result(Kind.DELETED, name) { Files.deleteIfExists(File(folder, name).toPath()) }
                // Without its transcript the notes still help.
                3 -> runCatching { write(File(name), body) }
                4 -> File(name).deleteRecursively()
            }
        }
        results.forEach(::step)
    }

    // MARK: Files

    private fun result(kind: Kind, name: String, work: () -> Unit): Event = try {
        work()
        Event(kind, name = name)
    } catch (e: Exception) {  // Not only an IOException: whatever it is, it must not end the app in the middle of a call.
        // Often in brackets at the end, after the path. The user knows neither.
        val why = generateSequence<Throwable>(e) { it.cause }.last().message ?: e.toString()
        Event(kind, 1, name, why.substringAfterLast('(').substringBefore(')').toByteArray())
    }

    /** All of it or nothing, also if the phone goes off in the middle: what was there stays until the new one is on the disk. */
    private fun write(file: File, body: ByteArray) {
        val directory = file.parentFile!!.toPath()
        if (!Files.isDirectory(directory)) Files.createDirectories(directory, PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")))
        // Another ending, because what ends in .json is a saved call to everyone.
        val part = File(file.path + PART)
        try {
            Files.deleteIfExists(part.toPath())
            Files.createFile(part.toPath(), PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------")))
            FileOutputStream(part).use { it.write(body); it.fd.sync() }
            Files.move(part.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (e: Exception) {
            part.delete()
            throw e
        }
    }

    // MARK: The time zone

    /** The core has no tables of its own: from when on the clocks are ahead by how many seconds, one after the other. */
    private fun changes(zone: ZoneId): JSONObject {
        val rules = zone.rules
        var at = Instant.parse("2000-01-01T00:00:00Z")
        val all = mutableListOf(-100_000_000_000, rules.getOffset(at).totalSeconds.toLong())
        while (all.size < 200) {
            val next = rules.nextTransition(at) ?: break
            at = next.instant
            all += listOf(at.epochSecond, next.offsetAfter.totalSeconds.toLong())
        }
        return JSONObject().put("id", zone.id).put("changes", JSONArray(all))
    }

    private companion object {
        const val MY_VOICE = "my-voice.json"
        const val PART = ".part"
        init { System.loadLibrary("baruch-phone") }
        @JvmStatic external fun create(setUp: ByteArray, ms: Long, date: Double): Long
        @JvmStatic external fun step(handle: Long, event: ByteArray, care: Int, why: IntArray): ByteArray?
        @JvmStatic external fun close(handle: Long)
    }
}
