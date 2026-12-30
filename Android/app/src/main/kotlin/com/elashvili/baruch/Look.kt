package com.elashvili.baruch

import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.TextRange
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The Mac app's colours (Theme.swift): zinc neutrals, soft tints for status, and teal. */
class Shades(dark: Boolean) {
    private val pick = { light: Long, night: Long -> Color(0xFF000000 or if (dark) night else light) }
    val window = pick(0xFAFAFA, 0x09090B); val card = pick(0xFFFFFF, 0x18181B); val fill = pick(0xF4F4F5, 0x27272A); val raised = pick(0xFFFFFF, 0x3F3F46)
    val border = pick(0xE4E4E7, 0x2E2E33); val text = pick(0x18181B, 0xF4F4F5); val body = pick(0x3F3F46, 0xD4D4D8); val muted = pick(0x6B6B74, 0xA1A1AA)
    val accent = pick(0x0F766E, 0x14B8A6); val onAccent = pick(0xFFFFFF, 0x042F2E); val accentText = pick(0x0F766E, 0x5EEAD4)
    val wash = pick(0xF0FDFA, 0x0F2322); val washBorder = pick(0x99F6E4, 0x1F4A46)
    val recording = pick(0xE11D48, 0xFB5D7C); val red = pick(0xB91C1C, 0xFCA5A5)
    val amber = pick(0x92400E, 0xFCD34D); val amberTint = pick(0xFFFBEB, 0x2A2213); val amberBorder = pick(0xFDE68A, 0x54421A)
}
private val shades = staticCompositionLocalOf { Shades(false) }
val theme: Shades @Composable get() = shades.current

@Composable fun BaruchTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme(); val s = Shades(dark)
    val base = if (dark) darkColorScheme() else lightColorScheme()
    CompositionLocalProvider(shades provides s) {
        MaterialTheme(base.copy(primary = s.accent, onPrimary = s.onAccent, background = s.window, surface = s.card, surfaceContainer = s.card, surfaceContainerHigh = s.card, onSurface = s.text, onBackground = s.text, onSurfaceVariant = s.body, outline = s.border), content = content)
    }
}

/** Text that runs from the right by itself when it is Hebrew. */
@Composable fun Words(text: String, modifier: Modifier = Modifier, size: TextUnit = 15.sp, color: Color = theme.text, weight: FontWeight = FontWeight.Normal, lines: Int = Int.MAX_VALUE) =
    Text(text, modifier, color, style = TextStyle(fontSize = size, lineHeight = size * 1.4, fontWeight = weight, textDirection = TextDirection.Content), maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable fun Note(text: String, modifier: Modifier = Modifier, color: Color = theme.muted) = Words(text, modifier, 13.sp, color)
@Composable fun SectionLabel(text: String, modifier: Modifier = Modifier) = Words(text, modifier.semantics { heading() }, 13.sp, theme.muted, FontWeight.SemiBold)

@Composable fun Card(modifier: Modifier = Modifier, fill: Color = theme.card, border: Color = theme.border, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(fill).border(1.dp, border, RoundedCornerShape(16.dp)), content = content)

@Composable fun Line() = Box(Modifier.fillMaxWidth().height(1.dp).background(theme.border))

@Composable fun MainButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) =
    Button(onClick, modifier.fillMaxWidth().heightIn(min = 52.dp), enabled, RoundedCornerShape(26.dp)) { Text(text, fontSize = 16.sp) }

@Composable fun SmallButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, isMain: Boolean = false, onClick: () -> Unit) {
    val padding = ButtonDefaults.ContentPadding
    if (isMain) Button(onClick, modifier, enabled, contentPadding = padding) { Text(text, maxLines = 1) }
    else OutlinedButton(onClick, modifier, enabled, border = BorderStroke(1.dp, theme.border), colors = ButtonDefaults.outlinedButtonColors(contentColor = theme.text), contentPadding = padding) { Text(text, maxLines = 1) }
}

@Composable fun FormRow(label: String, detail: String? = null, modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit = {}) =
    Row(modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Words(label); if (detail != null) Note(detail) }
        content()
    }

