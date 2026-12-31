package com.elashvili.baruch

import android.Manifest
import android.app.StatusBarManager
import android.content.ComponentName
import android.graphics.drawable.Icon as TileIcon
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** What holds for every call, as on the Mac, and what only the phone needs. */
@Composable fun SettingsScreen(close: () -> Unit) {
    val context = LocalContext.current; val app = context.app; val baruch = app.baruch; val choices = baruch.choices
    var hasCalendar by remember { mutableStateOf(baruch.accounts.hasCalendar) }
    val askCalendar = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasCalendar = it; baruch.choicesChanged(); if (!it) baruch.notice = "Allow the calendar for Baruch in Android's settings." }
    val askForNames = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasCalendar = it; choices.usesCalendarNames = it; baruch.choicesChanged(); if (!it) baruch.notice = "Allow the calendar for Baruch in Android's settings." }
    fun change(set: () -> Unit): () -> Unit = { set(); baruch.choicesChanged() }
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = theme.text) }
            Words("Settings", size = 22.sp, weight = FontWeight.SemiBold)
        }
        CallIsOver()
        SectionLabel("Claude")
        ClaudeCard()
        Note("Pick who writes the notes and answers on the start screen: Claude, or for private calls this phone.", Modifier.padding(horizontal = 16.dp))
        if (CallCore.KNOWS_PRIVATE) {
            SectionLabel("Private calls")
            PrivateCard()
        }
        SectionLabel("During a call")
        Card {
            SwitchRow("Proactive mode", (if (choices.looksThingsUp) "Suggests answers, keeps a summary, looks things up as people talk, and prepares a short briefing as a call starts." else "Suggests answers and keeps a summary as people talk.") + " Off, only the transcript goes on, and the notes come after the call.", choices.isProactive) { change { choices.isProactive = it }(); Usage.changed(UsageSetting.PROACTIVE, it) }
            Line()
            SwitchRow("Look things up", (if (choices.isProactive) "Finds facts as people talk, also without a question: in" else "Only when you ask, with Look it up, because Proactive mode is off. In") + " your calendar, files and past calls. Read-only.", choices.looksThingsUp) { change { choices.looksThingsUp = it }(); Usage.changed(UsageSetting.LOOKS_THINGS_UP, it) }
            Line()
            SwitchRow("Search the web too", "The search words go to Anthropic and a search service. Baruch is told to keep private things out of them, but that isn't certain.", choices.searchesWeb, choices.looksThingsUp) { change { choices.searchesWeb = it }(); Usage.changed(UsageSetting.SEARCHES_WEB, it) }
            Line()
            SwitchRow("Translate with Claude", "When someone speaks another language than the one you picked for the call. The lines and questions to translate go to Claude as people talk.", choices.translatesCalls) { change { choices.translatesCalls = it }(); Usage.changed(UsageSetting.TRANSLATES_WITH_AI, it) }
            Line()
            SwitchRow("Floating panel", "Shows answers on top of the app your call is in.", choices.showsPanel) { choices.showsPanel = it; Usage.changed(UsageSetting.SHOWS_PANEL, it) }
            Line()
            SwitchRow("Hide from screen sharing", "Also from recordings and screenshots.", choices.hidesFromSharing) { choices.hidesFromSharing = it; Usage.changed(UsageSetting.HIDES_FROM_SHARING, it) }
        }
        Note(if (baruch.live?.isOn == true) "The call going on keeps its own Proactive mode, Look things up and Search the web too. Change them in its window." else "Changes in the call window are for that call only.", Modifier.padding(horizontal = 16.dp))
        SectionLabel("Recordings")
        Card {
            FormRow("Delete a recording after", "Until then you can listen to it and keep it. One you keep stays until you delete it.")
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, bottom = 16.dp)) { Tabs(Recordings.CHOICES, choices.keepsSoundFor) { choices.keepsSoundFor = it; Usage.changed(UsageSetting.KEEPS_SOUND, it > 10) } }
        }
        Note("This is for calls from now on.", Modifier.padding(horizontal = 16.dp))
        SectionLabel("Starting")
        Card {
            SwitchRow("Ask when a call begins", "A notification asks whether to take notes.", choices.asksWhenCallBegins) { choices.asksWhenCallBegins = it; Usage.changed(UsageSetting.ASKS_WHEN_CALL_BEGINS, it) }
            Line()
            FormRow("Quick Settings tile", "Starts Baruch from the top of the screen.") {
                SmallButton("Add") {
                    context.getSystemService(StatusBarManager::class.java).requestAddTileService(ComponentName(context, CallTile::class.java), "Baruch", TileIcon.createWithResource(context, R.drawable.note), context.mainExecutor) {}
                }
            }
        }
        SectionLabel("Your accounts")
        Card {
            FormRow("Calendar", if (hasCalendar) "Baruch looks in every calendar on this phone. Read-only." else "Every calendar on this phone. Read-only.") {
                if (!hasCalendar) SmallButton("Connect") { askCalendar.launch(Manifest.permission.READ_CALENDAR) } else Note("Connected")
            }
            Line()
            SwitchRow("Use names from my calendar", "The guests of the meeting that is on help Baruch tell who is speaking. Their names go to Claude, never in a private call.", choices.usesCalendarNames && hasCalendar) {
                choices.offeredCalendarNames = true
                if (it && !hasCalendar) askForNames.launch(Manifest.permission.READ_CALENDAR) else choices.usesCalendarNames = it
            }
        }
        SectionLabel("Languages")
        Card {
            val models = app.models
            FormRow("Hebrew", when {
                models.hasHebrew -> "Written down on this phone, like English."
                models.progress.isRunning && models.includesHebrew -> if (models.isReady) "On its way, on Wi-Fi. English calls can begin meanwhile." else "On its way, on Wi-Fi."
                else -> "Baruch understands only English until you get the Hebrew model, a 1.6 GB download on Wi-Fi."
            }) {
                if (models.hasHebrew) Note("Ready") else if (models.progress.isRunning && models.includesHebrew) Busy()
                else SmallButton("Get it") { choices.understandsHebrew = true; Usage.changed(UsageSetting.UNDERSTANDS_HEBREW, true); models.fetch() }
            }
            if (!models.hasHebrew) models.progress.problem?.let { Note(it, Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp), color = theme.red) }
        }
        SectionLabel("Voices")
        Card {
            SwitchRow("Tell voices apart", "Shows who is speaking when several people are on the other side.", choices.tellsVoicesApart) { change { choices.tellsVoicesApart = it }(); Usage.changed(UsageSetting.TELLS_VOICES_APART, it) }
            if (baruch.live?.knowsMyVoice == true) { Line(); FormRow("Your voice", "Learned from your calls, and kept only on this phone.") { SmallButton("Forget") { baruch.forgetMyVoice() } } }
        }
        val updater = app.updater
        if (updater.isPublished) {
            SectionLabel("Updates")
            Card {
                SwitchRow("Update automatically", "Looks on GitHub at every start and once a day, and installs when you aren't using Baruch.", choices.updatesAutomatically) { choices.updatesAutomatically = it; updater.begin(); Usage.changed(UsageSetting.UPDATES_AUTOMATICALLY, it) }
                Line()
                val state = updater.state
                FormRow(if (state is Updater.State.Ready) "Baruch ${state.version} is ready" else "New versions", when (state) {
                    Updater.State.Idle -> null
                    Updater.State.Checking -> "Checking…"
                    Updater.State.Downloading -> "Downloading the update…"
                    Updater.State.UpToDate -> "This is the newest version."
                    Updater.State.Installing -> "Installing…"
                    is Updater.State.Ready -> if (updater.isAllowed) null else "Allow Baruch to install its own updates. Android asks this once."
                    is Updater.State.Failed -> state.why
                }) {
                    when {
                        state == Updater.State.Checking || state == Updater.State.Downloading || state == Updater.State.Installing -> Busy()
                        state !is Updater.State.Ready -> SmallButton("Check now") { kotlin.concurrent.thread { updater.check() } }
                        updater.isAllowed -> SmallButton("Update now", isMain = true, onClick = updater::installNow)
                        else -> SmallButton("Allow") { context.startActivity(updater.askToAllow()) }
                    }
                }
            }
        }
        if (UsageLog.isActive(context)) {
            SectionLabel("Usage")
            Card {
                SwitchRow("Share anonymous usage", "Which features are used and what fails, sent about once a day. Never what is said or written, names or files.", choices.sharesUsage) { choices.sharesUsage = it; UsageLog.turn(context, it) }
                Row(Modifier.padding(start = 8.dp, bottom = 8.dp)) { TextLink("See everything that is sent") { context.browse("https://github.com/nelashvili/baruch/blob/main/docs/details.md#usage") } }
            }
        }
        var showsLicences by remember { mutableStateOf(false) }
        SectionLabel("About")
        Card { FormRow("Baruch ${remember { context.packageManager.getPackageInfo(context.packageName, 0).versionName }}", "Free software, built with the work of others.") { SmallButton("Licences") { showsLicences = true } } }
        if (showsLicences) AlertDialog({ showsLicences = false }, title = { Text("Licences") }, containerColor = theme.card, confirmButton = { TextButton({ showsLicences = false }) { Text("Close") } }, text = {
            // By paragraph, since it is long.
            val parts = remember { context.assets.open("licences.txt").bufferedReader().readText().split("\n\n") }
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) { items(parts) { Note(it) } }
        })
        Gap(24)
    }
}

