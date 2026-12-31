package com.elashvili.baruch

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.clickable
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalFoundationApi::class)
@Composable fun HomeScreen(missing: SetupStep?, repair: () -> Unit, openSettings: () -> Unit, openCall: (String) -> Unit) {
    val context = LocalContext.current; val baruch = context.app.baruch
    var search by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(Unit) { baruch.search(search) }  // Android can bring back the words in a new Baruch, which hasn't searched for them.
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var isDeleting by remember { mutableStateOf(false) }
    LazyColumn(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item(key = "top") {
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Words("Leave the notes to me", Modifier.weight(1f), 22.sp, weight = FontWeight.SemiBold)
                IconButton(openSettings) { Icon(Icons.Default.Settings, "Settings", tint = theme.muted) }
            }
        }
        when (missing) {
            SetupStep.DEVELOPER, SetupStep.WIFI, SetupStep.CONNECT -> item(key = "missing") { Banner("Baruch can't hear calls", "Its connection to the phone is gone.", "Connect", repair) }
            else -> if (!context.app.models.isReady) item(key = "missing") { Banner("A speech model is missing", "Baruch needs it to write down what is said.", "Get it", repair) }
        }
        if (baruch.choices.heardHebrew && !baruch.choices.saidNoToHebrew && !context.app.models.includesHebrew) item(key = "hebrew") { QuestionBanner("Was someone speaking Hebrew?", "Baruch can write it down too, with a 1.6 GB download on Wi-Fi.", "Settings", { baruch.choices.saidNoToHebrew = true }, openSettings) }
        // Asked for, but the download failed or the model was damaged. Calls go on without it.
        if (context.app.models.lacksHebrew) item(key = "no hebrew") { Banner("The Hebrew model is missing", "Baruch needs it to write down Hebrew, with a 1.6 GB download on Wi-Fi.", "Get it") { context.app.models.fetch() } }
        if (baruch.lacksKey) item(key = "key") { Banner("No Claude key", "Baruch writes down what is said, without notes or answers.", "Add key", openSettings) }
        if (baruch.hasKey && !baruch.choices.isPrivate && baruch.spending.isOver) item(key = "limit") { Banner("This month's limit is used up", "Baruch writes down what is said, without notes or answers.", "Change", openSettings) }
        if (baruch.offersCalendarNames) item(key = "calendar") {
            val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { baruch.choices.usesCalendarNames = it; baruch.choices.offeredCalendarNames = true; baruch.choicesChanged() }
            QuestionBanner("Use names from your calendar?", "A meeting's guests can help Baruch tell who is speaking. It is also in Settings.", "Yes", { baruch.choices.offeredCalendarNames = true }) { ask.launch(android.Manifest.permission.READ_CALENDAR) }
        }
        (context.app.updater.state as? Updater.State.Ready)?.let { item(key = "update") { UpdateBanner(it.version) } }
        if (context.app.updater.state == Updater.State.Installing) item(key = "installing") { Banner("Updating Baruch…", "It closes when the new version is in place.") }
        item(key = "form") { StartForm() }
        baruch.libraryProblem?.let { item(key = "problem") { Banner(it.title, it.why) } }
        item(key = "calls") {
            if (chosen.isEmpty()) Row(Modifier.fillMaxWidth().padding(top = 12.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Field(search, "Search calls", Modifier.weight(1f)) { search = it; baruch.search(it) }
                if (search.isNotEmpty()) IconButton({ search = ""; baruch.search("") }) { Icon(Icons.Default.Close, "Clear search", tint = theme.muted) }
            } else Row(Modifier.fillMaxWidth().padding(top = 12.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Words("${chosen.size} selected", Modifier.weight(1f))
                IconButton({ isDeleting = true }) { Icon(Icons.Default.Delete, "Delete the selected calls", tint = theme.red) }
                IconButton({ chosen = emptySet() }) { Icon(Icons.Default.Close, "Select none", tint = theme.muted) }
            }
        }
        if (baruch.calls.isEmpty()) item(key = "none") { Note(if (search.isEmpty()) "Your calls will show up here." else "No calls match “$search”.", Modifier.padding(8.dp)) }
        for ((day, calls) in baruch.calls.groupBy { dayName(it.began.atZone(ZoneId.systemDefault()).toLocalDate()) }) {
            item(key = "day $day") { SectionLabel(day, Modifier.padding(start = 8.dp, top = 8.dp)) }
            items(calls, key = { it.id }) { call ->
                val isChosen = call.id in chosen
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (isChosen) theme.wash else theme.window).combinedClickable(
                    onLongClickLabel = "Select", onLongClick = { chosen = chosen + call.id },
                    onClick = { if (chosen.isEmpty()) openCall(call.id) else chosen = if (isChosen) chosen - call.id else chosen + call.id }).padding(8.dp)) {
                    Words(call.title, weight = FontWeight.Medium, lines = 2)
                    val status = if (call.waitsForModel) baruch.local.wait.short else call.status
                    Note(listOfNotNull("Private".takeIf { call.isPrivate }, status ?: "${time(call.began)} · ${length(call.seconds)} · ${call.appName}").joinToString(" · "), color = if (status != null) theme.amber else theme.muted)
                    call.snippet?.let { Words(it, size = 13.sp, color = theme.body, lines = 2) }
                }
            }
        }
        item(key = "end") { Gap(24) }
    }
    if (isDeleting) DeleteDialog(chosen.size, { isDeleting = false }) { baruch.delete(chosen.toList()); chosen = emptySet() }
}

