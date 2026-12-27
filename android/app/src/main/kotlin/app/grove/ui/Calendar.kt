package app.grove.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.grove.R
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.byDueDay
import app.grove.core.color
import app.grove.core.dayName
import app.grove.core.deadline
import app.grove.core.done
import app.grove.core.due
import app.grove.core.filter
import app.grove.core.list
import app.grove.core.longDate
import app.grove.core.monthName
import app.grove.core.parse
import app.grove.core.passed
import app.grove.core.timeOf
import app.grove.core.timeText
import app.grove.core.today
import app.grove.sync.line
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.YearMonth
import kotlin.math.abs
import kotlinx.coroutines.flow.first

/** A month at a glance. Every task stands on the day it is due by itself. */
@Composable
fun CalendarTab(
    s: Snapshot, now: LocalDateTime, day: LocalDate, onDay: (LocalDate) -> Unit, padding: PaddingValues, onAdd: () -> Unit,
) {
    val h24 = h24()
    val today = now.toLocalDate()
    var shown by rememberSaveable { mutableStateOf(YearMonth.from(day).toString()) }
    val month = YearMonth.parse(shown)
    val byDay = remember(s) { s.byDueDay() }
    fun turn(by: Long) { shown = month.plusMonths(by).toString() }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = padding, horizontalAlignment = Alignment.CenterHorizontally) {
        item(key = "head") {
            val left = byDay.filterKeys { YearMonth.from(it) == month }.values.flatten().count { it.done == null }
            Head("Calendar", if (left == 0) "Nothing due in ${monthName(month.atDay(1))}" else "${tasksText(left)} due in ${monthName(month.atDay(1))}")
        }
        item(key = "month") {
            Row(Modifier.page().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("${monthName(month.atDay(1))} ${month.year}", Modifier.weight(1f).semantics { heading() }, tokens.ink, style = Type.screen)
                if (month != YearMonth.from(today) || day != today) QuietButton("Today", { shown = YearMonth.from(today).toString(); onDay(today) })
                IconAction(R.drawable.ic_back, "Previous month", { turn(-1) })
                IconAction(R.drawable.ic_next, "Next month", { turn(1) })
            }
        }
        item(key = "grid") {
            var swiped by remember { mutableFloatStateOf(0f) }
            Column(
                Modifier.page().padding(horizontal = 12.dp).pointerInput(month) {
                    detectHorizontalDragGestures(
                        onDragStart = { swiped = 0f },
                        onDragEnd = { if (abs(swiped) > 48.dp.toPx()) turn(if (swiped < 0) 1 else -1) },
                    ) { change, by -> change.consume(); swiped += by }
                },
            ) {
                Row(Modifier.fillMaxWidth().clearAndSetSemantics { }) {
                    for (d in 1..7) Text(dayName(d).take(1), Modifier.weight(1f).padding(vertical = 6.dp), tokens.muted, style = Type.label, textAlign = TextAlign.Center)
                }
                val first = month.atDay(1).minusDays(month.atDay(1).dayOfWeek.value - 1L)
                val weeks = (month.atDay(1).dayOfWeek.value - 1 + month.lengthOfMonth() + 6) / 7
                for (w in 0 until weeks) Row(Modifier.fillMaxWidth()) {
                    for (i in 0..6) {
                        val d = first.plusDays(w * 7L + i)
                        Day(d, byDay[d].orEmpty(), inMonth = YearMonth.from(d) == month, isToday = d == today, picked = d == day, Modifier.weight(1f)) {
                            onDay(d)
                            shown = YearMonth.from(d).toString()
                        }
                    }
                }
            }
        }
        item(key = "day") {
            Row(Modifier.page().padding(start = 20.dp, end = 8.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(if (day == today) "Today" else dayHeading(day, today), Modifier.weight(1f).semantics { heading() }, tokens.ink, style = Type.strong)
                QuietButton("Add on this day", onAdd)
            }
        }
        val list = byDay[day].orEmpty()
        if (list.isEmpty()) item(key = "none") {
            Text("Nothing due.", Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp), tokens.muted, style = Type.body)
        }
        items(list, key = { it.id }) { t ->
            val late = t.done == null && passed(t.deadline, now)
            val words = listOfNotNull(
                if (late) "Overdue" else if (t.deadline == null) "Planned" else null, s.about(t, now, h24, due = false).ifEmpty { null },
            ).joinToString(DOT)
            TaskRow(t, words, timeOf(t.due!!)?.let { timeText(it, h24) }, late, Modifier.animateItem().page().padding(start = 8.dp, end = 20.dp))
        }
        item(key = "end") { Box(Modifier.size(24.dp)) }
    }
}

@Composable
private fun Day(d: LocalDate, tasks: List<Record>, inMonth: Boolean, isToday: Boolean, picked: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val open = tasks.filter { it.done == null }
    val words = listOfNotNull(
        longDate(d), if (isToday) "today" else null, if (open.isEmpty()) null else "${tasksText(open.size)} due",
        if (tasks.size > open.size) "${tasks.size - open.size} done" else null,
    ).joinToString(", ")
    Column(
        modifier.clip(ControlShape).selectable(picked, role = Role.Button, onClick = onClick).heightIn(min = 50.dp).padding(vertical = 3.dp)
            .clearAndSetSemantics { contentDescription = words; selected = picked },
        Arrangement.spacedBy(3.dp), Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier.defaultMinSize(32.dp, 32.dp).background(if (picked) tokens.accent else Color.Transparent, CircleShape)
                .border(1.dp, if (isToday && !picked) tokens.accent else Color.Transparent, CircleShape).padding(horizontal = 4.dp),
            Alignment.Center,
        ) {
            Text("${d.dayOfMonth}", color = if (picked) tokens.onAccent else if (!inMonth) tokens.muted.copy(alpha = 0.55f) else if (isToday) tokens.accent else tokens.ink, style = Type.body)
        }
        if (open.size > 3) Text("${open.size}", color = tokens.accent, style = Type.tiny)
        else Row(Modifier.height(8.dp), Arrangement.spacedBy(3.dp), Alignment.CenterVertically) {
            // Finished ones stay visible, but do not ask for attention.
            for (t in tasks.take(3)) Box(Modifier.size(6.dp).background(if (t.done != null) tokens.line else tokens.of(t.color) ?: tokens.accent, CircleShape))
        }
    }
}
