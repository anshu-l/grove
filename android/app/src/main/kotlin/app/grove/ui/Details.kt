package app.grove.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import app.grove.R
import app.grove.core.Edit
import app.grove.core.Record
import app.grove.core.Reminder
import app.grove.core.Repeat
import app.grove.core.STEP
import app.grove.core.Snapshot
import app.grove.core.TASK
import app.grove.core.add
import app.grove.core.addList
import app.grove.core.color
import app.grove.core.dateOf
import app.grove.core.deadline
import app.grove.core.delete
import app.grove.core.done
import app.grove.core.duration
import app.grove.core.editTask
import app.grove.core.high
import app.grove.core.json
import app.grove.core.list
import app.grove.core.minutesText
import app.grove.core.name
import app.grove.core.newId
import app.grove.core.notes
import app.grove.core.passed
import app.grove.core.rank
import app.grove.core.reminderText
import app.grove.core.reminders
import app.grove.core.repeat
import app.grove.core.repeatText
import app.grove.core.series
import app.grove.core.start
import app.grove.core.stepDone
import app.grove.core.title
import app.grove.core.today
import app.grove.core.utc
import app.grove.core.whenWords
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

private enum class Picker { When, Deadline, Duration, List, Reminder, Repeat, Delete }

@Composable
fun DetailsScreen(id: String) {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    val lost by ui.app.repo.lost.collectAsState()
    val s = snap ?: return Page("", ui::back) { Empty("Loading") }
    val t = s.task(id) ?: return Page("", ui::back) { Empty("This task was deleted", "It may have been deleted on your other device.") }
    val now by rememberNow()
    val today = now.toLocalDate()
    val h24 = h24()
    var picker by remember { mutableStateOf<Picker?>(null) }
    var more by rememberSaveable { mutableStateOf(false) }
    fun set(vararg fields: Pair<String, JsonElement>) = ui.edit(id, fields.toMap())

    Page(
        "", ui::back,
        actions = {
            if (t.done == null) QuietButton("Start", { ui.start(t) })
        },
    ) {
        Column(Modifier.imePadding()) {
            // The same circle as in every list.
            Row(Modifier.outdent().fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Tick(t.done != null, (if (t.done != null) "Open again: " else "Done: ") + t.shownTitle) { ui.toggle(t) }
                Box(Modifier.weight(1f).padding(end = 12.dp)) {
                    Saved(
                        t.title, "Title", Type.lead.copy(textDecoration = if (t.done != null) TextDecoration.LineThrough else null),
                        KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    ) { set("title" to json(it.trim())) }
                }
            }
            Conflicts(t, lost[id]?.lost?.mapValues { it.value.v }.orEmpty(), today, h24) { name, v -> set(name to v) }
            Saved(t.notes, "Notes", Type.body, KeyboardOptions(KeyboardCapitalization.Sentences), limit = 100_000) { set("notes" to json(it.ifBlank { null })) }
            Line()
            ValueRow("When", t.start?.let { whenWords(it, today, h24) } ?: "Not planned", { picker = Picker.When })
            ValueRow("Duration", t.duration?.let(::minutesText) ?: "None", { picker = Picker.Duration })
            val late = passed(t.deadline, now) && t.done == null
            ValueRow("Deadline", t.deadline?.let { whenWords(it, today, h24) } ?: "None", { picker = Picker.Deadline }, about = if (late) "Overdue" else null)
            FlowRow(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, itemVerticalAlignment = Alignment.CenterVertically) {
                Text("Colour", color = tokens.ink, style = Type.body)
                // Like ticking, this never asks about later occurrences: they simply take it over.
                Swatches(t.color, Modifier.outdent(), none = true) { ui.save(listOf(Edit(id, TASK, mapOf("color" to json(it?.key))))) }
            }
            ValueRow("List", s.list(t.list)?.name ?: "None", { picker = Picker.List })
            Line()
            Steps(s, t)
            Line()
            val extra = listOfNotNull(
                if (t.high) "High priority" else null,
                t.reminders.firstOrNull()?.let(::reminderText)?.let { if (t.reminders.size > 1) "$it, +${t.reminders.size - 1}" else it },
                t.repeat?.let(::repeatText),
            ).joinToString(". ")
            if (!more) ValueRow("More options", null, { more = true }, about = extra.ifEmpty { "Priority, reminder, repeat" })
            else {
                SwitchRow("High priority", t.high) { set("prio" to json(if (it) 1 else 0)) }
                ValueRow("Reminder", if (t.reminders.isEmpty()) "None" else null, { picker = Picker.Reminder }, about = t.reminders.joinToString("\n", transform = ::reminderText).ifEmpty { null })
                ValueRow("Repeat", if (t.repeat == null) "Never" else null, { picker = Picker.Repeat }, about = t.repeat?.let(::repeatText))
            }
            QuietButton("Delete task", {
                if (t.repeat != null && t.done == null) picker = Picker.Delete
                else {
                    ui.back()
                    ui.act("Deleted: ${t.shownTitle}") { delete(id, LocalDate.now()) }
                }
            }, Modifier.padding(top = 16.dp).outdent(), tokens.attention)
        }
    }

    val close = { picker = null }
    when (picker) {
        null -> Unit
        Picker.When -> WhenSheet("When", t.start, close) { set("start" to json(it)) }
        Picker.Deadline -> WhenSheet("Deadline", t.deadline, close) { set("deadline" to json(it)) }
        Picker.Duration -> DurationSheet(t.duration, close) { set("duration" to json(it)) }
        Picker.List -> ListSheet(s.lists, t.list, close, onNew = { name ->
            val list = s.listNamed(name)?.id ?: newId()
            val made = if (s.list(list) == null) listOf(addList(list, name, s.lists.size + 1.0)) else emptyList()
            ui.edit(id, mapOf("list" to json(list)), made)
        }) { set("list" to json(it)) }
        Picker.Reminder -> ReminderSheet(t.reminders, t.start != null, t.deadline != null, close) { set("reminders" to json(it)) }
        Picker.Repeat -> RepeatSheet(t.repeat, dateOf(t.start ?: t.deadline ?: today.toString()), close) { rule ->
            // The rule itself always counts for the future. A task without a date starts counting today.
            val first = if (rule != null && t.start == null && t.deadline == null) listOf("start" to json(today.toString())) else emptyList()
            val series = if (rule != null && t["series"] == null) listOf("series" to json(t.id)) else emptyList()
            ui.save(listOf(editTask(t, mapOf("repeat" to (rule?.toJson() ?: JsonNull)) + first + series, onlyThis = false)))
        }
        Picker.Delete -> Sheet("Delete repeating task", close) {
            fun go(future: Boolean) {
                close()
                ui.back()
                ui.act("Deleted: ${t.shownTitle}") { delete(id, LocalDate.now(), future) }
            }
            ValueRow("Only this one", null, { go(false) }, about = "The next one stays planned.")
            ValueRow("This and future", null, { go(true) }, tokens.attention)
        }
    }
}

