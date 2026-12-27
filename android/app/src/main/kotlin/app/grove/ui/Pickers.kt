package app.grove.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerDefaults
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import app.grove.core.Record
import app.grove.core.Reminder
import app.grove.core.Repeat
import app.grove.core.dateOf
import app.grove.core.dayName
import app.grove.core.minutesText
import app.grove.core.name
import app.grove.core.reminderText
import app.grove.core.timeOf
import app.grove.core.timeText
import app.grove.core.whenText
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.temporal.TemporalAdjusters

/** A day and, if wanted, a time. Null means not planned. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WhenSheet(title: String, value: String?, onClose: () -> Unit, onSet: (String?) -> Unit) {
    val today = LocalDate.now()
    val h24 = h24()
    var day by rememberSaveable { mutableStateOf(value?.let(::dateOf)) }
    var time by rememberSaveable { mutableStateOf(value?.let(::timeOf)) }
    var clock by remember { mutableStateOf(false) }
    Sheet(title, onClose) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val quick = listOf(
                "Today" to today,
                "Tomorrow" to today.plusDays(1),
                "Next Monday" to today.with(TemporalAdjusters.next(DayOfWeek.MONDAY)),
            )
            for ((name, d) in quick) Pick(name, day == d) { day = d }
        }
        // The calendar keeps its own state, so a quick choice makes a new one that shows that month.
        key(day) {
            val state = rememberDatePickerState(initialSelectedDate = day, initialDisplayedMonth = java.time.YearMonth.from(day ?: today))
            val picked = state.selectedDateMillis?.let { Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate() }
            if (picked != null && picked != day) day = picked
            // Its seven columns need 360 dp, which is more than the sheet leaves between its margins.
            DatePicker(
                state, Modifier.outdent(20.dp), title = null, headline = null, showModeToggle = false,
                colors = DatePickerDefaults.colors(containerColor = tokens.surface), focusRequester = null,
            )
        }
        ValueRow("Time", time?.let { timeText(it, h24) } ?: "None", { clock = true })
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.SpaceBetween) {
            QuietButton("Clear", { onSet(null); onClose() }, Modifier.outdent(), tokens.muted)
            MainButton("Done", { onSet(day?.let { whenText(it, time) }); onClose() })
        }
    }
    if (clock) TimeDialog(time ?: nextHour(), { clock = false }, if (time != null) ({ time = null }) else null) {
        time = it
        if (day == null) day = today
    }
}

private fun nextHour(): LocalTime = LocalTime.of(minOf(LocalTime.now().hour + 1, 23), 0)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TimeDialog(value: LocalTime, onClose: () -> Unit, onClear: (() -> Unit)? = null, onSet: (LocalTime) -> Unit) {
    val state = rememberTimePickerState(value.hour, value.minute, h24())
    AlertDialog(
        onClose,
        confirmButton = { QuietButton("Set", { onSet(LocalTime.of(state.hour, state.minute)); onClose() }) },
        dismissButton = {
            if (onClear != null) QuietButton("No time", { onClear(); onClose() }, color = tokens.muted)
            QuietButton("Cancel", onClose, color = tokens.muted)
        },
        text = {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
                TimePicker(state, colors = TimePickerDefaults.colors(clockDialColor = tokens.background, timeSelectorContainerColor = tokens.background))
            }
        },
        containerColor = tokens.surface,
    )
}

@Composable
private fun Pick(text: String, on: Boolean, onClick: () -> Unit) = Chip(text, onClick, Modifier.semantics { selected = on }, on)

@Composable
fun DurationSheet(value: Int?, onClose: () -> Unit, onSet: (Int?) -> Unit) = Sheet("Duration", onClose) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (m in listOf(10, 15, 30, 45, 60, 90, 120, 180)) Pick(minutesText(m), value == m) { onSet(m); onClose() }
    }
    val now = value ?: 30
    Stepper(minutesText(now), "5 minutes less", "5 minutes more", { onSet((now - 5).coerceAtLeast(5)) }, { onSet((now + 5).coerceAtMost(1440)) })
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
        QuietButton("Clear", { onSet(null); onClose() }, Modifier.outdent(), tokens.muted)
        MainButton("Done", onClose)
    }
}

@Composable
private fun Stepper(text: String, less: String, more: String, onLess: () -> Unit, onMore: () -> Unit) = Row(
    Modifier.fillMaxWidth().padding(vertical = 8.dp), Arrangement.Center, Alignment.CenterVertically,
) {
    Chip("−", onLess, on = false, label = less)
    Text(text, Modifier.padding(horizontal = 20.dp), tokens.ink, style = Type.strong)
    Chip("+", onMore, on = false, label = more)
}

@Composable
fun ReminderSheet(t: List<Reminder>, hasStart: Boolean, hasDeadline: Boolean, onClose: () -> Unit, onSet: (List<Reminder>) -> Unit) = Sheet("Reminder", onClose) {
    if (!hasStart && !hasDeadline) {
        Text("Set When or Deadline first. A reminder counts back from one of them.", color = tokens.muted, style = Type.body)
    }
    for ((anchor, name) in listOfNotNull(
        (Reminder.START to "Start").takeIf { hasStart }, (Reminder.DEADLINE to "Deadline").takeIf { hasDeadline },
    )) {
        Section(name)
        val options = (listOf(0, 10, 30, 60, 1440) + t.filter { it.anchor == anchor }.map { it.minutes }).distinct().sorted()
        for (m in options) {
            val r = Reminder(anchor, m)
            SwitchRow(reminderText(r), r in t) { on -> onSet(if (on) t + r else t - r) }
        }
    }
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.End) { MainButton("Done", onClose) }
}

@Composable
fun RepeatSheet(value: Repeat?, anchor: LocalDate, onClose: () -> Unit, onSet: (Repeat?) -> Unit) = Sheet("Repeat", onClose) {
    ChoiceRow("Never", value == null) { onSet(null) }
    ChoiceRow("Every day", value?.every == "day") { onSet(Repeat("day")) }
    ChoiceRow("Weekdays", value?.every == "weekday") { onSet(Repeat("weekday")) }
    ChoiceRow("Every week", value?.every == "week") { onSet(Repeat("week", days = listOf(anchor.dayOfWeek.value))) }
    ChoiceRow("Every month", value?.every == "month") { onSet(Repeat("month", day = anchor.dayOfMonth)) }
    if (value?.every == "week") FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (d in 1..7) Pick(dayName(d).take(3), d in value.days) {
            val days = if (d in value.days) value.days - d else (value.days + d).sorted()
            if (days.isNotEmpty()) onSet(value.copy(days = days))
        }
    }
    if (value != null && value.every != "weekday") Stepper(
        if (value.n == 1) "Every ${value.every}" else "Every ${value.n} ${value.every}s", "More often", "Less often",
        { onSet(value.copy(n = (value.n - 1).coerceAtLeast(1))) }, { onSet(value.copy(n = (value.n + 1).coerceAtMost(99))) },
    )
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.End) { MainButton("Done", onClose) }
}

/** Choose a list, or type the name of a new one. */
@Composable
fun ListSheet(lists: List<Record>, value: String?, onClose: () -> Unit, onNew: (String) -> Unit, onSet: (String?) -> Unit) = Sheet("List", onClose) {
    var name by rememberSaveable { mutableStateOf("") }
    val add = {
        if (name.isNotBlank()) {
            onNew(name.trim())
            onClose()
        }
    }
    ChoiceRow("No list", value == null) { onSet(null); onClose() }
    for (l in lists) ChoiceRow(l.name.ifBlank { "Untitled" }, value == l.id) { onSet(l.id); onClose() }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Field(
            name, { name = it }, "New list", Modifier.weight(1f), singleLine = true,
            options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), actions = KeyboardActions(onDone = { add() }),
        )
        if (name.isNotBlank()) QuietButton("Add", add)
    }
}
