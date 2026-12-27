package app.grove.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.WhenFilter
import app.grove.core.browse
import app.grove.core.dayText
import app.grove.core.done
import app.grove.core.finished
import app.grove.core.instantOf
import app.grove.core.name
import app.grove.core.passed
import app.grove.core.deadline
import app.grove.core.search
import app.grove.core.upcoming
import java.time.LocalDateTime
import java.time.ZoneId

/** A screen that is a list of tasks. */
@Composable
private fun TaskList(title: String, content: LazyListScope.(Snapshot, LocalDateTime, Boolean) -> Unit) {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    val now by rememberNow()
    val h24 = h24()
    Screen(title, ui::back) { padding ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding, horizontalAlignment = Alignment.CenterHorizontally) {
            snap?.let { content(it, now, h24) }
            item { Box(Modifier.size(24.dp)) }
        }
    }
}

private fun LazyListScope.tasks(list: List<Record>, about: (Record) -> String, late: (Record) -> Boolean = { false }) =
    items(list, key = { it.id }) { TaskRow(it, about(it), null, late(it), Modifier.animateItem().page().padding(start = 8.dp, end = 20.dp)) }

private fun Modifier.sides() = page().padding(horizontal = 20.dp)

@Composable
fun UpcomingScreen() = TaskList("Upcoming") { s, now, h24 ->
    val days = s.upcoming(now.toLocalDate())
    if (days.isEmpty()) item { Empty("Nothing ahead", "Tasks planned for or due on later days show here.") }
    for ((day, list) in days) {
        item(key = day.toString()) { Section(dayHeading(day, now.toLocalDate()), Modifier.sides()) }
        // The day is in the heading; only the time is news.
        tasks(list, { s.about(it, now, h24, day = it["start"] != null) })
    }
}

@Composable
fun DoneScreen() = TaskList("Done") { s, now, h24 ->
    val today = now.toLocalDate()
    val groups = s.finished().groupBy { t -> instantOf(t.done)?.atZone(ZoneId.systemDefault())?.toLocalDate() }
    if (groups.isEmpty()) item { Empty("Nothing finished yet") }
    for ((day, list) in groups) {
        item(key = day.toString()) { Section(day?.let { dayText(it, today) } ?: "Earlier", Modifier.sides()) }
        tasks(list, { s.about(it, now, h24, due = false) })
    }
}

@Composable
fun AllScreen() {
    var list by rememberSaveable { mutableStateOf<String?>(null) }
    var high by rememberSaveable { mutableStateOf(false) }
    var whenIs by rememberSaveable { mutableStateOf(WhenFilter.Any) }
    TaskList("All tasks") { s, now, h24 ->
        item(key = "filters") {
            FlowRow(Modifier.sides().padding(bottom = 8.dp), Arrangement.spacedBy(8.dp)) {
                val names = mapOf(
                    WhenFilter.Any to "Any time", WhenFilter.Today to "Today and earlier", WhenFilter.Week to "Next 7 days",
                    WhenFilter.Later to "Later", WhenFilter.Unplanned to "Not planned",
                )
                Filter(names.getValue(whenIs), whenIs != WhenFilter.Any, names.toList()) { whenIs = it }
                if (s.lists.isNotEmpty()) Filter(
                    s.list(list)?.name ?: "Any list", list != null, listOf<Pair<String?, String>>(null to "Any list") + s.lists.map { it.id to it.name },
                ) { list = it }
                Chip("High priority", { high = !high }, on = high)
            }
        }
        val found = s.browse(list, high, whenIs, now.toLocalDate())
        if (found.isEmpty()) item { Empty(if (s.open.isEmpty()) "No tasks yet" else "Nothing matches these filters") }
        tasks(found, { s.about(it, now, h24, day = true) }) { passed(it.deadline, now) }
    }
}

@Composable
private fun <T> Filter(text: String, on: Boolean, options: List<Pair<T, String>>, onPick: (T) -> Unit) = Box {
    var open by remember { mutableStateOf(false) }
    Chip(text, { open = true }, on = on)
    DropdownMenu(open, { open = false }, containerColor = tokens.surface, shape = ControlShape) {
        for ((value, name) in options) MenuItem(name) { open = false; onPick(value) }
    }
}

@Composable
fun SearchScreen() {
    var text by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    TaskList("Search") { s, now, h24 ->
        item(key = "field") {
            Field(
                text, { text = it }, "Title, notes, list or step", Modifier.sides().fillMaxWidth().focusRequester(focus), singleLine = true,
                options = KeyboardOptions(imeAction = ImeAction.Search),
            )
            Line()
        }
        if (text.isNotBlank()) {
            val found = s.search(text)
            if (found.isEmpty()) item { Empty("Nothing found") }
            tasks(found, { s.about(it, now, h24, day = true) }) { it.done == null && passed(it.deadline, now) }
        }
    }
}
