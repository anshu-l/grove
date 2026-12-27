package app.grove.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import app.grove.R
import app.grove.core.Snapshot
import app.grove.core.YearView
import app.grove.core.color
import app.grove.core.completed
import app.grove.core.dayName
import app.grove.core.done
import app.grove.core.filter
import app.grove.core.heatmap
import app.grove.core.level
import app.grove.core.monthName
import app.grove.core.parse
import app.grove.core.title
import app.grove.core.today
import app.grove.sync.line
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

private const val CELL = 18
private const val PITCH = 22

/** What has been finished: this month, how many days in a row, and the whole year day by day. */
@Composable
fun MineTab(s: Snapshot, now: LocalDateTime, padding: PaddingValues) {
    val h24 = h24()
    val today = now.toLocalDate()
    val zone = ZoneId.systemDefault() // Another zone moves what was finished near midnight to another day.
    val all = remember(s, zone) { s.completed(zone) }
    var year by rememberSaveable { mutableIntStateOf(today.year) }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val y = remember(all, year, today) { heatmap(all, year, today) }
    val month = all.count { it.day.year == today.year && it.day.month == today.month }
    // Without a choice, the latest day of the year on which something was finished.
    val day = picked?.let(LocalDate::parse) ?: y.days.keys.maxOrNull() ?: if (year == today.year) today else LocalDate.of(year, 12, 31)
    val firstYear = all.lastOrNull()?.day?.year ?: today.year
    fun turn(to: Int) { year = to; picked = null }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = padding, horizontalAlignment = Alignment.CenterHorizontally) {
        item(key = "head") { Head("Mine", if (all.isEmpty()) "Your finished tasks add up here" else "${all.size} finished in all") }
        item(key = "sums") {
            Row(Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp).height(IntrinsicSize.Min), Arrangement.spacedBy(12.dp)) {
                Sum("$month", "done this month", null, Modifier.weight(1f))
                Sum(if (y.streak == 1) "1 day" else "${y.streak} days", "in a row", "Best: ${y.best}", Modifier.weight(1f))
            }
        }
        item(key = "year") {
            Row(Modifier.page().padding(start = 20.dp, end = 8.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("$year", Modifier.semantics { heading() }, tokens.ink, style = Type.screen)
                    val met = listOfNotNull("${y.total}\u00A0done", if (y.onTime > 0) "${y.onTime}\u00A0on\u00A0time" else null, if (y.late > 0) "${y.late}\u00A0late" else null)
                    Text(met.joinToString(DOT), color = tokens.muted, style = Type.small)
                }
                IconAction(R.drawable.ic_back, "Previous year", { turn(year - 1) }, enabled = year > firstYear)
                IconAction(R.drawable.ic_next, "Next year", { turn(year + 1) }, enabled = year < today.year)
            }
        }
        item(key = "map") { Heatmap(y, year, today, day) { picked = it.toString() } }
        item(key = "day") {
            Row(Modifier.page().padding(start = 20.dp, end = 8.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(if (day == today) "Today" else dayHeading(day, today), Modifier.semantics { heading() }, tokens.ink, style = Type.strong)
                    Text(y.days[day]?.let { "$it done" } ?: "Nothing finished", color = tokens.muted, style = Type.small)
                }
                // The squares are small; these reach every day exactly.
                IconAction(R.drawable.ic_back, "Day before", { picked = day.minusDays(1).toString() }, enabled = day.dayOfYear > 1)
                IconAction(R.drawable.ic_next, "Day after", { picked = day.plusDays(1).toString() }, enabled = day < today && day.plusDays(1).year == year)
            }
        }
        finished(s, all.filter { it.day == day }, today, h24)
        item(key = "months") { Months(y.months, if (year == today.year) today.monthValue else 12) }
        item(key = "end") { Box(Modifier.size(24.dp)) }
    }
}

@Composable
private fun Sum(value: String, about: String, more: String?, modifier: Modifier) = Surface(modifier.fillMaxHeight(), CardShape, tokens.surface, border = BorderStroke(1.dp, tokens.line)) {
    Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp).semantics(mergeDescendants = true) { }) {
        Text(value, color = tokens.ink, style = Type.title)
        Text(about, color = tokens.muted, style = Type.small)
        if (more != null) Text(more, color = tokens.muted, style = Type.small)
    }
}