/**
 * Text that saves itself: shortly after typing stops, on leaving the field, and when the app goes away.
 * A change from the other device shows as long as nothing unsaved is in the field.
 */
@Composable
private fun Saved(value: String, hint: String, style: TextStyle, options: KeyboardOptions, limit: Int = 1_000, onSave: (String) -> Unit) {
    var text by rememberSaveable { mutableStateOf(value) }
    var saved by rememberSaveable { mutableStateOf(value) }
    val save by rememberUpdatedState {
        if (text != saved) {
            saved = text
            onSave(text)
        }
    }
    LaunchedEffect(value) {
        if (text == saved && value != saved && value != text.trim()) {
            text = value
            saved = value
        }
    }
    LaunchedEffect(text) {
        delay(700)
        save()
    }
    LifecycleStartEffect(Unit) { onStopOrDispose { save() } }
    Field(
        text, { text = it.take(limit) }, hint, Modifier.fillMaxWidth().onFocusChanged { if (!it.isFocused) save() }, style, options = options,
        actions = KeyboardActions(onDone = { save(); defaultKeyboardAction(ImeAction.Done) }),
    )
}

/** Both devices changed the same thing while apart. The later one won; the other can still be chosen. */
@Composable
private fun Conflicts(t: Record, lost: Map<String, JsonElement>, today: LocalDate, h24: Boolean, choose: (String, JsonElement) -> Unit) {
    for ((name, v) in lost) {
        val text = (v as? JsonPrimitive)?.contentOrNull
        val words = when {
            text.isNullOrBlank() -> "empty"
            name == "start" || name == "deadline" -> whenWords(text, today, h24)
            else -> "\u201C" + text.take(200) + "\u201D"
        }
        val label = when (name) { "start" -> "When"; "deadline" -> "Deadline"; "notes" -> "Notes"; else -> "Title" }
        Column(Modifier.fillMaxWidth().padding(vertical = 6.dp).background(tokens.accentSoft, CardShape).padding(start = 16.dp, end = 8.dp, top = 12.dp)) {
            Text("$label: also changed on your other device", color = tokens.muted, style = Type.small)
            Text(words, color = tokens.ink, style = Type.body)
            FlowRow {
                QuietButton("Use this", { choose(name, v) })
                // Writing the present value again settles it on both devices.
                QuietButton("Keep mine", { choose(name, t[name] ?: JsonNull) }, color = tokens.muted)
            }
        }
    }
}

