package app.grove.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import app.grove.R
import app.grove.core.Draft
import app.grove.core.Parsed
import app.grove.core.Span
import app.grove.core.TaskColor
import app.grove.core.add
import app.grove.core.alerts
import app.grove.core.color
import app.grove.core.dateOf
import app.grove.core.deadline
import app.grove.core.duration
import app.grove.core.filter
import app.grove.core.list
import app.grove.core.minutesText
import app.grove.core.name
import app.grove.core.parse
import app.grove.core.repeat
import app.grove.core.repeatText
import app.grove.core.shortDate
import app.grove.core.timeOf
import app.grove.core.title
import app.grove.core.today
import app.grove.core.whenWords
import app.grove.sync.line
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What is being typed, what was understood, and what the person corrected. */
@Stable
class Capture {
    var text by mutableStateOf("")
        private set

    /** Words that stay in the title because their chip was removed: where they start, and what they say. */
    private val ignored = mutableStateListOf<Pair<Int, String>>()

    /** A start or deadline picked by hand; null in the map means "none". */
    private val picked = mutableStateMapOf<String, String?>()

    var color by mutableStateOf<TaskColor?>(null)

    /** The day being looked at. A task whose words name no day gets this one as its deadline. */
    var day by mutableStateOf<LocalDate?>(null)

    private fun read(now: Instant) = parse(text, now, ZoneId.systemDefault(), ignored.map { (at, words) -> at until at + words.length })

    val parsed: Parsed
        get() {
            val p = read(Instant.now())
            val day = day ?: return p
            if (p.start == null && p.deadline == null) return p
            // "6 pm" means that day at six. A time without a day moves on to the next one when it has passed; "tomorrow" does not.
            val zone = ZoneId.systemDefault()
            val early = read(day.atStartOfDay(zone).toInstant())
            val late = read(day.atTime(23, 58).atZone(zone).toInstant())
            fun free(a: String?, b: String?) = a != null && b != null && dateOf(a) == day && dateOf(b) == day.plusDays(1)
            return if (free(early.start, late.start) || free(early.deadline, late.deadline)) early else p
        }

    val draft: Draft
        get() = parsed.draft().let { d ->
            val free = d.start == null && d.deadline == null && d.repeat == null && picked.isEmpty()
            d.copy(
                start = if ("start" in picked) picked["start"] else d.start,
                deadline = if ("deadline" in picked) picked["deadline"] else if (free) day?.toString() else d.deadline,
                color = color,
            )
        }

    fun type(new: String) {
        // Follow the removed words when text before them changes; forget them when they are edited.
        val shift = new.length - text.length
        val kept = ignored.mapNotNull { (at, words) ->
            listOf(at, at + shift).firstOrNull { it >= 0 && new.startsWith(words, it) }?.let { it to words }
        }
        ignored.clear()
        ignored += kept
        text = new
        if (new.isBlank()) {
            picked.clear()
            color = null
        }
    }

    fun remove(span: Span) {
        ignored += span.start to span.text
        picked -= span.kind
    }

    fun pick(kind: String, value: String?) {
        picked[kind] = value
    }

    /** "by" was meant, or was not. */
    fun swap(kind: String) {
        val d = draft
        picked[if (kind == "start") "deadline" else "start"] = if (kind == "start") d.start else d.deadline
        picked[kind] = null
    }

    fun clear() {
        ignored.clear()
        picked.clear()
        color = null
        text = ""
    }
}

