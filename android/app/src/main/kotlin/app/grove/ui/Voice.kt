package app.grove.ui

import androidx.compose.runtime.saveable.rememberSaveable
import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import app.grove.R
import app.grove.core.Draft
import app.grove.core.minutesText
import app.grove.core.parseAll
import app.grove.core.repeatText
import app.grove.core.whenWords
import app.grove.voice.Listener
import app.grove.voice.Speech
import app.grove.voice.Trouble
import app.grove.voice.speech
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Speech often comes in lower case. */
fun heard(d: Draft) = d.copy(title = d.title.replaceFirstChar(Char::uppercase))

/** Listening, then a review. Nothing is saved before the review is confirmed. */
@Composable
fun VoiceScreen() {
    val ui = ui
    val ctx = LocalContext.current
    val prefs = ui.app.settings.now
    val able = remember { ctx.speech() }
    val listener = remember { Listener(ctx, prefs.voice) }
    // Opened again while tasks wait for review, by the widget for example: they are shown first.
    val drafts = ui.app.review
    var review by rememberSaveable { mutableStateOf(drafts.isNotEmpty()) }
    var typing by remember { mutableStateOf(able == Speech.None) }
    var agreed by remember { mutableStateOf(prefs.voiceOnline) }
    var allowed by remember { mutableStateOf(ctx.has(Manifest.permission.RECORD_AUDIO)) }
    var refused by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it; refused = !it }
    val add = rememberAdd()
    val scope = rememberCoroutineScope()

    val online = able == Speech.Online || listener.needsOnline
    val asking = online && !agreed
    val live = !review && !typing && !asking && allowed && listener.trouble == null
    LaunchedEffect(live) { if (live && !listener.listening) listener.start(online) }
    LaunchedEffect(asking, typing) { if (!asking && !typing && !allowed) ask.launch(Manifest.permission.RECORD_AUDIO) }
    // The microphone is never on behind another app. Back in Grove, listening goes on behind what was said before.
    val wanted by rememberUpdatedState(live)
    LifecycleStartEffect(Unit) {
        if (wanted && !listener.listening) listener.start(online)
        onStopOrDispose { listener.close() }
    }
    KeepScreenOn(listener.listening)

    fun read(text: String) {
        drafts += parseAll(text, Instant.now(), ZoneId.systemDefault()).map { heard(it.draft()) }
        review = true
        typing = false
    }
    fun again() {
        review = false
        listener.reset()
        if (allowed && !asking) listener.start(online)
    }

    // Something went wrong after words were heard: they are worth more than the message.
    LaunchedEffect(listener.trouble) {
        val why = listener.trouble ?: return@LaunchedEffect
        if (listener.text.isBlank() || review || typing) return@LaunchedEffect
        read(listener.text)
        ui.tell("Listening stopped. " + why.text)
    }

    when {
        review -> ReviewPage(drafts, onAgain = ::again, onCancel = { drafts.clear(); ui.back() }) { list -> ui.back(); add(list); drafts.clear() }
        typing -> TypePage(listener.text, if (able == Speech.None) "This phone has no speech recognition. Write one task per line." else "One task per line, or separate them with commas.", ui::back, ::read)
        asking -> NoticePage(
            "Speak tasks", "This phone cannot recognise speech by itself, so your voice would go to its speech service, usually Google. Grove never stores the recording.",
            "Allow and speak", { agreed = true; ui.app.settings.update { it.copy(voiceOnline = true) } }, { typing = true },
        )
        refused || listener.trouble == Trouble.Permission -> NoticePage(
            "Speak tasks", Trouble.Permission.text, "Open settings", { ctx.openAppSettings() }, { typing = true },
        )
        listener.trouble != null -> NoticePage("Speak tasks", listener.trouble!!.text, "Try again", { listener.start(online) }, { typing = true })
        else -> ListeningPage(
            listener.text, listener.level, listener.listening, ui::back, { listener.close(); typing = true },
        ) {
            listener.finish(::read)
            scope.launch { delay(2_500); listener.stopWaiting() }
        }
    }
}

