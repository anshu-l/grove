package app.grove.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.grove.R
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.color
import app.grove.core.complete
import app.grove.core.dateOf
import app.grove.core.dayName
import app.grove.core.dayText
import app.grove.core.deadline
import app.grove.core.done
import app.grove.core.due
import app.grove.core.duration
import app.grove.core.high
import app.grove.core.level
import app.grove.core.list
import app.grove.core.minutesText
import app.grove.core.name
import app.grove.core.passed
import app.grove.core.reopen
import app.grove.core.repeat
import app.grove.core.shortDate
import app.grove.core.start
import app.grove.core.stepDone
import app.grove.core.title
import app.grove.core.today
import app.grove.core.whenWords
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.flow.map

val Record.shownTitle: String get() = title.ifBlank { "Untitled" }

fun Ui.toggle(task: Record) {
    if (task.done == null) act("Done: ${task.shownTitle}") { complete(task.id, LocalDateTime.now(), Instant.now()) }
    else act("Open again: ${task.shownTitle}") { reopen(task.id) }
}

/** The small words under a title. */
fun Snapshot.about(t: Record, now: LocalDateTime, h24: Boolean, day: Boolean = false, due: Boolean = true): String {
    val today = now.toLocalDate()
    val steps = steps(t.id)
    return listOfNotNull(
        if (day) t.start?.let { whenWords(it, today, h24) } else null,
        t.deadline?.takeIf { due }?.let { (if (passed(it, now)) "Overdue since " else "Due ") + lower(whenWords(it, today, h24)) },
        t.duration?.let(::minutesText),
        if (steps.isEmpty()) null else "${steps.count { it.stepDone }} of ${steps.size} steps",
    ).map(::whole).plus(listOfNotNull(list(t.list)?.name?.takeIf { it.isNotBlank() })).joinToString(DOT)
}

const val DOT = "\u00A0\u00A0·  "

/** Kept on one line: "1 h 30 min". */
private fun whole(words: String) = words.replace(' ', '\u00A0')

/** Weekdays and months are names; today is not. */
fun lower(words: String) = if (words.startsWith("To") || words.startsWith("Yes")) words.replaceFirstChar { it.lowercase() } else words

/** A start that went by was only a plan. Overdue is for deadlines. */
fun lateText(t: Record, now: LocalDateTime): String {
    val today = now.toLocalDate()
    return if (passed(t.deadline, now)) "Overdue since " + lower(whenWords(t.deadline!!.take(10), today, false))
    else "Planned for " + shortDate(dateOf(t.start!!), today)
}

/** Room above a text so that its first line is level with the middle of the circle, at any text size. */
@Composable
private fun Modifier.level(style: TextStyle): Modifier {
    val half = with(LocalDensity.current) { style.lineHeight.toDp() } / 2
    return padding(top = (24.dp - half).coerceAtLeast(0.dp))
}

/** A quiet mark beside the circle, as tall as the row. */
private fun Modifier.colorBar(color: Color) = drawBehind {
    val w = 4.dp.toPx()
    drawRoundRect(color, Offset(w, 12.dp.toPx()), Size(w, (size.height - 22.dp.toPx()).coerceAtLeast(w)), CornerRadius(w / 2))
}

@Composable
fun TaskRow(t: Record, about: String, time: String?, late: Boolean, modifier: Modifier = Modifier, style: TextStyle = Type.body, press: Modifier = Modifier) {
    val ui = ui
    val color = tokens.of(t.color)
    val done = t.done != null
    Row(modifier.fillMaxWidth().then(if (color == null) Modifier else Modifier.colorBar(color)), verticalAlignment = Alignment.Top) {
        Tick(done, if (done) "Open again: ${t.shownTitle}" else "Done: ${t.shownTitle}") { ui.toggle(t) }
        Row(
            Modifier.weight(1f).clickable(onClickLabel = "Open") { ui.go(Routes.task(t.id)) }.then(press).heightIn(min = 48.dp)
                .padding(bottom = 6.dp).semantics(mergeDescendants = true) { t.color?.let { stateDescription = it.label } },
            Arrangement.spacedBy(12.dp), Alignment.Top,
        ) {
            Column(Modifier.weight(1f).level(style)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        t.shownTitle, Modifier.weight(1f, fill = false), if (done) tokens.muted else tokens.ink, style = style, maxLines = 3,
                        overflow = TextOverflow.Ellipsis, textDecoration = if (done) TextDecoration.LineThrough else null,
                    )
                    if (t.repeat != null) Icon(painterResource(R.drawable.ic_repeat), "Repeats", Modifier.size(icon(16)), tokens.muted)
                }
                About(t.high, listOfNotNull(t.color?.meaning, about.ifEmpty { null }).joinToString(DOT), late)
            }
            if (time != null) Text(time, Modifier.level(Type.time), color = if (late) tokens.attention else tokens.muted, style = Type.time)
        }
    }
}

/** The line of details. High priority is a word with its mark, never a mark or a colour alone. */
@Composable
private fun About(high: Boolean, about: String, late: Boolean) {
    if (!high && about.isEmpty()) return
    val words = buildAnnotatedString {
        if (high) withStyle(SpanStyle(tokens.attention)) {
            appendInlineContent("mark", " ")
            append("High")
        }
        if (high && about.isNotEmpty()) append(DOT)
        append(about)
    }
    val mark = InlineTextContent(Placeholder(6.sp, 13.sp, PlaceholderVerticalAlign.TextCenter)) {
        Icon(painterResource(R.drawable.ic_high), null, Modifier.fillMaxSize(), tokens.attention)
    }
    Text(words, Modifier.padding(top = 3.dp), if (late) tokens.attention else tokens.muted, style = Type.small, inlineContent = mapOf("mark" to mark))
}

/** "Tomorrow, 28 Dec" */
fun dayHeading(day: LocalDate, today: LocalDate): String {
    val near = dayText(day, today)
    val date = shortDate(day, today)
    return (if (near == date) dayName(day).take(3) else near) + ", " + date
}
