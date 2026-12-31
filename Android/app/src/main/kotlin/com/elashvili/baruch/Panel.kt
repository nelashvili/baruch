package com.elashvili.baruch

import android.content.Intent
import android.graphics.PixelFormat
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.LifecycleService
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner

/** Floats over the app the call is in: a small round button that opens by itself when there is something to say. */
class Panel(private val service: LifecycleService) : SavedStateRegistryOwner {
    private val windows = service.getSystemService(WindowManager::class.java)
    // Its own, not the service's, which is already running by the time the panel shows: that is too late to attach to.
    private val life = LifecycleRegistry(this)
    private val states = SavedStateRegistryController.create(this)
    private var view: ComposeView? = null
    override val lifecycle: Lifecycle get() = life
    override val savedStateRegistry: SavedStateRegistry get() = states.savedStateRegistry

    fun show() {
        if (view != null || !Settings.canDrawOverlays(service)) return
        if (!savedStateRegistry.isRestored) states.performRestore(null)
        life.currentState = Lifecycle.State.RESUMED
        val place = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, LayoutParams.TYPE_APPLICATION_OVERLAY,
            // Typing and tapping beside it still go to the call.
            LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_NOT_TOUCH_MODAL or secure(service.app.baruch.choices.hidesFromSharing), PixelFormat.TRANSLUCENT)
        place.gravity = Gravity.TOP or Gravity.END
        place.x = 24; place.y = 320
        view = ComposeView(service).apply {
            setViewTreeLifecycleOwner(this@Panel)
            setViewTreeSavedStateRegistryOwner(this@Panel)
            setContent { BaruchTheme {
                val hides = service.app.baruch.choices.hidesFromSharing
                LaunchedEffect(hides) {
                    val flags = place.flags and LayoutParams.FLAG_SECURE.inv() or secure(hides)
                    if (flags != place.flags) { place.flags = flags; windows.updateViewLayout(this@apply, place) }
                }
                Content { x, y -> place.x = maxOf(0, place.x - x.toInt()); place.y = maxOf(0, place.y + y.toInt()); windows.updateViewLayout(this@apply, place) }
            } }
            windows.addView(this, place)
        }
    }

    private fun secure(hides: Boolean) = if (hides) LayoutParams.FLAG_SECURE else 0

    fun hide() { view?.let(windows::removeView); view = null; if (life.currentState != Lifecycle.State.INITIALIZED) life.currentState = Lifecycle.State.CREATED }

    @Composable private fun Content(move: (Float, Float) -> Unit) {
        val baruch = service.app.baruch; val live = baruch.live ?: return
        val isHidden = baruch.isInFront
        SideEffect { view?.visibility = if (isHidden) View.GONE else View.VISIBLE }
        var isOpen by remember { mutableStateOf(false) }
        val newest = live.answers.lastOrNull()?.id ?: live.lookups.lastOrNull()?.id
        LaunchedEffect(newest) { if (newest != null) isOpen = true }
        val drag = Modifier.pointerInput(Unit) { detectDragGestures { change, by -> change.consume(); move(by.x, by.y) } }
        if (!isOpen) return Box(Modifier.size(52.dp).clip(CircleShape).background(theme.accent).then(drag).clickable(onClickLabel = "Open Baruch's panel") { isOpen = true }, Alignment.Center) {
            Icon(painterResource(R.drawable.note), if (live.isPrivate) "Baruch is listening, private" else "Baruch is listening", tint = theme.onAccent)
        }
        Card(Modifier.width(320.dp)) {
            Row(drag.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Clock(live, Modifier.weight(1f))
                IconButton({ isOpen = false }) { Icon(Icons.Default.KeyboardArrowDown, "Make it small", tint = theme.muted) }
            }
            Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState()).padding(horizontal = 12.dp), Arrangement.spacedBy(10.dp)) {
                if (!live.isPrivate) LiveHelp(live)
                if (live.answers.isEmpty() && live.lookups.isEmpty()) {
                    if (live.briefing != null) Summary(live.briefing) else if (live.summary.isNotEmpty()) Summary(live.summary) else baruch.lines.lastOrNull()?.let { Note(it.text) } ?: Note("Listening…")
                }
            }
            Row(Modifier.fillMaxWidth().padding(4.dp), Arrangement.SpaceBetween) {
                if (baruch.hasKey && !live.isPrivate) TextLink("Answer") { baruch.answerNow() }
                if (baruch.hasKey && !live.isPrivate && baruch.inCall.looksThingsUp) TextLink("Look it up") { baruch.lookUp() }
                TextLink("Open") { isOpen = false; service.startActivity(Intent(service, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                TextLink("Stop") { CallService.stop(service) }
            }
        }
    }
}