/** [day] is where a task goes that names no day itself; [bottom] when nothing below keeps clear of the screen's edge. */
@Composable
fun CaptureBar(day: LocalDate?, today: LocalDate, focus: FocusRequester, bottom: Boolean) {
    val ui = ui
    val capture = ui.app.capture
    SideEffect { capture.day = day }
    val hint = when (day) {
        null -> "Add a task"
        today -> "Add for today"
        today.plusDays(1) -> "Add for tomorrow"
        else -> "Add on ${shortDate(day, today)}"
    }
    LifecycleStartEffect(Unit) { onStopOrDispose { ui.app.settings.update { it.copy(typed = capture.text) } } }
    val save = rememberAdd()
    val send = {
        if (capture.parsed.title.isNotBlank()) {
            save(listOf(capture.draft))
            capture.clear()
        }
    }
    Column(
        Modifier.fillMaxWidth().background(tokens.background)
            // Whichever is taller: the keyboard or the gesture bar. The field is never covered.
            .windowInsetsPadding(WindowInsets.safeDrawing.only(if (bottom) WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom else WindowInsetsSides.Horizontal))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (capture.text.isNotBlank()) Chips(capture)
        Row(
            Modifier.page().background(tokens.surface, CardShape).border(1.dp, tokens.line, CardShape).padding(start = 16.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Field(
                capture.text, capture::type, hint, Modifier.weight(1f).focusRequester(focus), singleLine = true,
                options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                actions = KeyboardActions(onDone = { send() }),
            )
            if (capture.text.isBlank()) IconAction(R.drawable.ic_mic, "Speak tasks", { ui.go(Routes.VOICE) }, tokens.accent)
            else IconAction(R.drawable.ic_send, "Add task", send, tokens.accent, capture.parsed.title.isNotBlank())
        }
    }
}

@Composable
private fun Chips(capture: Capture) {
    val parsed = capture.parsed
    val draft = capture.draft
    val today = LocalDate.now()
    val h24 = h24()
    val lists = ui.app.repo.snapshot.collectAsState().value?.lists.orEmpty()
    var editing by remember { mutableStateOf<String?>(null) }
    // A picked value has no words in the text, so it gets a span of its own.
    val spans = listOf("start" to draft.start, "deadline" to draft.deadline).mapNotNull { (kind, value) ->
        value?.let { parsed.spans.firstOrNull { s -> s.kind == kind } ?: Span(kind, 0, 0, "") }
    } + parsed.spans.filter { it.kind != "start" && it.kind != "deadline" }
    FlowRow(Modifier.page().padding(horizontal = 4.dp), Arrangement.spacedBy(8.dp)) {
        for (s in spans.distinctBy { it.kind }) {
            val text = when (s.kind) {
                "start" -> whenWords(draft.start!!, today, h24)
                "deadline" -> "Due " + lower(whenWords(draft.deadline!!, today, h24))
                "duration" -> parsed.duration?.let(::minutesText)
                "repeat" -> repeatText(parsed.repeat)
                "list" -> parsed.list?.let { name -> lists.firstOrNull { it.name.equals(name, true) }?.name ?: name }
                else -> "High priority"
            } ?: continue
            Box {
                var open by remember(s.kind) { mutableStateOf(false) }
                val isTime = s.kind == "start" || s.kind == "deadline"
                Chip(
                    if (s.guess) "$text?" else text, { if (isTime) open = true else capture.remove(s) }, on = !s.guess,
                    icon = if (isTime) null else R.drawable.ic_close,
                    label = if (isTime) "$text, change or remove" else "$text, remove",
                )
                DropdownMenu(open, { open = false }, containerColor = tokens.surface, shape = ControlShape) {
                    MenuItem("Change") { open = false; editing = s.kind }
                    MenuItem(if (s.kind == "start") "Make it the deadline" else "Not a deadline, plan it then") { open = false; capture.swap(s.kind) }
                    MenuItem("Remove") {
                        open = false
                        if (s.text.isEmpty()) capture.pick(s.kind, null) else capture.remove(s)
                    }
                }
            }
        }
        Swatches(draft.color) { capture.color = it }
    }
    editing?.let { kind ->
        val value = if (kind == "start") draft.start else draft.deadline
        WhenSheet(if (kind == "start") "When" else "Deadline", value, { editing = null }) { capture.pick(kind, it) }
    }
}

@Composable
fun MenuItem(text: String, onClick: () -> Unit) = DropdownMenuItem({ Text(text, color = tokens.ink, style = Type.body) }, onClick)

/** Saves new tasks together, with Undo, and asks for notifications the first time one has a reminder. */
@Composable
fun rememberAdd(): (List<Draft>) -> Unit {
    val ui = ui
    val prefs by ui.app.settings.prefs.collectAsState()
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ui.app.scope.launch { ui.app.alerts.refresh() } }
    return { drafts ->
        ui.act(if (drafts.size == 1) "Added" else "${drafts.size} tasks added") { add(drafts, Instant.now(), prefs.reminder) }
        val reminds = prefs.reminder != null && drafts.any { d -> listOfNotNull(d.start, d.deadline).any { timeOf(it) != null } }
        if (reminds && Build.VERSION.SDK_INT >= 33 && !ui.app.alerts.canNotify && !prefs.askedNotices) {
            ui.app.settings.update { it.copy(askedNotices = true) }
            ask.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}
