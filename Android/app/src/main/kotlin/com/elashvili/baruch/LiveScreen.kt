package com.elashvili.baruch

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.elashvili.baruch.Baruch.Listening
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant

enum class Tab(val label: String) { SUMMARY("Summary"), TRANSCRIPT("Transcript"), TRANSLATION("Translation") }

@Composable fun LiveScreen(openSettings: () -> Unit) {
    val context = LocalContext.current; val baruch = context.app.baruch
    val live = baruch.live ?: return
    var picked by rememberSaveable { mutableStateOf(Tab.SUMMARY) }
    if (live.isPrivate) return PrivateCall(live, openSettings)
    // The translation can go away, as when the user stops it.
    val tab = if (picked == Tab.TRANSLATION && !live.showsTranslation) Tab.TRANSCRIPT else picked
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Clock(live, Modifier.weight(1f))
            SmallButton("Stop", enabled = baruch.listening.state == Listening.State.ON) { CallService.stop(context) }
            LiveMenu(live, openSettings)
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Words("Proactive mode", Modifier.weight(1f))
            Switch(baruch.inCall.isProactive, { baruch.forThisCall(baruch.inCall.copy(isProactive = it)) }, Modifier.semantics { contentDescription = "Proactive mode" })
            if (baruch.inCall.looksThingsUp) SmallButton("Look it up", enabled = baruch.hasKey && !live.isLooking) { baruch.lookUp() }
        }
        Warnings(live, openSettings)
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Tabs(Tab.entries.filter { it != Tab.TRANSLATION || live.showsTranslation }.map { it.label to it }, tab, Modifier.weight(1f, fill = false)) { picked = it }
            if (live.offersTranslation && live.translatesTo == null) Box {
                var isOpen by remember { mutableStateOf(false) }
                TextLink("Translate") { isOpen = true }
                DropdownMenu(isOpen, { isOpen = false }, containerColor = theme.card) {
                    Note("Read the call in", Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
                    for ((name, language) in LANGUAGES) DropdownMenuItem({ Text(name) }, { isOpen = false; baruch.translate(language); picked = Tab.TRANSLATION })
                }
            }
        }
        if (tab == Tab.TRANSLATION && live.isTranslationPaused) Note("Claude can't translate right now. Baruch keeps trying.")
        if (tab != Tab.SUMMARY) key(tab) { Transcript(baruch.lines, Modifier.weight(1f), live.id!!, follows = true, isTranslated = tab == Tab.TRANSLATION) }
        else Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), Arrangement.spacedBy(12.dp)) {
            LiveHelp(live)
            if (live.briefing != null && live.answers.isEmpty()) Card { Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) { SectionLabel("Before you start"); SelectionContainer { Summary(live.briefing) } } }
            if (live.summary.isEmpty()) Note(beforeSummary(baruch.hasKey, baruch.inCall.isProactive, live.id in baruch.unsaved))
            else { SectionLabel("So far"); SelectionContainer { Summary(live.summary) } }
            if (live.decisions.isNotEmpty()) { SectionLabel("Decided"); Bullets(live.decisions) }
            Gap(16)
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), Arrangement.spacedBy(16.dp)) { Level("You", true); if (!live.microphoneOnly) Level("Them", false) }
    }
}

/** Only what is said. Nothing on this screen asks an AI. */
@Composable private fun PrivateCall(live: Live, openSettings: () -> Unit) {
    val context = LocalContext.current; val baruch = context.app.baruch
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Clock(live, Modifier.weight(1f))
            SmallButton("Stop", enabled = baruch.listening.state == Listening.State.ON) { CallService.stop(context) }
            LiveMenu(live, openSettings)
        }
        Note(privately(baruch.local.wait))
        Warnings(live, openSettings)
        Transcript(baruch.lines, Modifier.weight(1f), live.id!!, follows = true)
        Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), Arrangement.spacedBy(16.dp)) { Level("You", true); if (!live.microphoneOnly) Level("Them", false) }
    }
}

/** What to expect of a private call while it goes on. */
fun privately(wait: LocalWait) = "Private: nothing said leaves this phone. " + afterwards(wait)
fun afterwards(wait: LocalWait) = when (wait) {
    LocalWait.TIME, LocalWait.CHARGING -> "The notes come after the call."
    LocalWait.STUCK -> "The notes come once Baruch was closed and opened again."
    LocalWait.COMING -> "The notes come when the model for them is there."
    LocalWait.NOT_WANTED, LocalWait.MEMORY, LocalWait.UNUSABLE -> "You get the transcript, without notes."
}

