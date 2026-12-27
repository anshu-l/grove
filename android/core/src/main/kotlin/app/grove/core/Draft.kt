package app.grove.core

import java.time.Instant
import kotlinx.serialization.json.JsonElement

/** A task that is not saved yet, from typing or speaking. */
data class Draft(
    val title: String,
    val start: String? = null,
    val deadline: String? = null,
    val duration: Int? = null,
    val high: Boolean = false,
    val list: String? = null,
    val repeat: Repeat? = null,
    val color: TaskColor? = null,
    /** The time was not said clearly and is only a suggestion. */
    val guess: Boolean = false,
)

/** Edits that create [drafts] together, and any list they name that does not exist yet. */
fun Snapshot.add(drafts: List<Draft>, instant: Instant, defaultReminder: Int?): List<Edit> {
    val out = ArrayList<Edit>()
    val madeLists = HashMap<String, String>()
    var rank = nextRank()
    for (d in drafts) {
        val title = d.title.trim()
        if (title.isEmpty()) continue
        val listId = d.list?.trim()?.takeIf { it.isNotEmpty() }?.let { name ->
            listNamed(name)?.id ?: madeLists.getOrPut(name.lowercase()) {
                newId().also { out += addList(it, name, lists.size + madeLists.size + 1.0) }
            }
        }
        val timed = listOfNotNull(
            Reminder.START.takeIf { d.start != null && timeOf(d.start) != null },
            Reminder.DEADLINE.takeIf { d.deadline != null && timeOf(d.deadline) != null },
        )
        val id = newId()
        val set = LinkedHashMap<String, JsonElement>()
        set["title"] = json(title)
        d.start?.let { set["start"] = json(it) }
        d.deadline?.let { set["deadline"] = json(it) }
        d.duration?.let { set["duration"] = json(it) }
        if (d.high) set["prio"] = json(1)
        d.color?.let { set["color"] = json(it.key) }
        listId?.let { set["list"] = json(it) }
        d.repeat?.let {
            set["repeat"] = it.toJson()
            set["series"] = json(id)
            // A repeating task needs a first date to count from.
            if (d.start == null && d.deadline == null) set["start"] = json(it.first(instant).toString())
        }
        if (defaultReminder != null && timed.isNotEmpty()) set["reminders"] = json(timed.map { Reminder(it, defaultReminder) })
        set["rank"] = json(rank++)
        set["created"] = json(utc(instant))
        out += Edit(id, TASK, set)
    }
    return out
}

private fun Repeat.first(instant: Instant) = instant.atZone(java.time.ZoneId.systemDefault()).toLocalDate().let { today ->
    if (every == "day") today else next(today.minusDays(1), today)
}

fun addList(id: String, name: String, rank: Double): Edit =
    Edit(id, LIST, mapOf("name" to json(name), "rank" to json(rank), "hidden" to json(false)))