fun Context.has(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
fun Context.openAppSettings() = startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

@Composable
private fun KeepScreenOn(on: Boolean) {
    val window = LocalActivity.current?.window ?: return
    DisposableEffect(on) {
        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
}

/** The buttons of a screen, above the gesture bar and the keyboard. */
@Composable
private fun Bottom(content: @Composable () -> Unit) = Box(
    Modifier.fillMaxWidth().background(tokens.background).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
        .padding(horizontal = 16.dp, vertical = 8.dp),
    Alignment.Center,
) {
    FlowRow(Modifier.page(), Arrangement.SpaceBetween, itemVerticalAlignment = Alignment.CenterVertically) { content() }
}

@Composable
fun ListeningPage(text: String, level: Float, listening: Boolean, onCancel: () -> Unit, onType: () -> Unit, onFinish: () -> Unit) {
    var finishing by remember(listening) { mutableStateOf(false) }
    val finish = {
        finishing = true
        onFinish()
    }
    Page("Speak tasks", onCancel, bottom = {
        Bottom {
            QuietButton("Cancel", onCancel, color = tokens.muted)
            QuietButton("Type instead", onType)
            MainButton("Finish", finish, enabled = text.isNotBlank() && !finishing)
        }
    }) {
        Row(Modifier.padding(vertical = 16.dp), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
            val size by animateFloatAsState(if (listening) 1f + level * 0.18f else 1f, label = "level")
            Box(Modifier.size(64.dp), Alignment.Center) {
                Box(Modifier.size(54.dp).scale(size).background(tokens.accentSoft, CircleShape))
                Icon(painterResource(R.drawable.ic_mic), null, Modifier.size(26.dp), tokens.accent)
            }
            Column(Modifier.semantics { liveRegion = LiveRegionMode.Polite }) {
                Text(if (finishing) "One moment" else if (listening) "Listening" else "Starting", color = tokens.ink, style = Type.strong)
                Text("The microphone is ${if (listening) "on" else "off"}", color = tokens.muted, style = Type.small)
            }
        }
        if (text.isBlank()) Text("Say one task or several, like \u201Csubmit the report by Friday 6 pm, call the dentist tomorrow morning\u201D.", color = tokens.muted, style = Type.body)
        else Text(text, color = tokens.ink, style = Type.lead)
    }
}

@Composable
private fun NoticePage(title: String, text: String, action: String, onAction: () -> Unit, onType: () -> Unit) {
    val ui = ui
    Page(title, ui::back, bottom = {
        Bottom {
            QuietButton("Type instead", onType)
            MainButton(action, onAction)
        }
    }) { Text(text, Modifier.padding(top = 8.dp), tokens.ink, style = Type.body) }
}

@Composable
private fun TypePage(start: String, hint: String, onCancel: () -> Unit, onDone: (String) -> Unit) {
    var text by rememberSaveable { mutableStateOf(start) }
    Page("Several tasks", onCancel, bottom = {
        Bottom {
            QuietButton("Cancel", onCancel, color = tokens.muted)
            MainButton("Review", { onDone(text) }, enabled = text.isNotBlank())
        }
    }) {
        Text(hint, color = tokens.muted, style = Type.small)
        Field(text, { text = it.take(10_000) }, "Your tasks", Modifier.fillMaxWidth(), options = KeyboardOptions(KeyboardCapitalization.Sentences))
    }
}

/** Everything understood, still open to change. [onSave] gets all of them at once. */
@Composable
fun ReviewPage(drafts: MutableList<Draft>, onAgain: () -> Unit, onCancel: () -> Unit, onSave: (List<Draft>) -> Unit) {
    val ui = ui
    val n = drafts.size
    var editing by remember { mutableStateOf<Pair<Int, Boolean>?>(null) }
    val today = LocalDate.now()
    val h24 = h24()
    Page(if (n == 1) "1 new task" else "$n new tasks", ui::back, bottom = {
        Bottom {
            QuietButton("Cancel", onCancel, color = tokens.muted)
            QuietButton("Speak again", onAgain)
            MainButton(if (n == 1) "Add 1 task" else "Add $n tasks", { onSave(drafts.toList()) }, enabled = drafts.any { it.title.isNotBlank() })
        }
    }) {
        if (n == 0) Empty("No task heard", "Speak again, or cancel.")
        drafts.forEachIndexed { i, d ->
            Column(
                Modifier.fillMaxWidth().padding(vertical = 6.dp).background(tokens.surface, CardShape).border(1.dp, tokens.line, CardShape)
                    .padding(start = 16.dp, end = 4.dp, bottom = 4.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Field(
                        d.title, { drafts[i] = drafts[i].copy(title = it) }, "Title", Modifier.weight(1f), Type.strong,
                        options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    )
                    IconAction(R.drawable.ic_close, "Remove ${d.title}", { drafts.removeAt(i) }, tokens.muted)
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    d.start?.let { Chip(whenWords(it, today, h24) + if (d.guess) "?" else "", { editing = i to true }, on = !d.guess, label = "When: ${whenWords(it, today, h24)}. Change") }
                    d.deadline?.let { Chip("Due " + lower(whenWords(it, today, h24)) + if (d.guess && d.start == null) "?" else "", { editing = i to false }, on = !(d.guess && d.start == null)) }
                    if (d.start == null && d.deadline == null) Chip("Add time", { editing = i to true }, on = false)
                    if (d.high) Chip("High priority", { drafts[i] = d.copy(high = false) }, icon = R.drawable.ic_close, label = "High priority, remove")
                    d.duration?.let { Chip(minutesText(it), { drafts[i] = d.copy(duration = null) }, icon = R.drawable.ic_close, label = "${minutesText(it)}, remove") }
                    d.repeat?.let { Chip(repeatText(it), { drafts[i] = d.copy(repeat = null) }, icon = R.drawable.ic_close, label = "${repeatText(it)}, remove") }
                    d.list?.let { Chip(it, { drafts[i] = d.copy(list = null) }, icon = R.drawable.ic_close, label = "List $it, remove") }
                }
                if (d.guess) Text("Check the time, it was not clear.", Modifier.padding(bottom = 8.dp), tokens.muted, style = Type.small)
            }
        }
    }
    editing?.let { (i, start) ->
        val d = drafts.getOrNull(i) ?: return@let
        WhenSheet(if (start) "When" else "Deadline", if (start) d.start else d.deadline, { editing = null }) {
            drafts[i] = (if (start) d.copy(start = it) else d.copy(deadline = it)).copy(guess = false)
        }
    }
}
