package app.grove.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import app.grove.R
import app.grove.core.Edit
import app.grove.core.LIST
import app.grove.core.Record
import app.grove.core.TASK
import app.grove.core.add
import app.grove.core.addList
import app.grove.core.color
import app.grove.core.drag
import app.grove.core.hidden
import app.grove.core.json
import app.grove.core.list
import app.grove.core.name
import app.grove.core.newId
import app.grove.core.order
import app.grove.core.rank
import app.grove.core.today
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.flow.map

@Composable
fun ListsScreen() {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    var new by rememberSaveable { mutableStateOf("") }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    Page("Lists", ui::back) {
        val s = snap ?: return@Page
        for (l in s.lists) {
            val n = s.open.count { it["list"] == json(l.id) }
            ValueRow(l.name.ifBlank { "Untitled" }, "$n", { editing = l.id }, about = if (l.hidden) "Hidden from widgets" else null)
        }
        if (s.lists.isEmpty()) Text("Lists keep things apart, like #college or #home. Type # and a name when you add a task.", Modifier.padding(vertical = 12.dp), tokens.muted, style = Type.body)
        val add = {
            if (new.isNotBlank() && s.listNamed(new) == null) ui.save(listOf(addList(newId(), new.trim(), s.lists.size + 1.0)))
            new = ""
        }
        val last by rememberUpdatedState(add)
        LifecycleStartEffect(Unit) { onStopOrDispose { last() } }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Field(
                new, { new = it }, "New list", Modifier.weight(1f), singleLine = true,
                options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), actions = KeyboardActions(onDone = { add() }),
            )
            if (new.isNotBlank()) QuietButton("Add", add)
        }
        s.list(editing)?.let { l -> ListEditor(l) { editing = null } }
    }
}

@Composable
private fun ListEditor(l: Record, close: () -> Unit) {
    val ui = ui
    var name by rememberSaveable(l.id) { mutableStateOf(l.name) }
    var saved by rememberSaveable(l.id) { mutableStateOf(l.name) }
    val save = {
        if (name.isNotBlank() && name.trim() != saved) {
            saved = name.trim()
            ui.save(listOf(Edit(l.id, LIST, mapOf("name" to json(saved)))))
        }
    }
    LifecycleStartEffect(l.id) { onStopOrDispose { save() } }
    Sheet("List", { save(); close() }) {
        Field(name, { name = it }, "Name", Modifier.fillMaxWidth(), singleLine = true, options = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done))
        Line()
        SwitchRow("Hide from widgets", l.hidden, "On this phone and on your Mac") { ui.save(listOf(Edit(l.id, LIST, mapOf("hidden" to json(it))))) }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.SpaceBetween) {
            QuietButton("Delete list", {
                saved = name.trim() // Nothing to keep any more.
                close()
                ui.act("Deleted ${l.name}. Its tasks stay.") { listOf(Edit(l.id, LIST, mapOf("deleted" to json(true)))) }
            }, Modifier.outdent(), tokens.attention)
            MainButton("Done", { save(); close() })
        }
    }
}

/** The order of today's tasks without a time. Tasks with one are in the order of the day. */
@Composable
fun ReorderScreen() {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    val state = rememberLazyListState()
    val stored = remember(snap) { snap?.today(LocalDateTime.now(), ZoneId.systemDefault())?.anytime?.map { it.task }.orEmpty() }
    val byId = stored.associateBy { it.id }
    val drag = rememberDrag(state, stored.map { it.id })
    fun save() {
        val edits = drag.order.mapNotNull(byId::get).mapIndexedNotNull { i, t -> if (t.rank == i + 1.0) null else Edit(t.id, TASK, mapOf("rank" to json(i + 1))) }
        ui.act("Moved") { edits }
    }

    Screen("Reorder today", ui::back) { padding ->
        LazyColumn(Modifier.fillMaxSize(), state, padding, horizontalAlignment = Alignment.CenterHorizontally) {
            item(key = "about") {
                if (stored.isEmpty()) Empty("Nothing to reorder", "Tasks with a time are always in the order of the day.")
                else Text("Drag the tasks that can happen any time.", Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp), tokens.muted, style = Type.small)
            }
            items(drag.order.mapNotNull(byId::get), key = { it.id }) { t ->
                Row(
                    dragged(drag, t.id).page().background(if (drag.id == t.id) tokens.surface else tokens.background, ControlShape).heightIn(min = 56.dp)
                        .padding(start = 20.dp, end = 8.dp).moveActions(drag, t.id) { save() }.semantics(mergeDescendants = true) { },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) { Text(t.shownTitle, color = tokens.ink, style = Type.body, maxLines = 2) }
                    Box(
                        Modifier.size(48.dp).pointerInput(t.id, stored) {
                            detectVerticalDragGestures(
                                onDragStart = { drag.start(t.id) }, onDragEnd = { drag.end(); save() },
                                onDragCancel = { drag.end(); drag.show(stored.map { it.id }) },
                            ) { change, by -> change.consume(); drag.by(by) }
                        }.semantics { contentDescription = "Drag to move" },
                        Alignment.Center,
                    ) { Icon(painterResource(R.drawable.ic_drag), null, Modifier.size(20.dp), tokens.muted) }
                }
            }
        }
    }
}