@Composable
fun Steps(s: Snapshot, t: Record) {
    val ui = ui
    val steps = s.steps(t.id)
    var new by rememberSaveable { mutableStateOf("") }
    fun set(step: Record, vararg f: Pair<String, JsonElement>) = ui.save(listOf(Edit(step.id, STEP, f.toMap())))
    val add = {
        if (new.isNotBlank()) {
            val rank = (steps.lastOrNull()?.rank ?: 0.0) + 1
            ui.save(listOf(Edit(newId(), STEP, mapOf("task" to json(t.id), "title" to json(new.trim()), "rank" to json(rank)))))
            new = ""
        }
    }
    val last by rememberUpdatedState(add)
    LifecycleStartEffect(t.id) { onStopOrDispose { last() } }
    Column(Modifier.padding(vertical = 4.dp)) {
        for (step in steps) androidx.compose.runtime.key(step.id) {
            Row(Modifier.outdent().fillMaxWidth(), Arrangement.Start, Alignment.CenterVertically) {
                Tick(step.stepDone, (if (step.stepDone) "Open again: " else "Done: ") + step.shownTitle) {
                    set(step, "done" to if (step.stepDone) JsonNull else json(utc(Instant.now())))
                }
                Column(Modifier.weight(1f)) {
                    Saved(
                        step.title, "Step", Type.body.copy(textDecoration = if (step.stepDone) TextDecoration.LineThrough else null),
                        KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    ) { set(step, "title" to json(it.trim())) }
                }
                IconAction(R.drawable.ic_close, "Remove step ${step.shownTitle}", { set(step, "deleted" to json(true)) }, tokens.muted)
            }
        }
        Row(Modifier.fillMaxWidth().padding(start = if (steps.isEmpty()) 0.dp else 36.dp), verticalAlignment = Alignment.CenterVertically) {
            Field(
                new, { new = it }, "Add a step", Modifier.weight(1f), singleLine = true,
                options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Next), actions = KeyboardActions(onNext = { add() }),
            )
            if (new.isNotBlank()) IconAction(R.drawable.ic_add, "Add step", add, tokens.accent)
        }
    }
}