/** In place of the summary, until there is one. */
fun beforeSummary(hasKey: Boolean, isProactive: Boolean, isUnsaved: Boolean) = when {
    !hasKey -> "Add a Claude key in Settings for notes and answers." + if (isUnsaved) "" else " The transcript is being saved."
    !isProactive -> "Proactive mode is off. The notes come after the call."
    else -> "The first summary comes after about a minute."
}

/** What helps right now: the answer, what was looked up, and what to ask. Also in the floating panel. */
@Composable fun LiveHelp(live: Live) {
    val current = live.answers.find { it.id == live.currentAnswer } ?: live.answers.lastOrNull()
    var held by rememberSaveable { mutableStateOf<String?>(null) }
    var hidden by rememberSaveable { mutableStateOf<String?>(null) }
    var folded by rememberSaveable { mutableStateOf<String?>(null) }
    val shown = live.answers.find { it.id == held } ?: current
    if (shown != null) {
        // The user may still be reading it out, so it waits a little after they start talking.
        LaunchedEffect(shown.id, shown.isSpent) { if (shown.isSpent) { delay(5_000); folded = shown.id } }
        AnswerCard(shown, live.translations[shown.question], folded == shown.id && held == null, live.answers, { folded = null; held = it }) { held = null; folded = null }
    }
    val lookup = live.lookups.lastOrNull()
    if (lookup != null && lookup.id != hidden) LookupCard(lookup) { hidden = lookup.id }
    if (live.followUps.isNotEmpty()) Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) { SectionLabel("You could ask"); for (text in live.followUps.take(2)) Column { Words(text, Modifier.fillMaxWidth()); live.translations[text]?.let { Note(it, Modifier.fillMaxWidth()) } } }
}

@Composable private fun AnswerCard(answer: Answer, translation: String?, isFolded: Boolean, all: List<Answer>, open: (String) -> Unit, current: () -> Unit) {
    val context = LocalContext.current
    if (isFolded) return Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(theme.fill).clickable(onClickLabel = "Show this answer again") { open(answer.id) }.padding(12.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Icon(Icons.Default.Check, null, Modifier.size(16.dp), theme.accentText)
        Words(answer.question ?: answer.text, Modifier.weight(1f), 13.sp, theme.muted, lines = 1)
    }
    Card(fill = theme.wash, border = theme.washBorder) {
        Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
            Words(answer.question ?: "Suggested answer", Modifier.fillMaxWidth(), 13.sp, theme.muted, lines = 2)
            if (translation != null) Words(translation, Modifier.fillMaxWidth(), 13.sp, theme.muted, lines = 2)
            when {
                answer.error != null -> Words(answer.error.sentence(), color = theme.red)
                answer.hints.isNotEmpty() -> {
                    val next = answer.hints.indexOfFirst { !it.isCovered }
                    answer.hints.forEachIndexed { i, hint ->
                        Words((if (hint.isCovered) "✓  " else if (i == next) "→  " else "•  ") + hint.text, Modifier.fillMaxWidth(), 16.sp, if (hint.isCovered) theme.muted else theme.text, if (i == next) FontWeight.Medium else FontWeight.Normal)
                    }
                }
                answer.state == "thinking" -> Words("Thinking…", color = theme.muted)
                else -> SelectionContainer { Words(answer.text, Modifier.fillMaxWidth(), 17.sp, if (answer.isSpent) theme.muted else theme.text) }
            }
            val index = all.indexOfFirst { it.id == answer.id }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (answer.state == "done") TextLink("Copy") { context.copy(if (answer.hints.isEmpty()) answer.text else answer.hints.joinToString("\n") { "- ${it.text}" }) }
                if (index > 0) TextLink("Earlier") { open(all[index - 1].id) }
                if (index < all.lastIndex) TextLink("Back to current", onClick = current)
            }
        }
    }
}

@Composable private fun LookupCard(lookup: LookedUp, hide: () -> Unit) = Card {
    Column(Modifier.padding(start = 16.dp, end = 8.dp, bottom = 16.dp), Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            SectionLabel("Looked up" + when (lookup.place) { "web" -> " on the web"; "accounts" -> " in your accounts"; "files" -> " in your files"; "call" -> " about this call"; else -> "" }, Modifier.weight(1f))
            IconButton(hide) { Icon(Icons.Default.Close, "Hide this result", tint = theme.muted) }
        }
        if (lookup.query.isNotEmpty()) Note(lookup.query)
        when (lookup.state) {
            "looking" -> Words("Looking it up…", color = theme.muted)
            "nothing" -> Words("Nothing found.", color = theme.muted)
            "failed" -> Words(lookup.error?.sentence() ?: "It didn't work.", color = theme.red)
            else -> SelectionContainer { Facts(lookup.facts) }
        }
    }
}

