package app.grove.ui

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.zIndex
import app.grove.core.add
import app.grove.core.drag
import app.grove.core.list
import app.grove.core.order
import kotlin.math.abs
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first

/**
 * Moving one row of a list by finger. The rows make way as it passes; nothing is saved before it is let go.
 * The keys of the list's items are the ids.
 */
@Stable
class Drag(private val list: LazyListState, private val haptic: HapticFeedback) {
    /** The row in hand. */
    var id by mutableStateOf<String?>(null)
        private set

    /** What to show: the stored order, or the one being made. */
    var order by mutableStateOf<List<String>>(emptyList())
        private set

    /** How far the row in hand is from its place. */
    var offset by mutableFloatStateOf(0f)
        private set

    fun show(stored: List<String>) {
        if (id == null) order = stored
    }

    fun start(which: String) {
        id = which
        offset = 0f
        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
    }

    fun by(dy: Float) {
        offset += dy
        val at = order.indexOf(id)
        val to = if (offset > 0) at + 1 else at - 1
        val shown = list.layoutInfo.visibleItemsInfo
        val next = shown.firstOrNull { it.key == order.getOrNull(to) } ?: return
        if (at < 0 || abs(offset) <= next.size / 2f) return
        // The list keeps its first row in view by following it; here it has to stay where it is.
        val top = shown.first().key
        if (top == id || top == next.key) list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        order = moved(at, to)
        // Its place moved by one row, so the finger is that much closer to it.
        offset += if (offset > 0) -next.size.toFloat() else next.size.toFloat()
        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }

    /** Lets go. Returns where the row ended up. */
    fun end(): Int {
        val to = order.indexOf(id)
        id = null
        offset = 0f
        return to
    }

    /** One step up or down without a finger, for screen readers. */
    fun step(which: String, by: Int): Int {
        val at = order.indexOf(which)
        if (at + by in order.indices) order = moved(at, at + by)
        return order.indexOf(which)
    }

    private fun moved(from: Int, to: Int) = order.toMutableList().apply { add(to, removeAt(from)) }

    /** Which way the list has to go on because the row in hand is at its edge. */
    private fun edge(): Float {
        val view = list.layoutInfo
        val row = view.visibleItemsInfo.firstOrNull { it.key == id } ?: return 0f
        val top = row.offset + offset
        return when {
            offset < 0 && top < view.viewportStartOffset + view.beforeContentPadding -> -EDGE_PX
            offset > 0 && top + row.size > view.viewportEndOffset - view.afterContentPadding -> EDGE_PX
            else -> 0f
        }
    }

    suspend fun followEdges() = snapshotFlow { if (id == null) 0f else edge() }.collectLatest { step ->
        while (step != 0f) {
            withFrameNanos { }
            val went = list.scrollBy(step)
            if (went == 0f) break
            by(went)
        }
    }

    private companion object {
        const val EDGE_PX = 14f
    }
}

@Composable
fun rememberDrag(list: LazyListState, stored: List<String>): Drag {
    val haptic = LocalHapticFeedback.current
    val drag = remember(list) { Drag(list, haptic).apply { show(stored) } }
    LaunchedEffect(drag, stored) { drag.show(stored) }
    LaunchedEffect(drag) { drag.followEdges() }
    return drag
}

/** The row in hand lies above the others; those glide to their new places. */
@Composable
fun LazyItemScope.dragged(drag: Drag, id: String): Modifier =
    if (drag.id == id) Modifier.zIndex(1f).graphicsLayer { translationY = drag.offset } else Modifier.animateItem()

/** What a screen reader offers in place of dragging. */
fun Modifier.moveActions(drag: Drag, id: String, drop: (to: Int) -> Unit) = semantics {
    val at = drag.order.indexOf(id)
    customActions = listOfNotNull(
        CustomAccessibilityAction("Move up") { drop(drag.step(id, -1)); true }.takeIf { at > 0 },
        CustomAccessibilityAction("Move down") { drop(drag.step(id, 1)); true }.takeIf { at < drag.order.lastIndex },
    )
}
