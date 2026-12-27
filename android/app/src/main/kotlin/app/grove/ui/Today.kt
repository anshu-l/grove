package app.grove.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.grove.R
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.TodayRow
import app.grove.core.deadline
import app.grove.core.longDate
import app.grove.core.minutesText
import app.grove.core.moveToToday
import app.grove.core.passed
import app.grove.core.timeText
import app.grove.core.today
import java.time.LocalDateTime
import java.time.ZoneId

@Composable
fun TodayScreen() {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    val prefs by ui.app.settings.prefs.collectAsState()
    val now by rememberNow()
    val h24 = h24()
    Scaffold(
        bottomBar = { CaptureBar() },
        snackbarHost = { UndoHost() },
        contentWindowInsets = WindowInsets.safeDrawing,
        containerColor = tokens.background,
    ) { padding ->
        val s = snap
        val view = remember(s, now) { s?.today(now, ZoneId.systemDefault()) }
        // The task with a running timer is what is happening now, whatever the plan says.
        val timed = prefs.timer?.taskId?.takeIf { id -> s?.open?.any { it.id == id } == true }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding, horizontalAlignment = Alignment.CenterHorizontally) {
            item(key = "head") { Head(now) }
            if (s == null || view == null) {
                item(key = "loading") { Empty("Loading your tasks") }
                return@LazyColumn
            }
            if (prefs.damaged) item(key = "damaged") {
                Column(Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp)) {
                    Text("The task file on this phone was damaged. It was set aside and a new one was started. Pair with your Mac again, or import an export, to get your tasks back.", color = tokens.attention, style = Type.body)
                    QuietButton("OK", { ui.app.settings.update { it.copy(damaged = false) } }, Modifier.outdent())
                }
            }
            if (view.overdue.isNotEmpty()) item(key = "late") { Late(view.overdue, now) }
            val focus = timed ?: view.next
            val row = (view.timed + view.anytime).firstOrNull { it.task.id == focus }
            val task = row?.task ?: s.task(focus.orEmpty())
            if (task != null) item(key = "next") { NextCard(s, task, row, now, h24, running = timed != null, Modifier.animateItem()) }
            items(view.timed.filter { it.task.id != focus }, key = { it.task.id }) { r ->
                Column(Modifier.animateItem().page().padding(start = 8.dp, end = 20.dp)) {
                    r.free?.let { Free(it) }
                    TaskRow(r.task, s.rowText(r, now, h24), r.timeWords(h24), r.overdue)
                }
            }
            val rest = view.anytime.filter { it.task.id != focus }
            if (rest.isNotEmpty()) {
                item(key = "any") { Section("Any time", Modifier.page().padding(horizontal = 20.dp)) }
                items(rest, key = { it.task.id }) { r ->
                    TaskRow(r.task, s.rowText(r, now, h24), null, r.overdue, Modifier.animateItem().page().padding(start = 8.dp, end = 20.dp))
                }
            }
            if (view.isEmpty && task == null) item(key = "empty") {
                if (view.allDone) Empty("All done for today", "Everything planned for today is finished.")
                else Empty("Nothing planned", "Add a task below, or say it.")
            }
            item(key = "end") { Box(Modifier.size(24.dp)) }
        }
    }
}

/** A time at the right that is a deadline says so there, and is not repeated in the details. */
private fun Snapshot.rowText(r: TodayRow, now: LocalDateTime, h24: Boolean): String {
    val timeIsDue = r.time != null && r.byDeadline
    val rest = about(r.task, now, h24, due = !timeIsDue)
    return listOfNotNull(if (timeIsDue && r.overdue) "Overdue" else null, rest.ifEmpty { null }).joinToString(DOT)
}

private fun TodayRow.timeWords(h24: Boolean) = time?.let { (if (byDeadline) "due " else "") + timeText(it, h24) }

@Composable
private fun Head(now: LocalDateTime) {
    val ui = ui
    Row(Modifier.page().padding(start = 20.dp, end = 8.dp, top = 12.dp, bottom = 12.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) { heading() }) {
            Text("Today", color = tokens.ink, style = Type.title)
            Text(longDate(now.toLocalDate()), color = tokens.muted, style = Type.body)
        }
        IconAction(R.drawable.ic_more, "More", { ui.go(Routes.MORE) })
    }
}

@Composable
private fun Late(tasks: List<Record>, now: LocalDateTime) {
    val ui = ui
    var open by rememberSaveable { mutableStateOf(false) }
    val overdue = tasks.count { passed(it.deadline, now) }
    val words = listOfNotNull(
        if (overdue > 0) "$overdue overdue" else null,
        if (tasks.size > overdue) "${tasks.size - overdue} from earlier" else null,
    ).joinToString(", ")
    val color = if (overdue > 0) tokens.attention else tokens.ink
    Column(Modifier.page().padding(horizontal = 8.dp)) {
        // At a large text size the action moves below instead of squeezing the words.
        FlowRow(Modifier.fillMaxWidth().padding(start = 12.dp), Arrangement.SpaceBetween, itemVerticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.clickable(role = Role.Button, onClickLabel = if (open) "Hide" else "Show") { open = !open }.heightIn(min = 48.dp)
                    .semantics { stateDescription = if (open) "Shown" else "Hidden" },
                Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
            ) {
                Icon(painterResource(R.drawable.ic_late), null, Modifier.size(icon(18)), color)
                Text(words, color = color, style = Type.strong)
            }
            QuietButton("Move to today", {
                ui.act(if (tasks.size == 1) "Moved to today" else "${tasks.size} moved to today") { moveToToday(tasks.map { it.id }, now) }
            })
        }
        AnimatedVisibility(open) {
            Column(Modifier.padding(bottom = 8.dp, end = 12.dp)) {
                for (t in tasks) TaskRow(t, lateText(t, now), null, passed(t.deadline, now))
            }
        }
    }
}

@Composable
private fun Free(minutes: Int) = Text(
    "${minutesText(minutes)} free", Modifier.padding(start = 48.dp, top = 6.dp, bottom = 6.dp), tokens.muted, style = Type.small,
)

@Composable
private fun NextCard(s: Snapshot, t: Record, row: TodayRow?, now: LocalDateTime, h24: Boolean, running: Boolean, modifier: Modifier) {
    val ui = ui
    Surface(modifier.page().padding(horizontal = 8.dp, vertical = 8.dp), CardShape, tokens.surface, border = BorderStroke(1.dp, tokens.line)) {
        // Circle, title and time stand exactly where they do in the rows below.
        Column(Modifier.padding(top = 12.dp, bottom = 14.dp, end = 12.dp)) {
            Text(if (running) "Now" else "Next", Modifier.padding(start = 12.dp), tokens.accent, style = Type.label)
            val about = if (row != null) s.rowText(row, now, h24) else s.about(t, now, h24)
            TaskRow(t, about, row?.timeWords(h24), row?.overdue == true, style = Type.lead)
            MainButton(if (running) "Open timer" else "Start", { ui.start(t) }, Modifier.padding(start = 48.dp, top = 6.dp))
        }
    }
}
