package com.elashvili.baruch

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlin.concurrent.thread

@Composable fun ReportScreen(id: String, close: () -> Unit) {
    val context = LocalContext.current; val baruch = context.app.baruch
    var picked by rememberSaveable { mutableStateOf(Tab.SUMMARY) }
    var isRenaming by remember { mutableStateOf(false) }
    var isDeletingSound by remember { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    var hasMenu by remember { mutableStateOf(false) }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/markdown")) { file ->
        // Asked for again here, since this screen may have been made anew while the user chose where.
        if (file != null) baruch.export(id) { notes ->
            runCatching { context.contentResolver.openOutputStream(file)!!.use { it.write(notes.getString("markdown").toByteArray()) } }
                .onSuccess { Usage.used(UsageAction.EXPORT) }.onFailure { Usage.problem(UsageArea.SAVING, UsageCode.EXPORT_FAILED); baruch.notice = "The file couldn't be saved." }
        }
    }
    val recording = baruch.recordings[id]?.file
    val saveSound = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("audio/mp4")) { file ->
        if (file != null && recording != null) thread {
            val isSaved = runCatching { context.contentResolver.openOutputStream(file)!!.use { to -> recording.inputStream().use { it.copyTo(to) } } }.isSuccess
            if (isSaved) Usage.used(UsageAction.EXPORT_RECORDING) else Usage.problem(UsageArea.SAVING, UsageCode.EXPORT_FAILED)
            Handler(Looper.getMainLooper()).post { baruch.notice = if (isSaved) "The recording is saved." else "The recording couldn't be saved." }
        }
    }
    val report = baruch.report?.takeIf { it.id == id }
    val isPrivate = report?.isPrivate != false  // Not known yet counts as private.
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = theme.text) }
            Box(Modifier.weight(1f))
            IconButton({
                Usage.used(UsageAction.SHARE)
                baruch.export(id) {
                    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_SUBJECT, it.getString("title")).putExtra(Intent.EXTRA_TEXT, Signature.text(it.getString("plain"), isPrivate)).putExtra(Intent.EXTRA_HTML_TEXT, Signature.html(it.getString("html"), isPrivate)), null))
                }
            }) { Icon(Icons.Default.Share, "Share or email the notes", tint = theme.text) }
            Box {
                IconButton({ hasMenu = true }) { Icon(Icons.Default.MoreVert, "More", tint = theme.text) }
                DropdownMenu(hasMenu, { hasMenu = false }, containerColor = theme.card) {
                    @Composable fun item(name: String, act: () -> Unit) = DropdownMenuItem({ Text(name) }, { hasMenu = false; act() })
                    item("Copy the notes") { Usage.used(UsageAction.COPY); baruch.export(id) { context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newHtmlText(it.getString("title"), Signature.text(it.getString("plain"), isPrivate), Signature.html(it.getString("html"), isPrivate))) } }
                    item("Save with transcript as Markdown…") { baruch.export(id) { save.launch(it.getString("fileName")) } }
                    if (recording != null) {
                        item("Share the recording") { Usage.used(UsageAction.SHARE_RECORDING); baruch.export(id) {
                            val link = FileProvider.getUriForFile(context, "${context.packageName}.files", recording, "${it.getString("fileName").removeSuffix(".md")}.m4a")
                            context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("audio/mp4").putExtra(Intent.EXTRA_STREAM, link)
                                .apply { clipData = ClipData.newRawUri(null, link) }.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null))
                        } }
                        item("Save the recording…") { baruch.export(id) { saveSound.launch("${it.getString("fileName").removeSuffix(".md")}.m4a") } }
                        item("Delete the recording…") { isDeletingSound = true }
                    }
                    item("Rename…") { isRenaming = true }
                    item("Delete…") { isDeleting = true }
                }
            }
        }
        if (report == null) return@Column Busy()
        Words(report.title, Modifier.fillMaxWidth().clickable(onClickLabel = "Rename the call") { isRenaming = true }, 22.sp, weight = FontWeight.SemiBold)
        Note((if (report.isPrivate) "Private · " else "") + "${date(report.began)} · ${length(report.seconds)} · ${report.appName}")
        RecordingCard(id)
        // Another call can be opened from a notification, and it may have no translation.
        val tab = if (picked == Tab.TRANSLATION && !report.hasTranslation) Tab.TRANSCRIPT else picked
        Tabs(Tab.entries.filter { it != Tab.TRANSLATION || report.hasTranslation }.map { it.label to it }, tab) { picked = it }
        if (tab != Tab.SUMMARY) key(tab) { Transcript(report.lines, Modifier.weight(1f), id, isTranslated = tab == Tab.TRANSLATION) }
        else SelectionContainer(Modifier.weight(1f)) { Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(12.dp)) { Notes(report, id in baruch.unsaved) { baruch.writeNotes(id) } } }
        if (isRenaming) NameDialog("Rename the call", report.title, null, { isRenaming = false }) { baruch.rename(id, it) }
    }
    if (isDeletingSound) AlertDialog({ isDeletingSound = false }, title = { Text("Delete the recording?") }, text = { Text("It is gone for good. The notes and the transcript stay.") }, containerColor = theme.card,
        confirmButton = { TextButton({ isDeletingSound = false; Usage.used(UsageAction.DELETE_RECORDING); baruch.recordings.delete(id) }) { Text("Delete", color = theme.red) } }, dismissButton = { TextButton({ isDeletingSound = false }) { Text("Cancel") } })
    if (isDeleting) DeleteDialog(1, { isDeleting = false }) { close(); baruch.delete(listOf(id)) }
}