@Composable private fun UpdateBanner(version: String) {
    val context = LocalContext.current; val updater = context.app.updater
    if (updater.isAllowed) Banner("Baruch $version is ready", if (context.app.baruch.choices.updatesAutomatically && !context.app.baruch.hasDraft) "It is installed after you leave Baruch." else null, "Update now", updater::installNow)
    else Banner("Baruch $version is ready", "Allow Baruch to install its own updates. Android asks this once.", "Allow") { context.startActivity(updater.askToAllow()) }
}

@Composable fun DeleteDialog(count: Int, close: () -> Unit, delete: () -> Unit) = AlertDialog(close, title = { Text(if (count == 1) "Delete this call?" else "Delete $count calls?") },
    text = { Text("Its transcript, notes and any recording are gone for good.".let { if (count == 1) it else it.replace("Its", "Their") }) }, containerColor = theme.card,
    confirmButton = { TextButton({ close(); delete() }) { Text("Delete", color = theme.red) } }, dismissButton = { TextButton(close) { Text("Cancel") } })

/** When the user wants an update while a call can't be saved. */
@Composable fun LossDialog() {
    val updater = LocalContext.current.app.updater; val baruch = LocalContext.current.app.baruch
    LaunchedEffect(baruch.unsaved.isEmpty()) { if (baruch.unsaved.isEmpty()) updater.asksAboutLoss = false }
    if (updater.asksAboutLoss) AlertDialog({ updater.asksAboutLoss = false }, title = { Text("Update and lose a call?") }, containerColor = theme.card,
        text = { Text(listOfNotNull(baruch.libraryProblem?.why?.sentence(), "Baruch keeps trying for as long as it runs. The update closes it, and what isn't saved is lost.").joinToString("\n\n")) },
        confirmButton = { TextButton(updater::installAnyway) { Text("Update and lose it", color = theme.red) } }, dismissButton = { TextButton({ updater.asksAboutLoss = false }) { Text("Cancel") } })
}

@Composable private fun StartForm() {
    val context = LocalContext.current; val app = context.app; val baruch = app.baruch; val choices = baruch.choices
    var showsDetails by rememberSaveable { mutableStateOf(baruch.participants.isNotEmpty() || baruch.background.isNotEmpty()) }
    var roomOnly by rememberSaveable { mutableStateOf(false) }
    val state = baruch.listening.state
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Card {
            Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
                Words("Language")
                Tabs(listOf("Automatic" to "automatic", "English" to "english", "Hebrew" to "hebrew"), choices.language) { choices.language = it }
            }
            Line()
            NotesAndAnswers()
            Line()
            Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
                Words("Listen to")
                Tabs(listOf("The call" to false, "Microphone only" to true), roomOnly) { roomOnly = it }
                if (roomOnly) Note("For people in one room. No app is heard.")
            }
            Line()
            FormRow("Your name and background", modifier = Modifier.clickable(onClickLabel = if (showsDetails) "Hide" else "Show") { showsDetails = !showsDetails }) {
                Icon(if (showsDetails) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown, null, tint = theme.muted)
            }
            if (showsDetails) Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), Arrangement.spacedBy(8.dp)) {
                Field(choices.userName, "Your name") { choices.userName = it; baruch.choicesChanged() }
                Field(baruch.participants, "Also on the call, separated by commas") { baruch.participants = it }
                Field(baruch.background, "What it's about, numbers you may need…", lines = 3) { baruch.background = it }
            }
            Line()
            SwitchRow("Keep the recording", "For this call. Otherwise it is deleted ${Recordings.length(choices.keepsSoundFor)} after the call. In many places the others must agree.", baruch.recordings.keepsNext) { baruch.recordings.keepsNext = it }
            Line()
            FormRow("Files", if (baruch.choices.isPrivate) "Not used in private calls." else "Baruch looks in them when the talk needs it.") { AddFiles() }
            FileList()
        }
        when (state) {
            Baruch.Listening.State.OFF -> MainButton(if (baruch.lacksKey) "Start transcript only" else "Start listening", enabled = app.models.isReady) { CallService.start(context, roomOnly) }
            Baruch.Listening.State.WAITING -> MainButton("Waiting for your call. Tap to cancel") { CallService.stop(context) }
            Baruch.Listening.State.ENDING -> MainButton("Writing down the last words…", enabled = false) {}
            else -> MainButton("Getting ready…", enabled = false) {}
        }
    }
}