/** Also in Settings, where the user may be when the call ends. */
@Composable fun CallIsOver() {
    val context = LocalContext.current
    context.app.baruch.listening.endsAt?.let { end ->
        val left by produceState(10L, end) { while (true) { value = maxOf(0, (end - System.currentTimeMillis() + 999) / 1000); delay(250) } }
        Banner("The call seems to be over", if (context.app.baruch.live?.isPrivate == true) "Saving it in $left s" else "Writing the notes in $left s", "Keep listening") { CallService.keepListening(context) }
    }
}

@Composable private fun Warnings(live: Live, openSettings: () -> Unit) {
    val baruch = LocalContext.current.app.baruch; val listening = baruch.listening
    CallIsOver()
    if (listening.isLoading) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { Busy(); Note("Getting ready to write it down. Nothing is missed.") }
    if (listening.state == Listening.State.ENDING) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { Busy(); Note("Writing down the last words…") }
    if (listening.isSilent) Banner("No sound from ${live.appName} yet", "If someone is talking, check that the call isn't muted.")
    if (!live.isPrivate && baruch.makingPrivate.hasFailed) Banner("This call isn't private", "That didn't work, so Claude still gets what is said. Try again, or stop the call.", "Try again") { baruch.makePrivate() }
    if (!live.isPrivate) live.error?.let { Banner("Notes are paused", it.sentence(), if (!baruch.hasKey) "Add key" else if (baruch.isKeyRefused) "Change key" else null, openSettings) }
    // Now there is still time to make room.
    if (baruch.unsaved.isNotEmpty()) baruch.libraryProblem?.let { Banner(it.title, it.why) }
    if (live.microphoneOnly) Note("Only the microphone is heard." + if (!live.knowsMyVoice && !live.isPrivate) " Baruch doesn't know your voice yet, so suggested answers only come when you ask for one." else "")
}

@Composable private fun LiveMenu(live: Live, openSettings: () -> Unit) {
    val baruch = LocalContext.current.app.baruch; var isOpen by remember { mutableStateOf(false) }
    var isAsking by remember { mutableStateOf(false) }
    @Composable fun item(name: String, enabled: Boolean = true, isOn: Boolean? = null, act: () -> Unit) =
        DropdownMenuItem({ Text(name) }, { act(); isOpen = false }, enabled = enabled, trailingIcon = if (isOn == true) ({ Icon(Icons.Default.Check, "On") }) else null)
    Box {
        IconButton({ isOpen = true }) { Icon(Icons.Default.MoreVert, "More", tint = theme.muted) }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = theme.card) {
            val set = baruch.inCall
            if (!live.isPrivate) {
                item("Answer what was just said", baruch.hasKey) { baruch.answerNow() }
                item("Update the summary now", baruch.hasKey && !live.isUpdatingNotes) { baruch.updateNotes() }
            }
            // Beside the tabs until one is chosen.
            if (!live.isPrivate && live.offersTranslation && live.translatesTo != null) {
                Line()
                Note("Translate to", Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
                for ((name, language) in listOf("None" to null) + LANGUAGES) item(name, isOn = live.translatesTo == language) { baruch.translate(language) }
            }
            if (!live.isPrivate) Line()
            Note("For this call only", Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
            item("Keep the recording", isOn = baruch.recordings.keepsNext) { baruch.recordings.keepsNext = !baruch.recordings.keepsNext }
            if (!live.isPrivate) {
                item("Look things up", isOn = set.looksThingsUp) { baruch.forThisCall(set.copy(looksThingsUp = !set.looksThingsUp)) }
                item("Search the web too", set.looksThingsUp, set.searchesWeb) { baruch.forThisCall(set.copy(searchesWeb = !set.searchesWeb)) }
                if (CallCore.KNOWS_PRIVATE && live.isOn) item("Make this call private…") { isAsking = true }
            }
            Line()
            item("Settings", act = openSettings)
        }
    }
    if (isAsking) AlertDialog({ isAsking = false }, title = { Text("Make this call private?") }, containerColor = theme.card,
        text = { Text("From now on nothing said leaves this phone. What was already sent to Claude can't be taken back. The summary and answers until now go away. ${afterwards(baruch.local.wait)} A private call can't be changed back.") },
        confirmButton = { TextButton({ isAsking = false; baruch.makePrivate() }) { Text("Make it private") } }, dismissButton = { TextButton({ isAsking = false }) { Text("Cancel") } })
}

@Composable fun Clock(live: Live, modifier: Modifier = Modifier) {
    val seconds by produceState(0L, live.began) { while (true) { value = live.began?.let { Instant.now().epochSecond - it.epochSecond } ?: 0; delay(500) } }
    Row(modifier, Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Box(Modifier.size(9.dp).clip(CircleShape).background(theme.recording))
        Words((if (seconds >= 3600) "%d:%02d:%02d".format(seconds / 3600, seconds / 60 % 60, seconds % 60) else "%d:%02d".format(seconds / 60, seconds % 60)) + (if (live.isPrivate) "  Private" else "") + "  ${live.appName}", weight = FontWeight.Medium, lines = 1)
    }
}

@Composable fun Level(name: String, isMe: Boolean) {
    val baruch = LocalContext.current.app.baruch
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Note(name)
        Box(Modifier.width(72.dp).height(5.dp).clip(CircleShape).background(theme.fill)) {
            Box(Modifier.fillMaxWidth(if (isMe) baruch.myLevel else baruch.theirLevel).fillMaxHeight().background(theme.accent))
        }
    }
}