@Composable fun SwitchRow(label: String, detail: String? = null, isOn: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) =
    FormRow(label, detail, Modifier.toggleable(isOn, enabled, Role.Switch, onValueChange = onChange)) {
        Switch(isOn, null, enabled = enabled, colors = SwitchDefaults.colors(uncheckedTrackColor = theme.fill, uncheckedBorderColor = theme.border))
    }

/** `options` are what is shown and what it stands for. */
@Composable fun <T> Tabs(options: List<Pair<String, T>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) =
    // In a second row if large text needs it.
    FlowRow(modifier.clip(RoundedCornerShape(20.dp)).background(theme.fill).padding(3.dp)) {
        for ((name, value) in options) {
            val isOn = value == selected
            Box(Modifier.clip(RoundedCornerShape(17.dp)).background(if (isOn) theme.raised else Color.Transparent).selectable(isOn, role = Role.Tab) { onSelect(value) }
                .heightIn(min = 34.dp).padding(horizontal = 12.dp), Alignment.Center) { Words(name, size = 14.sp, color = if (isOn) theme.text else theme.muted, weight = if (isOn) FontWeight.Medium else FontWeight.Normal, lines = 1) }
        }
    }

@Composable fun Field(value: String, prompt: String, modifier: Modifier = Modifier, lines: Int = 1, keyboard: KeyboardOptions = KeyboardOptions.Default, hides: VisualTransformation = VisualTransformation.None, onChange: (String) -> Unit) {
    // The cursor begins after what is already there.
    var typed by remember { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }
    if (typed.text != value) typed = TextFieldValue(value, TextRange(value.length))
    BasicTextField(typed, { typed = it; if (it.text != value) onChange(it.text) }, modifier.fillMaxWidth().semantics { contentDescription = prompt }, singleLine = lines == 1, minLines = lines, keyboardOptions = keyboard, visualTransformation = hides,
        textStyle = TextStyle(theme.text, 15.sp, textDirection = TextDirection.Content), cursorBrush = SolidColor(theme.accent)) { field ->
        Box(Modifier.clip(RoundedCornerShape(12.dp)).background(theme.fill).padding(horizontal = 12.dp, vertical = 11.dp)) { if (value.isEmpty()) Words(prompt, color = theme.muted); field() }
    }
}

@Composable fun Banner(title: String, detail: String? = null, action: String? = null, onAction: () -> Unit = {}) = QuestionBanner(title, detail, action, null, onAction)

/** One that can also be answered with no. */
@Composable fun QuestionBanner(title: String, detail: String?, action: String?, onNo: (() -> Unit)?, onAction: () -> Unit) =
    Card(fill = theme.amberTint, border = theme.amberBorder) {
        Row(Modifier.padding(start = 16.dp, end = 8.dp, top = 10.dp, bottom = 10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Words(title, size = 14.sp, color = theme.amber, weight = FontWeight.Medium); if (detail != null) Note(detail, color = theme.body) }
            if (onNo != null) SmallButton("No", onClick = onNo)
            if (action != null) SmallButton(action, onClick = onAction)
        }
    }

@Composable fun Bullets(items: List<String>, size: TextUnit = 15.sp) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for (item in items) Words("•  $item", Modifier.fillMaxWidth(), size, theme.body)
}

/** A summary: lines that begin with "- " are points. */
@Composable fun Summary(text: String) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for (line in text.lines().filter(String::isNotBlank)) Words(if (line.startsWith("- ")) "•  ${line.drop(2)}" else line, Modifier.fillMaxWidth(), color = theme.body)
}

@Composable fun Facts(facts: List<Fact>) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for (fact in facts) Column { Words(fact.text, size = 15.sp); Note(fact.source) }
}

@Composable fun Gap(size: Int) = Spacer(Modifier.height(size.dp).width(size.dp))
@Composable fun TextLink(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Words(text, modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button, onClick = onClick).padding(8.dp), 14.sp, theme.accentText, FontWeight.Medium)
