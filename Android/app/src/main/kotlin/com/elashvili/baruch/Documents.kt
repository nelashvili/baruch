package com.elashvili.baruch

import android.content.Context
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.InputStream
import java.nio.charset.Charset
import java.util.zip.ZipInputStream

/** Reads the text of files the user adds to a call. It stays in memory; the file itself is not kept. */
object Documents {
    /** `pages` has one text for a file without pages. */
    class Read(val name: String, val pages: List<String>, val isPaged: Boolean, val isMarkdown: Boolean)
    class Problem(message: String, val code: UsageCode) : Exception(message)

    val TYPES = arrayOf("application/pdf", "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "application/rtf", "text/*", "application/json")
    private const val MOST_BYTES = 50_000_000L

    /** Waits. */
    fun read(context: Context, uri: Uri): Read {
        var name = uri.lastPathSegment ?: "File"; var size = 0L
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
            if (it.moveToFirst()) { name = it.getString(0) ?: name; size = it.getLong(1) }
        }
        if (size > MOST_BYTES) throw Problem("$name is too big. The limit is 50 MB.", UsageCode.TOO_BIG)
        fun <T> open(work: (InputStream) -> T): T = context.contentResolver.openInputStream(uri)?.use(work) ?: throw Problem("$name can't be opened.", UsageCode.UNREADABLE)
        return when (name.substringAfterLast('.', "").lowercase()) {
            "pdf" -> Read(name, pdf(context, name) { file -> open { from -> file.outputStream().use { from.copyTo(it) } } }, isPaged = true, isMarkdown = false)
            "docx" -> Read(name, listOf(open(::docx) ?: throw Problem("$name can't be read.", UsageCode.UNREADABLE)), isPaged = false, isMarkdown = true)
            "rtf" -> Read(name, listOf(rtf(open { it.readBytes() })), isPaged = false, isMarkdown = false)
            "txt", "text", "md", "markdown", "csv", "json", "log" -> Read(name, listOf(plain(open { it.readBytes() }) ?: throw Problem("$name can't be read.", UsageCode.UNREADABLE)), false, name.endsWith("md") || name.endsWith("markdown"))
            else -> throw Problem("$name can't be used. Baruch reads PDF, Word (.docx), RTF, Markdown and text.", UsageCode.UNSUPPORTED)
        }
    }

    private fun pdf(context: Context, name: String, copy: (File) -> Unit): List<String> {
        if (Build.VERSION.SDK_INT < 35) throw Problem("Reading PDFs needs Android 15 or later.", UsageCode.NEEDS_NEWER_ANDROID)
        val file = File.createTempFile("added", ".pdf", context.cacheDir)
        try {
            copy(file)
            val renderer = try { PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)) }
                catch (e: SecurityException) { throw Problem("$name needs a password.", UsageCode.LOCKED) } catch (e: Exception) { throw Problem("$name can't be opened.", UsageCode.UNREADABLE) }
            return renderer.use { List(it.pageCount) { page -> it.openPage(page).use { open -> open.textContents.joinToString("\n") { part -> part.text } } } }
        } finally { file.delete() }
    }

    /** The paragraphs, with headings as in Markdown. */
    fun docx(from: InputStream): String? {
        val zip = ZipInputStream(from)
        while (true) { if ((zip.nextEntry ?: return null).name == "word/document.xml") break }
        val xml = Xml.newPullParser().apply { setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false); setInput(zip, "UTF-8") }
        val text = StringBuilder(); val line = StringBuilder(); var heading = 0; var isText = false
        while (xml.next() != XmlPullParser.END_DOCUMENT) when (xml.eventType) {
            XmlPullParser.START_TAG -> when (xml.name) {
                "w:t" -> isText = true
                "w:tab" -> line.append('\t')
                "w:br" -> line.append('\n')
                "w:pStyle" -> heading = Regex("^(?:Heading|heading )(\\d)$").find(xml.getAttributeValue(null, "w:val") ?: "")?.groupValues?.get(1)?.toInt() ?: 0
            }
            XmlPullParser.TEXT -> if (isText) line.append(xml.text)
            XmlPullParser.END_TAG -> when (xml.name) {
                "w:t" -> isText = false
                "w:p" -> { if (line.isNotBlank()) text.append(if (heading > 0) "\n${"#".repeat(heading)} " else "").append(line).append('\n'); line.clear(); heading = 0 }
            }
        }
        return text.toString()
    }

    fun rtf(bytes: ByteArray): String {
        val source = String(bytes, Charsets.ISO_8859_1)
        val page = Regex("\\\\ansicpg(\\d+)").find(source)?.groupValues?.get(1)
        val charset = runCatching { Charset.forName("windows-$page") }.getOrDefault(Charset.forName("windows-1252"))
        val text = StringBuilder(); val skipped = ArrayDeque<Boolean>(); var skip = false; var at = 0; var afterUnicode = 0
        while (at < source.length) {
            when (val char = source[at]) {
                '{' -> { skipped.addLast(skip); at++ }
                '}' -> { skip = skipped.removeLastOrNull() ?: false; at++ }
                '\\' -> {
                    val next = source.getOrNull(at + 1)
                    if (next == '\'') {
                        val code = source.substring(at + 2, minOf(at + 4, source.length)).toIntOrNull(16)
                        if (afterUnicode > 0) afterUnicode-- else if (!skip && code != null) text.append(String(byteArrayOf(code.toByte()), charset))
                        at += 4
                    } else if (next != null && next.isLetter()) {
                        val word = Regex("\\\\([a-z]+)(-?\\d+)? ?", RegexOption.IGNORE_CASE).matchAt(source, at)!!
                        at = word.range.last + 1
                        when (word.groupValues[1]) {
                            "par", "line", "row" -> if (!skip) text.append('\n')
                            "tab", "cell" -> if (!skip) text.append('\t')
                            "u" -> { if (!skip) text.append((word.groupValues[2].toInt() and 0xffff).toChar()); afterUnicode = 1 }
                            "fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "footer" -> skip = true
                        }
                    } else { if (next == '*') skip = true else if (!skip && next != null && next in "\\{}") text.append(next); at += 2 }
                }
                else -> { if (char != '\r' && char != '\n') { if (afterUnicode > 0) afterUnicode-- else if (!skip) text.append(char) }; at++ }
            }
        }
        return text.toString()
    }

    private fun plain(bytes: ByteArray): String? {
        val text = when {
            bytes.size > 1 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte() || bytes.size > 1 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte() -> String(bytes, Charsets.UTF_16)
            else -> runCatching { Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString() }.getOrElse { String(bytes, Charset.forName("windows-1255")) }
        }
        return text.takeIf { '\u0000' !in it.take(4_000) }
    }
}
