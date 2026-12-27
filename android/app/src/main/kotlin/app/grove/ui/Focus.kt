package app.grove.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.grove.core.Record
import app.grove.core.duration
import app.grove.core.minutesText
import app.grove.data.Timer
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Opens the task with its steps and a timer. A timer that already runs for this task goes on. */
fun Ui.start(t: Record) {
    if (app.settings.now.timer?.taskId != t.id) setTimer(Timer(t.id, 0, System.currentTimeMillis(), t.duration))
    go(Routes.focus(t.id))
}

/** The end of a countdown is an alarm like any other, so it rings with the app closed. */
private fun Ui.setTimer(timer: Timer?) {
    app.settings.update { it.copy(timer = timer) }
    app.scope.launch { app.alerts.refresh() }
}

@Composable
fun FocusScreen(id: String) {
    val ui = ui
    val snap by ui.app.repo.snapshot.collectAsState()
    val prefs by ui.app.settings.prefs.collectAsState()
    val s = snap ?: return Page("", ui::back) {}
    val t = s.task(id) ?: return Page("", ui::back) { Empty("This task was deleted") }
    val timer = prefs.timer?.takeIf { it.taskId == id } ?: Timer(id, 0, null, t.duration)
    val running = timer.runningSince != null
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(running) {
        while (true) {
            now = System.currentTimeMillis()
            if (!running) break
            delay(1_000 - timer.elapsedMs(now) % 1_000)
        }
    }
    val spent = timer.elapsedMs(now)
    val left = timer.targetMin?.let { it * 60_000L - spent }
    Page("", ui::back) {
        Column(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 24.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
            Text(t.shownTitle, color = tokens.ink, style = Type.screen, textAlign = TextAlign.Center)
            val shown = left?.let { if (it >= 0) it else -it } ?: spent
            val state = when {
                !running -> "Paused"
                left == null -> "Since you started"
                left >= 0 -> "Left of ${minutesText(timer.targetMin)}"
                else -> "Over ${minutesText(timer.targetMin)}"
            }
            Text(
                clock(shown), Modifier.padding(top = 16.dp).clearAndSetSemantics { contentDescription = "$state: ${minutesText((shown / 60_000).toInt())}" },
                if (left != null && left < 0) tokens.attention else tokens.ink, style = Type.clock, maxLines = 1,
            )
            Text(state, color = tokens.muted, style = Type.small)
            FlowRow(Modifier.padding(top = 16.dp), Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally)) {
                QuietButton(if (running) "Pause" else "Resume", { ui.setTimer(if (running) timer.paused(System.currentTimeMillis()) else timer.resumed(System.currentTimeMillis())) })
                QuietButton("+10 min", {
                    // From the time already spent, when it is over or there was no target.
                    val base = maxOf(timer.targetMin ?: 0, (timer.elapsedMs(System.currentTimeMillis()) / 60_000).toInt())
                    ui.setTimer(timer.copy(targetMin = base + 10))
                })
                MainButton("Finish", {
                    ui.setTimer(null)
                    ui.toggle(t)
                    ui.back()
                })
            }
        }
        Line()
        Steps(s, t)
        Line()
        ValueRow("Task details", null, { ui.go(Routes.task(id)) })
        QuietButton("Stop without finishing", { ui.setTimer(null); ui.back() }, Modifier.outdent(), tokens.muted)
    }
}

private fun clock(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(java.util.Locale.ROOT, s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(java.util.Locale.ROOT, s / 60, s % 60)
}
