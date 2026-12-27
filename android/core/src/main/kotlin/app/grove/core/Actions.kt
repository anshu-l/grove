package app.grove.core

import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.temporal.ChronoUnit
import java.util.UUID
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

// Each action only computes field writes. The store stamps, saves and can invert them.

fun newId(): String = UUID.randomUUID().toString()

fun Snapshot.complete(id: String, now: LocalDateTime, instant: Instant): List<Edit> {
    val task = task(id)?.takeIf { it.done == null } ?: return emptyList()
    val done = Edit(id, TASK, mapOf("done" to json(utc(instant)), "snooze" to JsonNull))
    return listOf(done) + createNext(task, now.toLocalDate())
}

fun Snapshot.reopen(id: String): List<Edit> {
    val task = task(id)?.takeIf { it.done != null } ?: return emptyList()
    val undone = Edit(id, TASK, mapOf("done" to JsonNull))
    if (task.repeat == null) return listOf(undone)
    val series = task.series ?: task.id
    val later = records.values.filter { it.type == TASK && !it.deleted && it.series == series && it.id > id }
    // An older one out of the history: the series has long moved on, and its open occurrence is not this one's next.
    if (later.any { it.done != null }) return listOf(undone)
    // The occurrence that completing it created goes away again, unless it has been worked on. There can be two, one of
    // them hidden, when two devices completed it on different days.
    return listOf(undone) + later.filter { n -> n.untouched("order") && steps(n.id).all { it.untouched() } }
        .map { Edit(it.id, TASK, mapOf("deleted" to json(true))) }
}

/** Still as it was created from the occurrence before it. [but]: dragging another task can renumber this one. */
private fun Record.untouched(but: String? = null) = f.all { (name, x) -> name == "deleted" || name == but || x.b == x.t }

/**
 * What of [set] may count for the later occurrences of [task] as well. Taking away its last date is left out: a repeat
 * without a date has no next occurrence, so the series would silently end.
 */
fun forLater(task: Record, set: Map<String, JsonElement>): Map<String, JsonElement> {
    fun kept(name: String) = (if (name in set) set[name] else source(task, name)?.v).let { it != null && it !is JsonNull }
    return if (kept("start") || kept("deadline")) set else set - "start" - "deadline"
}

/** Delete one task. For a repeating task this either skips to the next one or ends the series. */
fun Snapshot.delete(id: String, today: LocalDate, future: Boolean = false): List<Edit> {
    val task = task(id) ?: return emptyList()
    val gone = Edit(id, TASK, mapOf("deleted" to json(true)))
    return if (future || task.repeat == null || task.done != null) listOf(gone)
    else listOf(gone) + createNext(task, today)
}

/** Everything a later occurrence is made from. A template always holds all of it, null where not set. */
private val TEMPLATE = listOf("title", "notes", "list", "prio", "start", "duration", "deadline", "repeat", "reminders", "rank")

/** The new start when a task is planned for today: its time if that is still ahead, else the date only. */
fun startToday(start: String?, now: LocalDateTime): String {
    if (start != null && dateOf(start) == now.toLocalDate()) return start
    val time = start?.let(::timeOf)?.takeIf { now.toLocalDate().atTime(it).isAfter(now) }
    return whenText(now.toLocalDate(), time)
}

/** Plan for today. The deadline is never touched. */
fun Snapshot.moveToToday(ids: List<String>, now: LocalDateTime): List<Edit> = ids.mapNotNull { id ->
    val task = task(id) ?: return@mapNotNull null
    editTask(task, mapOf("start" to json(startToday(task.start, now))), onlyThis = true)
}

/**
 * Field writes for one task. On a repeating task [onlyThis] first remembers the original values in
 * `template`, so later occurrences keep them; otherwise the change also applies to the future.
 */