@Composable private fun Notes(report: Report, isUnsaved: Boolean, write: () -> Unit) {
    val local = LocalContext.current.app.baruch.local
    if (report.waitsForModel) {
        Banner(local.wait.short, if (local.wait == LocalWait.NOT_WANTED) null else local.wait.told)
        if (local.wait == LocalWait.NOT_WANTED || local.wait == LocalWait.COMING || local.wait == LocalWait.UNUSABLE) NotesModel()
    } else when (report.state) {
        "writing" -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { Busy(); Note((if (report.isPrivate) "Writing up the call on this phone, which takes some minutes. " else "Writing up the call. ") + if (isUnsaved) "The transcript isn't saved yet." else "The transcript is already saved.") }
        "failed" -> Banner("The notes couldn't be written", report.error?.sentence(), "Try again", write)
        "missing" -> Banner("This call ended before its final notes were written", if (isUnsaved) "The transcript isn't saved yet." else null, "Write them now", write)
    }
    val isReady = report.state == "ready"
    if (isReady || report.summary.isNotEmpty()) {
        SectionLabel(if (isReady) "Summary" else "Summary from during the call")
        Summary(report.summary.ifEmpty { "There wasn't enough said to summarize." })
    }
    if (isReady) {
        SectionLabel("Action items")
        if (report.tasks.isEmpty()) Note("Nobody took on a task in this call.")
        for (task in report.tasks) Column(Modifier.fillMaxWidth()) { Words(task.task, Modifier.fillMaxWidth()); listOfNotNull(task.owner, task.due).takeIf { it.isNotEmpty() }?.let { Note(it.joinToString(" · "), Modifier.fillMaxWidth()) } }
    }
    if (isReady || report.decisions.isNotEmpty()) {
        SectionLabel("Decisions")
        if (report.decisions.isEmpty()) Note("Nothing was decided.") else Bullets(report.decisions)
    }
    if (report.lookups.isNotEmpty()) {
        SectionLabel("Looked up during the call")
        for (lookup in report.lookups) { Note(lookup.query); Facts(lookup.facts) }
        Note("Baruch found these. Nobody said them on the call, and they aren't in what you copy or share.")
    }
    if (report.files.isNotEmpty()) { SectionLabel("Files for the call"); Bullets(report.files); Note("Only their names are kept.") }
    Gap(24)
}
