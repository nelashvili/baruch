package com.elashvili.baruch

import org.json.JSONObject
import java.io.File

/** The transcripts of earlier calls that a request names. The shared code writes them for one run and removes them after it. */
object EarlierCalls {
    fun tool(prompt: String): ReadTool {
        val named = Regex("^Transcript: (/.+\\.txt)$", RegexOption.MULTILINE).findAll(prompt).map { it.groupValues[1] }
            .filter { File(it).canonicalPath.contains("/BaruchEarlierCalls/") }.toSet()
        return ReadTool("read_transcript", "Reads the transcript of one of past_calls. path is what stands after \"Transcript:\" there.",
            JSONObject("""{"properties":{"path":{"type":"string"}},"required":["path"],"additionalProperties":false}""")) { input ->
            val path = input.getString("path")
            require(path in named) { "Only the transcripts named in past_calls can be read." }
            File(path).readText()
        }
    }
}