fun editTask(task: Record, set: Map<String, JsonElement>, onlyThis: Boolean): Edit {
    val template = task.template
    if (task.repeat == null || (onlyThis && template != null) || (!onlyThis && template == null)) return Edit(task.id, TASK, set)
    val next = if (template == null) TEMPLATE.associateWith { task[it] ?: JsonNull } else template + set.filterKeys { it in TEMPLATE }
    return Edit(task.id, TASK, set + ("template" to JsonObject(next)))
}

fun Snapshot.snooze(id: String, instant: Instant, minutes: Long = 10): List<Edit> {
    if (task(id)?.done != null || task(id) == null) return emptyList()
    return listOf(Edit(id, TASK, mapOf("snooze" to json(utc(instant.plus(minutes, ChronoUnit.MINUTES))))))
}

/** The values each new occurrence starts from, with the stamps they were written at. */
private fun source(task: Record, name: String): Field? {
    val template = task.f["template"]?.takeIf { it.v is JsonObject }
    val v = (template?.v as? JsonObject)?.get(name)
    return if (template != null && v != null) Field(v, template.t) else task.f[name]
}

private const val ZERO = "0000000000000-0000-00000000"
private val COPIED = listOf("title", "notes", "list", "prio", "duration", "repeat", "reminders", "rank")

/** The occurrence after [task]: the same id, values and stamps on every device that computes it. */
fun nextOccurrence(task: Record, today: LocalDate): Triple<String, LocalDate, Map<String, Field>>? {
    val rule = source(task, "repeat")?.v?.let(Repeat::fromJson) ?: return null
    fun day(name: String) = (source(task, name)?.v as? JsonPrimitive)?.contentOrNull?.takeIf(::isWhen)
    val start = day("start")
    val deadline = day("deadline")
    val anchor = dateOf(start ?: deadline ?: return null)
    val date = rule.next(anchor, today)
    val shift = ChronoUnit.DAYS.between(anchor, date)
    val series = task.series ?: task.id

    val f = LinkedHashMap<String, Field>()
    fun put(name: String, v: JsonElement, t: String) {
        if (v !is JsonNull) f[name] = Field(v, t, t)
    }
    for (name in COPIED) source(task, name)?.let { put(name, it.v, it.t) }
    // Colour carries on, but it is never part of "only this one": it is always the task's own. The dragged place stays behind.
    task.f["color"]?.let { put("color", it.v, it.t) }
    val moved = listOfNotNull(source(task, "start")?.t, source(task, "deadline")?.t).max()
    if (start != null) put("start", json(withDate(start, dateOf(start).plusDays(shift))), moved)
    if (deadline != null) put("deadline", json(withDate(deadline, dateOf(deadline).plusDays(shift))), moved)
    put("series", json(series), ZERO)
    put("created", json("${date}T00:00:00Z"), ZERO)
    return Triple("$series:$date", date, f)
}

/** `deleted:false` is an ordinary write with the completion's stamp, so undo settles both tasks alike. */
private fun Snapshot.createNext(task: Record, today: LocalDate): List<Edit> {
    val (id, _, fields) = nextOccurrence(task, today) ?: return emptyList()
    val alive = mapOf("deleted" to json(false))
    return listOf(Edit(id, TASK, alive, fields)) + steps(task.id).map { step ->
        val f = LinkedHashMap<String, Field>()
        f["task"] = Field(json(id), ZERO, ZERO)
        for (name in listOf("title", "rank")) step.f[name]?.let { f[name] = Field(it.v, it.t, it.t) }
        Edit(id + "/" + step.id.substringAfterLast('/'), STEP, alive, f)
    }
}

/**
 * Two devices that complete the same occurrence on different days create different next dates. These are
 * the earlier open ones nobody has edited. They are hidden and never deleted: if the other device undoes
 * its completion meanwhile, deleting would end the series.
 */
internal fun extraOccurrences(open: List<Record>): Set<String> = open
    .filter { ':' in it.id && it.series != null }
    .groupBy { it.series }.values
    .flatMap { group -> group.sortedBy { it.id }.dropLast(1) }
    .filter { it.untouched() }
    .mapTo(HashSet()) { it.id }
