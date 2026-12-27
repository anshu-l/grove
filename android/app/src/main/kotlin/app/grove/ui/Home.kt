package app.grove.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.grove.R
import app.grove.core.Completed
import app.grove.core.DueFilter
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.color
import app.grove.core.completed
import app.grove.core.dateOf
import app.grove.core.dayName
import app.grove.core.dayText
import app.grove.core.deadline
import app.grove.core.deadlines
import app.grove.core.drag
import app.grove.core.due
import app.grove.core.filter
import app.grove.core.list
import app.grove.core.longDate
import app.grove.core.name
import app.grove.core.order
import app.grove.core.parse
import app.grove.core.passed
import app.grove.core.shortDate
import app.grove.core.start
import app.grove.core.timeOf
import app.grove.core.timeText
import app.grove.core.title
import app.grove.core.today
import app.grove.core.whenWords
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

private enum class Tab(val label: String, val icon: Int) {
    Tasks("Tasks", R.drawable.ic_tab_tasks), Calendar("Calendar", R.drawable.ic_tab_calendar), Mine("Mine", R.drawable.ic_tab_mine)
}

/** The parts of Tasks. Today is the plan for the day; the others are the Deadlines list. */
enum class TaskView(val label: String, val due: DueFilter?) {
    All("All", DueFilter.All), Today("Today", DueFilter.Today), Tomorrow("Tomorrow", DueFilter.Tomorrow),
    Week("Next week", DueFilter.Week), Completed("Completed", null)
}

/** The home of the app: three places at the bottom, and one field that adds a task wherever one is wanted. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HomeScreen() {
    val ui = ui
    var tab by rememberSaveable { mutableStateOf(Tab.Tasks) }
    var view by rememberSaveable { mutableStateOf(TaskView.Today) }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val now by rememberNow()
    val today = now.toLocalDate()
    val day = picked?.let(LocalDate::parse) ?: today
    val snap by ui.app.repo.snapshot.collectAsState()
    val field = remember { FocusRequester() }
    val typing = WindowInsets.isImeVisible
    val places = rememberSaveableStateHolder()
    val chips = rememberScrollState()
    BackHandler(tab != Tab.Tasks) { tab = Tab.Tasks }
    Scaffold(
        bottomBar = {
            Column {
                // What is added while looking at one day belongs to that day, unless the words say otherwise.
                val on = if (tab == Tab.Calendar) day else if (tab == Tab.Tasks && view == TaskView.Tomorrow) today.plusDays(1) else null
                if (tab != Tab.Mine) CaptureBar(on, today, field, bottom = typing)
                if (!typing) TabBar(tab) { tab = it }
            }
        },
        snackbarHost = { UndoHost() },
        contentWindowInsets = WindowInsets.safeDrawing,
        containerColor = tokens.background,
    ) { padding ->
        val s = snap ?: return@Scaffold Box(Modifier.padding(padding)) { Empty("Loading your tasks") }
        val filters: @Composable () -> Unit = { Filters(s, view, now, chips) { view = it } }
        places.SaveableStateProvider(if (tab == Tab.Tasks) view.name else tab.name) {
            when (tab) {
                Tab.Tasks -> when (view) {
                    TaskView.Today -> TodayList(s, now, padding, filters)
                    TaskView.Completed -> CompletedList(s, now, padding, filters)
                    else -> DeadlineList(s, view, now, padding, filters)
                }
                Tab.Calendar -> CalendarTab(s, now, day, { picked = it.toString() }, padding, onAdd = { field.requestFocus() })
                Tab.Mine -> MineTab(s, now, padding)
            }
        }
    }
}

@Composable
private fun TabBar(now: Tab, onPick: (Tab) -> Unit) = Column(Modifier.fillMaxWidth().background(tokens.background)) {
    Line()
    Row(
        Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
            .align(Alignment.CenterHorizontally).page().selectableGroup().padding(horizontal = 12.dp),
    ) {
        for (tab in Tab.entries) {
            val on = tab == now
            Column(
                Modifier.weight(1f).clip(ControlShape).selectable(on, role = Role.Tab) { onPick(tab) }.padding(vertical = 6.dp),
                Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally,
            ) {
                Box(Modifier.background(if (on) tokens.accentSoft else Color.Transparent, CircleShape).padding(horizontal = 18.dp, vertical = 3.dp)) {
                    Icon(painterResource(tab.icon), null, Modifier.size(icon(22)), if (on) tokens.accent else tokens.muted)
                }
                Text(tab.label, color = if (on) tokens.accent else tokens.muted, style = Type.label, maxLines = 1)
            }
        }
    }
}

/** The top of a tab: a large name, a line under it, and More. */
@Composable
fun Head(title: String, about: String) {
    val ui = ui
    Row(Modifier.page().padding(start = 20.dp, end = 8.dp, top = 12.dp, bottom = 4.dp), verticalAlignment = Alignment.Top) {
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) { heading() }) {
            Text(title, color = tokens.ink, style = Type.title)
            Text(about, color = tokens.muted, style = Type.body)
        }
        IconAction(R.drawable.ic_more, "More", { ui.go(Routes.MORE) })
    }
}

@Composable
private fun Filters(s: Snapshot, view: TaskView, now: LocalDateTime, scroll: ScrollState, onPick: (TaskView) -> Unit) {
    val open = remember(s) { s.deadlines() }
    Row(
        Modifier.page().horizontalScroll(scroll).selectableGroup().padding(horizontal = 20.dp).padding(bottom = 4.dp),
        Arrangement.spacedBy(8.dp),
    ) {
        for (v in TaskView.entries) {
            val n = v.due?.let { open.filter(it, now).size } ?: 0
            Chip(
                if (n > 0) "${v.label}  $n" else v.label, { onPick(v) }, Modifier.semantics { selected = v == view }, on = v == view,
                label = if (n > 0) "${v.label}, ${tasksText(n)}" else v.label,
            )
        }
    }
}

