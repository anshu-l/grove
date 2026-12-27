package app.grove.core

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * [time] is the planned start or, failing that, the deadline ([byDeadline]). [free] is the quiet
 * label's minutes before this row.
 */
data class TodayRow(
    val task: Record,
    val time: LocalTime?,
    val byDeadline: Boolean,
    val overdue: Boolean,
    val free: Int? = null,
)

data class TodayView(
    /** Planned for, or due on, an earlier day. */
    val overdue: List<Record>,
    val timed: List<TodayRow>,
    val anytime: List<TodayRow>,
    val next: String?,
    val allDone: Boolean,
) {
    val isEmpty get() = overdue.isEmpty() && timed.isEmpty() && anytime.isEmpty()
}

/** A deadline with a time passes after that minute; a date passes when the day is over. */
fun passed(deadline: String?, now: LocalDateTime): Boolean = when {
    deadline == null -> false
    timeOf(deadline) != null -> LocalDateTime.parse(deadline) < now.truncatedTo(ChronoUnit.MINUTES)
    else -> dateOf(deadline) < now.toLocalDate()
}

/** Orders a date without a time after every time on that day. */
fun whenKey(s: String): String = if (s.length > 10) s else s + "T24:00"

private val tie = compareByDescending<Record> { it.high }.thenBy { it.created ?: "~" }.thenBy { it.id }
private val ranked = compareBy<Record> { it.rank ?: Double.POSITIVE_INFINITY }.then(tie)

/** A start blocks its duration (30 min if not given); a deadline blocks nothing. */
private fun ends(r: TodayRow): Int = minutes(r.time!!) + if (r.byDeadline) 0 else r.task.duration ?: 30
private fun minutes(t: LocalTime) = t.hour * 60 + t.minute

fun Snapshot.today(now: LocalDateTime, zone: ZoneId): TodayView {
    val day = now.toLocalDate()
    val overdue = ArrayList<Pair<Record, String>>()
    val rows = ArrayList<TodayRow>()
    for (t in open) {
        val late = passed(t.deadline, now)
        val starts = t.start?.let(::dateOf) == day
        val due = t.deadline?.let(::dateOf) == day
        val startTime = if (starts) timeOf(t.start!!) else null
        when {
            starts || due -> rows += TodayRow(
                t, startTime ?: if (due) timeOf(t.deadline!!) else null, startTime == null, late,
            )
            late -> overdue += t to whenKey(t.deadline!!)
            t.start?.let(::dateOf)?.isBefore(day) == true -> overdue += t to whenKey(t.start!!)
        }
    }
    overdue.sortWith(compareBy<Pair<Record, String>> { it.second }.thenBy(tie) { it.first })
    val timed = rows.filter { it.time != null }.sortedWith(compareBy<TodayRow> { it.time }.thenBy(ranked) { it.task })
    val anytime = rows.filter { it.time == null }.sortedWith(compareBy(ranked) { it.task })

    val at = now.hour * 60 + now.minute
    var busy = 0
    val withGaps = timed.mapIndexed { i, r ->
        val free = Math.floorDiv(minutes(r.time!!) - maxOf(busy, at), 5) * 5
        busy = maxOf(busy, ends(r))
        if (i > 0 && free >= 30) r.copy(free = free) else r
    }
    val next = timed.firstOrNull { if (it.byDeadline) minutes(it.time!!) >= at else ends(it) > at }
        ?: anytime.firstOrNull() ?: timed.lastOrNull()
    val allDone = tasks.any { t -> instantOf(t.done)?.atZone(zone)?.toLocalDate() == day }
    return TodayView(overdue.map { it.first }, withGaps, anytime, next?.task?.id, allDone)
}

/** The day a task belongs to: when it is planned, else when it is due. */
fun dayOf(t: Record): LocalDate? = (t.start ?: t.deadline)?.let(::dateOf)

private val byDay = compareBy<Record> { t -> (t.start ?: t.deadline)?.let(::whenKey) ?: "~" }.then(ranked)

/** Open tasks after today, by day. */
fun Snapshot.upcoming(today: LocalDate): Map<LocalDate, List<Record>> = open
    .filter { t -> dayOf(t)?.isAfter(today) == true }.sortedWith(byDay).groupBy { dayOf(it)!! }

enum class WhenFilter { Any, Today, Week, Later, Unplanned }

fun Snapshot.browse(list: String?, highOnly: Boolean, whenIs: WhenFilter, today: LocalDate): List<Record> = open.filter { t ->
    val day = dayOf(t)
    (list == null || t.list == list) && (!highOnly || t.high) && when (whenIs) {
        WhenFilter.Any -> true
        WhenFilter.Today -> day != null && day <= today
        WhenFilter.Week -> day != null && day <= today.plusDays(6)
        WhenFilter.Later -> day != null && day > today.plusDays(6)
        WhenFilter.Unplanned -> day == null
    }
}.sortedWith(byDay)

fun Snapshot.finished(): List<Record> = tasks.filter { it.done != null }.sortedByDescending { it.done }

fun Snapshot.search(text: String): List<Record> {
    val words = text.trim().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
    if (words.isEmpty()) return emptyList()
    return tasks.filter { t ->
        val steps = steps(t.id).joinToString(" ") { it.title }
        val hay = "${t.title} ${t.notes} ${list(t.list)?.name ?: ""} $steps".lowercase()
        words.all { it in hay }
    }.sortedWith(compareBy<Record> { it.done != null }.then(byDay))
}

data class WidgetRow(val id: String, val title: String, val time: String, val overdue: Boolean, val color: TaskColor? = null)
data class WidgetView(val heading: String, val rows: List<WidgetRow>, val more: Int)

/** The widget rules of version 1, deadlines only, still judged by their fixture. The widgets now show [widgetList]. */
fun Snapshot.widget(now: LocalDateTime, limit: Int, h24: Boolean): WidgetView = open
    .filter { it.deadline != null && list(it.list)?.hidden != true }
    .sortedWith(compareBy<Record> { whenKey(it.deadline!!) }.then(tie)).asWidget(now, limit, h24)

internal fun List<Record>.asWidget(now: LocalDateTime, limit: Int, h24: Boolean): WidgetView {
    val today = now.toLocalDate()
    val shown = take(limit)
    val rows = shown.map { WidgetRow(it.id, it.title, it.due?.let { d -> dueText(d, today, h24) } ?: "", passed(it.deadline, now), it.color) }
    val onlyToday = shown.isNotEmpty() && shown.all { t -> t.due?.let(::dateOf) == today }
    return WidgetView(if (onlyToday) "Due today" else "Deadlines", rows, size - shown.size)
}

/** "6 pm" today, "Tue 10 am" within the week, otherwise "5 Jan". */
fun dueText(s: String, today: LocalDate, h24: Boolean): String {
    val day = dateOf(s)
    val time = timeOf(s)?.let { timeText(it, h24) }
    return when (ChronoUnit.DAYS.between(today, day)) {
        0L -> time ?: "Today"
        in 1L..6L -> listOfNotNull(dayName(day).take(3), time).joinToString(" ")
        else -> "${day.dayOfMonth} ${monthName(day).take(3)}"
    }
}

/** When the widget would next read differently without any edit: a deadline passes, or midnight. */
fun Snapshot.nextRefresh(now: LocalDateTime): LocalDateTime {
    val midnight = now.toLocalDate().plusDays(1).atStartOfDay()
    val due = open.mapNotNull { t -> t.deadline?.takeIf { it.length > 10 }?.let { LocalDateTime.parse(it).plusMinutes(1) } }
    return due.filter { it > now && it < midnight }.minOrNull() ?: midnight
}