/** Weekdays down, weeks across. Wider than a phone, so it scrolls, and opens at today. */
@Composable
private fun Heatmap(y: YearView, year: Int, today: LocalDate, picked: LocalDate, onPick: (LocalDate) -> Unit) {
    val new = LocalDate.of(year, 1, 1)
    val first = new.minusDays(new.dayOfWeek.value - 1L)
    val last = LocalDate.of(year, 12, 31)
    val weeks = (ChronoUnit.DAYS.between(first, last) / 7 + 1).toInt()
    val scroll = rememberScrollState()
    val density = LocalDensity.current
    LaunchedEffect(year) {
        val end = snapshotFlow { scroll.maxValue }.first { it in 1..<Int.MAX_VALUE }
        val week = ChronoUnit.DAYS.between(first, if (year == today.year) today else last) / 7 + 1
        scroll.scrollTo((with(density) { (week.toInt() * PITCH).dp.roundToPx() } - scroll.viewportSize).coerceIn(0, end))
    }
    val shades = listOf(tokens.line) + listOf(0.35f, 0.56f, 0.78f, 1f).map { lerp(tokens.line, tokens.accent, it) }
    val ink = tokens.ink
    val muted = tokens.muted
    val words = rememberTextMeasurer()
    val small = Type.tiny
    val labels = with(density) { small.lineHeight.toDp() } + 4.dp
    fun at(d: LocalDate) = ChronoUnit.DAYS.between(first, d).toInt().let { it / 7 to it % 7 }

    Row(Modifier.page().padding(start = 20.dp, top = 12.dp)) {
        Column(Modifier.padding(end = 8.dp).clearAndSetSemantics { }) {
            for (d in 1..7) Box(Modifier.height(PITCH.dp), Alignment.CenterStart) { if (d % 2 == 1) Text(dayName(d).take(if (density.fontScale > 1.3f) 1 else 3), color = muted, style = small, maxLines = 1) }
        }
        Box(Modifier.weight(1f).horizontalScroll(scroll)) {
            Canvas(
                Modifier.size((weeks * PITCH + 12).dp, (7 * PITCH).dp + labels)
                    .semantics { contentDescription = "Finished tasks by day in $year, ${y.total} in all. The buttons below go from day to day." }
                    .pointerInput(year) {
                        detectTapGestures { p ->
                            val d = first.plusDays((p.x / PITCH.dp.toPx()).toLong() * 7 + (p.y / PITCH.dp.toPx()).toLong().coerceAtMost(6))
                            if (d.year == year && d <= today) onPick(d)
                        }
                    },
            ) {
                val pitch = PITCH.dp.toPx()
                val cell = Size(CELL.dp.toPx(), CELL.dp.toPx())
                val round = CornerRadius(4.dp.toPx())
                var d = new
                while (d <= last) {
                    val (week, row) = at(d)
                    val corner = Offset(week * pitch, row * pitch)
                    // Days to come are only hinted at.
                    drawRoundRect(shades[level(y.days[d] ?: 0)], corner, cell, round, alpha = if (d > today) 0.35f else 1f)
                    if (d == picked) drawRoundRect(ink, corner, cell, round, Stroke(2.dp.toPx()))
                    if (d.dayOfMonth == 1) drawText(words, monthName(d).take(3), Offset(week * pitch, 7 * pitch + 2.dp.toPx()), small.copy(color = muted))
                    d = d.plusDays(1)
                }
            }
        }
    }
    Row(Modifier.page().padding(horizontal = 20.dp, vertical = 8.dp).clearAndSetSemantics { }, Arrangement.spacedBy(4.dp, Alignment.End), Alignment.CenterVertically) {
        Text("Fewer", Modifier.padding(end = 4.dp), muted, style = small)
        for (c in shades) Box(Modifier.size(12.dp).background(c, RoundedCornerShape(3.dp)))
        Text("More", Modifier.padding(start = 4.dp), muted, style = small)
    }
}

@Composable
private fun Months(done: List<Int>, upTo: Int) = Column(Modifier.page().padding(horizontal = 20.dp)) {
    Section("By month")
    val across = if (LocalDensity.current.fontScale > 1.3f) 4 else 6
    val best = done.max().coerceAtLeast(1)
    for (row in (1..12).chunked(across)) Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
        for (m in row) {
            val n = done[m - 1]
            Column(
                Modifier.weight(1f).clearAndSetSemantics { contentDescription = "${monthName(LocalDate.of(2000, m, 1))}, $n done" },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(if (m > upTo) "" else "$n", color = if (n > 0) tokens.ink else tokens.muted, style = Type.strong)
                Box(Modifier.height(36.dp).padding(vertical = 4.dp), Alignment.BottomCenter) {
                    Box(Modifier.fillMaxWidth(0.55f).height((28f * n / best).coerceAtLeast(2f).dp).background(if (n > 0) tokens.accent else tokens.line, RoundedCornerShape(2.dp)))
                }
                Text(monthName(LocalDate.of(2000, m, 1)).take(3), color = tokens.muted, style = Type.tiny)
            }
        }
    }
}