fun tasksText(n: Int) = if (n == 1) "1 task" else "$n tasks"

@Composable
private fun DeadlineList(s: Snapshot, view: TaskView, now: LocalDateTime, padding: PaddingValues, filters: @Composable () -> Unit) {
    val ui = ui
    val h24 = h24()
    val today = now.toLocalDate()
    val rows = remember(s, view, now) { s.deadlines().filter(view.due!!, now) }
    val byId = rows.associateBy { it.id }
    val list = rememberLazyListState()
    val drag = rememberDrag(list, rows.map { it.id })
    LazyColumn(Modifier.fillMaxSize(), list, padding, horizontalAlignment = Alignment.CenterHorizontally) {
        item(key = "head") {
            Head(
                when (view) { TaskView.All -> "All tasks"; TaskView.Tomorrow -> "Tomorrow"; else -> "Next week" },
                when (view) {
                    TaskView.All -> "${rows.size} open"
                    TaskView.Tomorrow -> longDate(today.plusDays(1))
                    else -> "${shortDate(today.plusDays(2), today)} to ${shortDate(today.plusDays(7), today)}"
                },
            )
        }
        item(key = "filters") { filters() }
        if (rows.isEmpty()) item(key = "empty") {
            if (view == TaskView.All) Empty("No tasks yet", "Add a task below, or say it.") else Empty("Nothing due then")
        }
        items(drag.order.mapNotNull(byId::get), key = { it.id }) { t ->
            val drop = { to: Int -> ui.act("Moved") { drag(rows.map { it.id }, t.id, to) } }
            val held = drag.id == t.id
            TaskRow(
                t, s.dueAbout(t, now, h24), dueLabel(t, today, h24), passed(t.deadline, now),
                dragged(drag, t.id).page().background(if (held) tokens.surface else tokens.background, ControlShape).padding(start = 8.dp, end = 20.dp),
                press = Modifier.moveActions(drag, t.id, drop).pointerInput(t.id, rows) {
                    detectDragGesturesAfterLongPress(
                        onDragStart = { drag.start(t.id) }, onDragEnd = { drop(drag.end()) },
                        onDragCancel = { drag.end(); drag.show(rows.map { it.id }) },
                    ) { change, by -> change.consume(); drag.by(by.y) }
                },
            )
        }
        if (rows.size > 1) item(key = "hint") {
            Text("Hold a task and drag it to change the order.", Modifier.page().padding(horizontal = 20.dp, vertical = 16.dp), tokens.muted, style = Type.small)
        }
        item(key = "end") { Box(Modifier.size(24.dp)) }
    }
}

/** At the right of a row: "5 pm", "Tomorrow", "Wed", "12 Jan". */
fun dueLabel(t: Record, today: LocalDate, h24: Boolean): String? {
    val due = t.due ?: return null
    return when (ChronoUnit.DAYS.between(today, dateOf(due))) {
        0L -> timeOf(due)?.let { timeText(it, h24) } ?: "Today"
        1L -> "Tomorrow"
        in 2L..6L -> dayName(dateOf(due)).take(3)
        else -> shortDate(dateOf(due), today)
    }
}

/** What the label at the right leaves out: the time of a later day, and that a start is not a deadline. */
fun Snapshot.dueAbout(t: Record, now: LocalDateTime, h24: Boolean): String {
    val time = t.due?.takeIf { dateOf(it) != now.toLocalDate() }?.let(::timeOf)?.let { timeText(it, h24) }
    val first = when {
        t.deadline == null && t.start != null -> listOfNotNull("Planned", time).joinToString(" ")
        passed(t.deadline, now) -> listOfNotNull("Overdue", time).joinToString(", ")
        else -> time
    }
    return listOfNotNull(first?.replace(' ', '\u00A0'), about(t, now, h24, due = false).ifEmpty { null }).joinToString(DOT)
}

@Composable
private fun CompletedList(s: Snapshot, now: LocalDateTime, padding: PaddingValues, filters: @Composable () -> Unit) {
    val h24 = h24()
    val today = now.toLocalDate()
    val zone = ZoneId.systemDefault()
    val all = remember(s, zone) { s.completed(zone) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = padding, horizontalAlignment = Alignment.CenterHorizontally) {
        item(key = "head") { Head("Completed", "${all.size} finished") }
        item(key = "filters") { filters() }
        if (all.isEmpty()) item(key = "empty") { Empty("Nothing finished yet") }
        for ((day, list) in all.groupBy { it.day }) {
            item(key = day.toString()) { Section(dayText(day, today), Modifier.page().padding(horizontal = 20.dp)) }
            finished(s, list, today, h24)
        }
        item(key = "end") { Box(Modifier.size(24.dp)) }
    }
}

/** Finished tasks, each with its deadline and whether it was met. */
fun LazyListScope.finished(s: Snapshot, list: List<Completed>, today: LocalDate, h24: Boolean) = items(list, key = { it.task.id }) { c ->
    val met = c.onTime?.let { (if (it) "On time" else "Late") + ", due " + lower(whenWords(c.task.deadline!!, today, h24)) }
    val about = listOfNotNull(met, s.list(c.task.list)?.name?.ifBlank { null }).joinToString(DOT)
    TaskRow(c.task, about, null, false, Modifier.animateItem().page().padding(start = 8.dp, end = 20.dp))
}
