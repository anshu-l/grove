package app.grove.ui

import androidx.compose.runtime.rememberUpdatedState
import androidx.lifecycle.compose.LifecycleStartEffect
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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import app.grove.R
import app.grove.core.Edit
import app.grove.core.LIST
import app.grove.core.Record
import app.grove.core.TASK
import app.grove.core.addList
import app.grove.core.hidden
import app.grove.core.json
import app.grove.core.name
import app.grove.core.newId
import app.grove.core.rank
import app.grove.core.today
import java.time.LocalDateTime
import java.time.ZoneId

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
    val haptic = LocalHapticFeedback.current
    val state = rememberLazyListState()
    val stored = remember(snap) { snap?.today(LocalDateTime.now(), ZoneId.systemDefault())?.anytime?.map { it.task }.orEmpty() }
    var order by remember { mutableStateOf(stored) }
    var dragged by remember { mutableStateOf<String?>(null) }
    var offset by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(stored) { if (dragged == null) order = stored }

    fun swap(from: Int, to: Int) {
        if (to !in order.indices) return
        order = order.toMutableList().apply { add(to, removeAt(from)) }
    }
    fun save() = ui.save(order.mapIndexedNotNull { i, t -> if (t.rank == i + 1.0) null else Edit(t.id, TASK, mapOf("rank" to json(i + 1))) })

    Screen("Reorder today", ui::back) { padding ->
        LazyColumn(Modifier.fillMaxSize(), state, padding, horizontalAlignment = Alignment.CenterHorizontally) {
            item(key = "about") {
                if (order.isEmpty()) Empty("Nothing to reorder", "Tasks with a time are always in the order of the day.")
                else Text("Drag the tasks that can happen any time.", Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp), tokens.muted, style = Type.small)
            }
            itemsIndexed(order, key = { _, t -> t.id }) { i, t ->
                val lifted = dragged == t.id
                Row(
                    Modifier.then(if (lifted) Modifier.zIndex(1f).graphicsLayer { translationY = offset } else Modifier.animateItem())
                        .page().background(if (lifted) tokens.surface else tokens.background, ControlShape).heightIn(min = 56.dp).padding(start = 20.dp, end = 8.dp)
                        .semantics(mergeDescendants = true) {
                            customActions = listOfNotNull(
                                CustomAccessibilityAction("Move up") { swap(i, i - 1); save(); true }.takeIf { i > 0 },
                                CustomAccessibilityAction("Move down") { swap(i, i + 1); save(); true }.takeIf { i < order.lastIndex },
                            )
                        },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) { Text(t.shownTitle, color = tokens.ink, style = Type.body, maxLines = 2) }
                    Box(
                        Modifier.size(48.dp).pointerInput(t.id) {
                            detectVerticalDragGestures(
                                onDragStart = { dragged = t.id; offset = 0f; haptic.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate) },
                                onDragEnd = { dragged = null; offset = 0f; save() },
                                onDragCancel = { dragged = null; offset = 0f; order = stored },
                            ) { change, by ->
                                change.consume()
                                offset += by
                                val at = order.indexOfFirst { it.id == t.id }
                                val items = state.layoutInfo.visibleItemsInfo
                                val next = items.firstOrNull { it.key == order.getOrNull(if (offset > 0) at + 1 else at - 1)?.id } ?: return@detectVerticalDragGestures
                                if (kotlin.math.abs(offset) > next.size / 2f) {
                                    swap(at, if (offset > 0) at + 1 else at - 1)
                                    // Its place moved by one row, so the finger is that much closer to it.
                                    offset += if (offset > 0) -next.size.toFloat() else next.size.toFloat()
                                    haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                                }
                            }
                        }.semantics { contentDescription = "Drag to move" },
                        Alignment.Center,
                    ) { Icon(painterResource(R.drawable.ic_drag), null, Modifier.size(20.dp), tokens.muted) }
                }
            }
        }
    }
}
