package app.grove.core

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlinx.serialization.json.JsonPrimitive

// The Deadlines list, its filters, hand-made order, history and yearly heatmap. Follows core/src/deadlines.js.

/** What a colour says beside its look. Blue and green mean whatever the person wants. */
enum class TaskColor(val key: String, val label: String, val meaning: String?) {
    Red("red", "Red, urgent", "Urgent"),
    Orange("orange", "Orange, important", "Important"),
    Blue("blue", "Blue", null),
    Green("green", "Green", null),
}

val Record.color: TaskColor? get() = str("color")?.let { key -> TaskColor.entries.firstOrNull { it.key == key } }

/** Set by dragging in the Deadlines list. */
val Record.order: Double? get() = (this["order"] as? JsonPrimitive)?.takeIf { !it.isString }?.let { num("order") }?.takeIf { it.isFinite() }

/** The day, or day and time, a task counts for: its deadline, else its start. */
val Record.due: String? get() = deadline ?: start

enum class Bucket { Overdue, Earlier, Today, Tomorrow, Week, Later, None }

fun bucket(t: Record, now: LocalDateTime): Bucket {
    val due = t.due ?: return Bucket.None
    if (passed(t.deadline, now)) return Bucket.Overdue
    val days = ChronoUnit.DAYS.between(now.toLocalDate(), dateOf(due))
    return when {
        days < 0 -> Bucket.Earlier
        days == 0L -> Bucket.Today
        days == 1L -> Bucket.Tomorrow
        days <= 7 -> Bucket.Week
        else -> Bucket.Later
    }
}

enum class DueFilter(val buckets: Set<Bucket>) {
    All(Bucket.entries.toSet()),
    Today(setOf(Bucket.Overdue, Bucket.Earlier, Bucket.Today)),
    Tomorrow(setOf(Bucket.Tomorrow)),
    Week(setOf(Bucket.Week)),
}

fun List<Record>.filter(by: DueFilter, now: LocalDateTime): List<Record> = filter { bucket(it, now) in by.buckets }

private val tie = compareByDescending<Record> { it.int("prio") ?: 0 }.thenBy { it.created ?: "~" }.thenBy { it.id }
private fun key(t: Record) = t.due?.let(::whenKey) ?: "~"
private val byDue = compareBy<Record> { key(it) }.then(tie)

/** Open tasks. Ones that were dragged keep their order; the others slot in before the first later due date. */
fun Snapshot.deadlines(): List<Record> {
    val (placed, loose) = open.partition { it.order != null }
    val out = placed.sortedWith(compareBy<Record> { it.order }.then(tie)).toMutableList()
    for (t in loose.sortedWith(byDue)) {
        val at = out.indexOfFirst { key(it) > key(t) }
        out.add(if (at < 0) out.size else at, t)
    }
    return out
}

private const val GAP = 1024.0

/**
 * Drags [id] to position [to] of the rows on screen ([visible], a part of [rows] in the same order). Returns the
 * `order` values to write, usually only that of the dragged task.
 */
fun move(rows: List<Record>, visible: List<String>, id: String, to: Int): Map<String, Double> {
    val rest = visible - id
    if (rest.isEmpty() || visible.indexOf(id) == to) return emptyMap()
    val all = rows.map { it.id }.filterTo(ArrayList()) { it != id }
    val at = if (to < rest.size) all.indexOf(rest[maxOf(0, to)]) else all.indexOf(rest.last()) + 1
    all.add(at, id)
    val value = rows.associate { it.id to it.order }
    val others = all.filter { it != id }.map { value[it] }
    if (others.indices.all { i -> others[i] != null && (i == 0 || others[i]!! > others[i - 1]!!) }) {
        val before = all.getOrNull(at - 1)?.let(value::get)
        val after = all.getOrNull(at + 1)?.let(value::get)
        val mid = if (before == null) after!! - GAP else if (after == null) before + GAP else (before + after) / 2
        if ((before == null || mid > before) && (after == null || mid < after)) return mapOf(id to mid)
    }
    return all.withIndex().associate { (i, x) -> x to (i + 1) * GAP }.filter { (x, v) -> value[x] != v }
}

/** [move] as writes. */
fun Snapshot.drag(visible: List<String>, id: String, to: Int): List<Edit> =
    move(deadlines(), visible, id, to).map { (x, v) -> Edit(x, TASK, mapOf("order" to json(v))) }

/** Tasks by the day they are due, open ones first, then by time. */
fun Snapshot.byDueDay(): Map<LocalDate, List<Record>> =
    tasks.filter { it.due != null }.sortedWith(compareBy<Record> { it.done != null }.then(byDue)).groupBy { dateOf(it.due!!) }

/** A finished task, the local day it was finished on, and whether that was in time; null without a deadline. */
data class Completed(val task: Record, val day: LocalDate, val onTime: Boolean?)

/** Newest first. */
fun Snapshot.completed(zone: ZoneId): List<Completed> = tasks
    .filter { it.done != null }
    .sortedWith(compareByDescending<Record> { it.done }.thenBy { it.id })
    .mapNotNull { t ->
        val at = instantOf(t.done)?.atZone(zone)?.toLocalDateTime() ?: return@mapNotNull null
        Completed(t, at.toLocalDate(), t.deadline?.let { !passed(it, at) })
    }

/** The shade of a day: 0 none, 1 one, 2 two, 3 three or four, 4 five or more. */
fun level(n: Int): Int = if (n >= 5) 4 else if (n >= 3) 3 else n

data class YearView(
    val days: Map<LocalDate, Int>,
    val months: List<Int>,
    val total: Int,
    val onTime: Int,
    val late: Int,
    /** Days in a row with something finished, up to today, or yesterday while today is still empty. */
    val streak: Int,
    val best: Int,
)

/** [all] is every finished task; the streaks count across years. */
fun heatmap(all: List<Completed>, year: Int, today: LocalDate): YearView {
    val mine = all.filter { it.day.year == year }
    val days = mine.groupingBy { it.day }.eachCount()
    val worked = all.mapTo(sortedSetOf()) { it.day }
    var best = 0
    var run = 0
    var last: LocalDate? = null
    for (d in worked) {
        run = if (last?.plusDays(1) == d) run + 1 else 1
        best = maxOf(best, run)
        last = d
    }
    val from = if (today in worked) today else today.minusDays(1)
    return YearView(
        days, (1..12).map { m -> mine.count { it.day.monthValue == m } }, mine.size,
        mine.count { it.onTime == true }, mine.count { it.onTime == false },
        generateSequence(from) { it.minusDays(1) }.takeWhile { it in worked }.count(), best,
    )
}

/** The home-screen widgets: the Deadlines list without the lists hidden from widgets. */
fun Snapshot.widgetList(now: LocalDateTime, limit: Int, h24: Boolean): WidgetView {
    val today = now.toLocalDate()
    val all = deadlines().filter { list(it.list)?.hidden != true }
    val shown = all.take(limit)
    val rows = shown.map { WidgetRow(it.id, it.title, it.due?.let { d -> dueText(d, today, h24) } ?: "", passed(it.deadline, now), it.color) }
    val onlyToday = shown.isNotEmpty() && shown.all { t -> t.due?.let(::dateOf) == today }
    return WidgetView(if (onlyToday) "Due today" else "Deadlines", rows, all.size - shown.size)
}