/** Who writes them. It is remembered, and holds for every call from now on, however it is started. */
@Composable private fun NotesAndAnswers() {
    val baruch = LocalContext.current.app.baruch; val choices = baruch.choices
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
        Words("Notes and answers")
        Tabs(Choices.picks(CallCore.KNOWS_PRIVATE), choices.pick) { choices.pick = it }
        if (choices.isPrivate) { Note(promised(baruch.local.wait)); NotesModel() }
        else Note("From Claude. Sonnet costs half as much as Opus. Haiku costs far less, but its notes leave out more.")
    }
}

/** What a private call is. No notes are promised where there can't be any. */
fun promised(wait: LocalWait) = "Nothing said leaves this phone. " + if (wait == LocalWait.MEMORY || wait == LocalWait.UNUSABLE) "You get the transcript." else "Transcript now, notes after the call."

/** What is still needed for the notes of private calls, and nothing when all is there. Calls never wait for it. */
@Composable fun NotesModel() {
    val app = LocalContext.current.app; val local = app.baruch.local; val model = app.models.forNotes; val progress = model.progress
    when (local.wait) {
        LocalWait.MEMORY, LocalWait.UNUSABLE -> {
            Note(local.wait.told, color = theme.amber)
            if (local.wait == LocalWait.UNUSABLE) SmallButton("Try again") { app.baruch.localPhone.getModel() }
        }
        LocalWait.STUCK -> Note(local.wait.told, color = theme.amber)
        LocalWait.CHARGING, LocalWait.TIME -> {}
        LocalWait.NOT_WANTED, LocalWait.COMING -> if (progress.isRunning) {
            LinearProgressIndicator({ progress.share }, Modifier.fillMaxWidth())
            Note("The model for the notes is on its way, ${size(model.left)} left. It waits for Wi-Fi when there is none. Calls can begin meanwhile, and their notes follow.")
            TextLink("Use mobile data too") { app.baruch.localPhone.getModel(alsoOnMobileData = true) }
        } else {
            progress.problem?.let { Note(it, color = theme.red) }
            Note("The notes need a model on this phone, a ${size(model.size)} download on Wi-Fi. Without it you get only the transcript.")
            SmallButton(if (progress.problem == null) "Get the model" else "Try again", isMain = true) { app.baruch.localPhone.getModel() }
        }
    }
}

@Composable fun AddFiles() {
    val context = LocalContext.current; val baruch = context.app.baruch; val scope = rememberCoroutineScope()
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files: List<Uri> ->
        for (file in files) scope.launch {
            val read = withContext(Dispatchers.IO) { runCatching { Documents.read(context, file) } }
            read.onSuccess(baruch::addFile).onFailure { Usage.problem(UsageArea.FILES, (it as? Documents.Problem)?.code ?: UsageCode.UNREADABLE); baruch.notice = if (it is Documents.Problem) it.message else "This file can't be opened." }
        }
    }
    SmallButton("Add…") { pick.launch(Documents.TYPES) }
}

@Composable fun FileList() {
    val baruch = LocalContext.current.app.baruch
    for (file in baruch.live?.files ?: emptyList()) Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Words(file.name, Modifier.weight(1f), 14.sp, theme.body, lines = 1)
        IconButton({ baruch.removeFile(file.id) }) { Icon(Icons.Default.Close, "Remove ${file.name}", tint = theme.muted) }
    }
}

private fun dayName(day: LocalDate): String {
    val today = LocalDate.now()
    return when {
        day >= today -> "Today"
        day == today.minusDays(1) -> "Yesterday"
        day > today.minusDays(7) -> "Last 7 days"
        else -> day.format(DateTimeFormatter.ofPattern(if (day.year == today.year) "LLLL" else "LLLL yyyy"))
    }
}
fun time(at: java.time.Instant): String = at.atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
/** On a phone in Hebrew it runs from the right. Marked, so that what stands beside it keeps its order. */
fun date(at: java.time.Instant): String = "\u2068${at.atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT))}\u2069"
fun length(seconds: Double): String { val minutes = maxOf(1, Math.round(seconds / 60)); return if (minutes < 60) "$minutes min" else "${minutes / 60} h ${minutes % 60} min" }