@Composable private fun PrivateCard() {
    val app = LocalContext.current.app; val local = app.baruch.local; val model = app.models.forNotes
    var isDeleting by remember { mutableStateOf(false) }
    val space = remember(model.isThere) { size(app.baruch.localPhone.space()) }
    Card {
        if (model.isThere) {
            FormRow("Model for the notes", "Gemma, on this phone. It takes $space.") { SmallButton("Delete model") { isDeleting = true } }
            if (local.wait == LocalWait.UNUSABLE) Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp), Arrangement.spacedBy(8.dp)) { NotesModel() }
        } else Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
            Words("Model for the notes")
            NotesModel()
            if (model.progress.isRunning || model.progress.problem != null) TextLink("Don't get it") { app.baruch.localPhone.deleteModel() }
        }
    }
    if (isDeleting) AlertDialog({ isDeleting = false }, title = { Text("Delete the model?") }, text = { Text("It frees $space. Private calls then have only their transcript, until you get it again.") }, containerColor = theme.card,
        confirmButton = { TextButton({ isDeleting = false; app.baruch.localPhone.deleteModel() }) { Text("Delete", color = theme.red) } }, dismissButton = { TextButton({ isDeleting = false }) { Text("Cancel") } })
}

@Composable private fun ClaudeCard() {
    val context = LocalContext.current; val baruch = context.app.baruch
    var isChanging by remember { mutableStateOf(false) }
    var limit by remember { mutableDoubleStateOf(baruch.spending.limit) }
    Card {
        if (baruch.hasKey && !isChanging) FormRow("API key", "Saved on this phone, encrypted.") {
            SmallButton("Change") { isChanging = true }
        } else Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
            Words("API key")
            Note("Claude writes the notes and answers. You pay Anthropic for what you use.")
            KeyField { isChanging = false }
            Row {
                TextLink("Get a key") { context.browse(KEYS) }
                if (isChanging) { TextLink("Remove the key") { baruch.setKey(null); isChanging = false }; TextLink("Cancel") { isChanging = false } }
            }
        }
        Line()
        FormRow("Monthly limit", "$%.2f used this month. At the limit, notes and answers stop, and the transcript goes on.".format(baruch.spending.spent))
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, bottom = 16.dp)) {
            Tabs(listOf(5.0, 20.0, 50.0, 100.0).map { "$%.0f".format(it) to it }, limit) { limit = it; baruch.setLimit(it) }
        }
    }
}
