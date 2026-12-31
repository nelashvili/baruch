package com.elashvili.baruch

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** First-time setup, for a phone just as it comes from the shop. A step that is already done never shows. */
enum class SetupStep(val number: Int) : UsageName {
    WELCOME(0), DEVELOPER(1), WIFI(2), CONNECT(2), KEY(3), MODELS(4);

    companion object {
        /** The first thing that is missing, or null. */
        fun next(hasBegun: Boolean, hasDeveloperOptions: Boolean, isPaired: Boolean, hasWifi: Boolean, hasKey: Boolean, hasModels: Boolean): SetupStep? = when {
            !hasBegun && !(isPaired && hasModels) -> WELCOME
            !hasDeveloperOptions -> DEVELOPER
            !isPaired -> if (hasWifi) CONNECT else WIFI
            !hasKey -> KEY
            !hasModels -> MODELS
            else -> null
        }
        fun next(context: Context): SetupStep? = with(context.app) {
            next(baruch.choices.hasBegun, helper.hasDeveloperOptions ?: (helper.isPaired || baruch.choices.hasDeveloperOptions), helper.isPaired, helper.hasWifi(), baruch.hasKey || baruch.choices.goesWithoutKey || baruch.choices.isPrivate, models.isReady)
        }
    }
}

@Composable fun SetupScreen(step: SetupStep, onChange: () -> Unit) {
    val context = LocalContext.current; val baruch = context.app.baruch
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), Arrangement.spacedBy(16.dp)) {
        if (step == SetupStep.WELCOME) Image(painterResource(R.drawable.mark), null, Modifier.padding(top = 32.dp).size(72.dp)) else Note("Step ${step.number} of 4")
        when (step) {
            SetupStep.WELCOME -> {
                Title("Leave the notes to me")
                Words("Baruch writes down your calls as they happen, on this phone. It suggests answers, looks things up, and hands you notes when you hang up. It works with phone calls, WhatsApp, Zoom and Google Meet.", color = theme.body)
                Words("The sound of your calls never leaves the phone, and is deleted soon after the call unless you keep it. If you add a Claude key, the words go to Anthropic, which writes the notes.", color = theme.body)
                Words("Setting up takes about five minutes, plus a ${size(context.app.models.left)} download. You need Wi-Fi.", color = theme.body)
                Note("In many places you must tell the others that you are taking notes.")
                if (!Speech.isSupported) Banner("Baruch won't work on this phone", Speech.TOO_OLD)
                MainButton("Set up Baruch", enabled = Speech.isSupported) { baruch.choices.hasBegun = true; onChange() }
            }
            SetupStep.DEVELOPER -> {
                Title("Turn on developer options")
                Words("Android doesn't let apps hear calls. Baruch gets that access through a setting for developers, which is hidden on every new phone. You don't need to know anything about it.", color = theme.body)
                Steps("Tap the button below. \"About phone\" opens.",
                    "Scroll to the very bottom and tap \"Build number\" seven times. On a Samsung, it is under \"Software information\".",
                    "Type your PIN if the phone asks.", "When it says \"You are now a developer\", come back here.")
                MainButton("Open About phone") { context.open(Settings.ACTION_DEVICE_INFO_SETTINGS) }
                if (context.app.helper.hasDeveloperOptions == null) SmallButton("It's done, go on", Modifier.fillMaxWidth()) { baruch.choices.hasDeveloperOptions = true; onChange() }
                Note((if (Build.VERSION.SDK_INT < 37) "Some banking apps don't open while developer options are on. " else "Other apps can't see that developer options are on. ") + "Leave them on: Baruch can't hear calls without them.")
            }
            SetupStep.WIFI -> {
                Title("Connect to Wi-Fi")
                Words("The next step works only on Wi-Fi. No other device is needed.", color = theme.body)
                MainButton("Open Wi-Fi settings") { context.open(Settings.ACTION_WIFI_SETTINGS) }
            }
            SetupStep.CONNECT -> {
                var isDenied by remember { mutableStateOf(false) }
                fun pair() {
                    context.startForegroundService(Intent(context, PairingService::class.java))
                    context.open(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS, "toggle_adb_wireless")
                }
                // The code is typed into a notification, so this can't go on without them.
                val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) pair() else isDenied = true }
                Title("Connect Baruch to the phone")
                Words("The phone shows a six-digit code, and you type it into Baruch's notification. You do this once.", color = theme.body)
                Steps("Tap the button below. Developer options open.", "Turn on \"Wireless debugging\" and allow it on this network. Then tap its name.",
                    "Tap \"Pair device with pairing code\". A code appears.", "Pull down the notifications, and type the code into Baruch's.")
                if (isDenied) Banner("Notifications are off", "Baruch needs one for the code.", "Allow") {
                    context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
                }
                MainButton("Open settings") {
                    if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) pair() else ask.launch(Manifest.permission.POST_NOTIFICATIONS)
                }
                if (context.app.helper.hasDeveloperOptions == null) TextLink("Settings says developer options are off") { baruch.choices.hasDeveloperOptions = false; onChange() }
                Note("Baruch turns Wireless debugging off again when it doesn't need it.")
            }
            SetupStep.KEY -> {
                Title("Add your Claude key")
                Words("Claude writes the notes and the suggested answers. You pay Anthropic for what you use, and Baruch stops at the monthly limit you set.", color = theme.body)
                Steps("Tap \"Get a key\" and sign in, or make an account.", "Add some credit under Billing.", "Create a key, copy it, and paste it here.")
                SmallButton("Get a key") { context.browse(KEYS) }
                KeyField(onSaved = onChange)
                if (CallCore.KNOWS_PRIVATE) {
                    Note("Or keep your calls private. ${promised(baruch.local.wait)} Claude isn't asked then, so there are no suggested answers. You can change this before each call.")
                    // Whoever picks Claude later is told that the key is missing, without going through this again.
                    SmallButton("Keep calls private, without a key", Modifier.fillMaxWidth()) { baruch.choices.pick = Choices.PRIVATE; baruch.choices.goesWithoutKey = true; onChange() }
                }
                TextLink("Go on without it. Baruch then only writes down what is said.") { baruch.choices.goesWithoutKey = true; onChange() }
            }
            SetupStep.MODELS -> {
                Title("Get the speech models")
                Words("They turn speech into words on this phone, ${if (context.app.models.includesHebrew) "in English and Hebrew" else "in English"}. It is a one-time download, and it goes on when you leave Baruch.", color = theme.body)
                ModelsProgress()
            }
        }
    }
}