/** The lines, each speaker's together. A name can be changed by tapping it. */
@Composable fun Transcript(lines: List<Said>, modifier: Modifier, call: String, follows: Boolean = false, isTranslated: Boolean = false) {
    val baruch = LocalContext.current.app.baruch; val list = rememberLazyListState(); val scope = rememberCoroutineScope()
    var renaming by remember { mutableStateOf<String?>(null) }
    if (lines.isEmpty()) return Note("What people say appears here.", modifier)
    val isAtEnd by remember { derivedStateOf { !list.canScrollForward } }
    var stays by remember { mutableStateOf(true) }
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress || isAtEnd) stays = isAtEnd }
    if (follows) LaunchedEffect(lines.size, lines.last().text, if (isTranslated) lines.count { it.translation != null } else 0) { if (stays) list.scrollToItem(lines.lastIndex, 100_000) }
    Box(modifier) {
        LazyColumn(Modifier.fillMaxSize(), list, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            items(lines.size, key = { lines[it].id }) { i ->
                val line = lines[i]
                Column(Modifier.fillMaxWidth()) {
                    if (i == 0 || lines[i - 1].label != line.label) Row(Modifier.padding(top = 10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                        val name = line.changeableName
                        Words(line.label, if (name != null) Modifier.clickable(onClickLabel = "Change this name") { renaming = name } else Modifier, 13.sp, if (line.isMe) theme.accentText else theme.muted, FontWeight.SemiBold)
                        Note(time(line.at))
                    }
                    val translation = line.translation.takeIf { isTranslated }
                    SelectionContainer { Column {
                        Words(translation ?: line.text, Modifier.fillMaxWidth())
                        if (translation != null) Note(line.text, Modifier.fillMaxWidth().padding(bottom = 4.dp))
                    } }
                }
            }
        }
        if (follows && !stays) SmallButton("Latest", Modifier.align(Alignment.BottomCenter), isMain = true) { stays = true; scope.launch { list.scrollToItem(lines.lastIndex, 100_000) } }
    }
    renaming?.let { was -> NameDialog("Who is this?", if (was == "Them" || was.startsWith("Speaker ")) "" else was, "Everything “$was” said in this call gets this name.", { renaming = null }) { baruch.renameSpeaker(call, was, it) } }
}

@Composable fun NameDialog(title: String, name: String, detail: String?, close: () -> Unit, save: (String) -> Unit) {
    var text by remember { mutableStateOf(name) }
    AlertDialog(close, title = { Text(title) }, containerColor = theme.card, text = { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { Field(text, "Name") { text = it }; if (detail != null) Note(detail) } },
        confirmButton = { TextButton({ save(text); close() }, enabled = text.isNotBlank()) { Text("Save") } }, dismissButton = { TextButton(close) { Text("Cancel") } })
}

private val LANGUAGES = listOf("Hebrew" to "hebrew", "English" to "english")
fun String.sentence() = replaceFirstChar(Char::uppercase)
fun Context.copy(text: String) = getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Baruch", text))