/** Asked once, before anything about how Baruch is used is kept or sent. */
@Composable fun UsageQuestion(onAnswer: (Boolean) -> Unit) {
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().background(theme.window).safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), Arrangement.spacedBy(16.dp)) {
        Image(painterResource(R.drawable.mark), null, Modifier.padding(top = 32.dp).size(72.dp))
        Title("Help make Baruch better?")
        Words("Baruch is free. Anonymous usage shows what to improve: which features are used and what fails, sent about once a day.", color = theme.body)
        Words("Never what is said or written, names or files.", color = theme.body)
        TextLink("See everything that is sent") { context.browse(USAGE) }
        MainButton("OK, share") { onAnswer(true) }
        Words("Don't share", Modifier.align(Alignment.CenterHorizontally).clip(CircleShape).clickable(role = Role.Button) { onAnswer(false) }.padding(horizontal = 24.dp, vertical = 14.dp), 14.sp, theme.body)
        Note("You can change this in Settings.", Modifier.align(Alignment.CenterHorizontally))
    }
}

/** A field for the key. It is checked with Anthropic before it is kept. */
@Composable fun KeyField(onSaved: () -> Unit) {
    val baruch = LocalContext.current.app.baruch; val scope = rememberCoroutineScope()
    var key by remember { mutableStateOf("") }
    var isChecking by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Field(key, "Paste your key, sk-ant-…", keyboard = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false), hides = PasswordVisualTransformation()) { key = it.trim(); problem = null }
        problem?.let { Note(it, color = theme.red) }
        SmallButton(if (isChecking) "Checking…" else "Save key", enabled = key.isNotEmpty() && !isChecking, isMain = true) {
            isChecking = true
            scope.launch {
                val refused = withContext(Dispatchers.IO) { baruch.claude.check(key) }
                refused?.code?.let { Usage.problem(UsageArea.ACCOUNT, it, goesOn = false) }
                problem = refused?.why
                isChecking = false
                if (problem == null) { baruch.setKey(key); key = ""; onSaved() }
            }
        }
    }
}

@Composable fun ModelsProgress() {
    val models = LocalContext.current.app.models; val progress = models.progress
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (progress.isRunning) {
            if (progress.isShrinking) LinearProgressIndicator(Modifier.fillMaxWidth()) else LinearProgressIndicator({ progress.share }, Modifier.fillMaxWidth())
            Note(if (progress.isShrinking) "Preparing the Hebrew model…" else "${size(models.left)} left. It waits for Wi-Fi when there is none.")
            if (!progress.isShrinking) TextLink("Use mobile data too") { models.fetch(alsoOnMobileData = true) }
        } else {
            progress.problem?.let { Note(it, color = theme.red) }
            MainButton(if (progress.problem == null) "Download ${size(models.left)}" else "Try again") { models.fetch() }
        }
    }
}

@Composable private fun Title(text: String) = Words(text, size = 26.sp, weight = FontWeight.SemiBold)

@Composable private fun Steps(vararg steps: String) = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    steps.forEachIndexed { i, step ->
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(26.dp).clip(CircleShape).background(theme.fill), Alignment.Center) { Words("${i + 1}", size = 13.sp, weight = FontWeight.SemiBold) }
            Words(step, Modifier.weight(1f))
        }
    }
}

fun size(bytes: Long) = if (bytes >= 1e8) "%.1f GB".format(bytes / 1e9) else "%.0f MB".format(bytes / 1e6)
const val USAGE = "https://github.com/nelashvili/baruch/blob/main/docs/details.md#usage"
const val KEYS = "https://platform.claude.com/settings/keys"
fun Context.browse(link: String) { runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) } }
private fun Context.open(screen: String, highlight: String? = null) =
    try { startActivity(Intent(screen).putExtra(":settings:fragment_args_key", highlight)) } catch (e: ActivityNotFoundException) { startActivity(Intent(Settings.ACTION_SETTINGS)) }
@Composable fun Busy() = CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
