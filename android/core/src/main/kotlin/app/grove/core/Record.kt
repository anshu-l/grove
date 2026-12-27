package app.grove.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull

/** One field: value, HLC of the write, and the HLC it replaced as last synced. */
data class Field(val v: JsonElement, val t: String, val b: String = "")

/** The unit of storage and sync. Its meaning depends on [type]: "task", "step" or "list". */
data class Record(val id: String, val type: String, val f: Map<String, Field>) {
    operator fun get(name: String): JsonElement? = f[name]?.v?.takeIf { it !is JsonNull }

    fun str(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotEmpty() }
    fun int(name: String): Int? = num(name)?.toInt()
    fun num(name: String): Double? = (this[name] as? JsonPrimitive)?.doubleOrNull
    fun flag(name: String): Boolean = (this[name] as? JsonPrimitive)?.booleanOrNull == true

    /** The time of every field, used to tell which writes the relay already has. */
    fun times(): Map<String, String> = f.mapValues { it.value.t }

    fun toJson(): JsonObject = JsonObject(
        mapOf(
            "id" to JsonPrimitive(id),
            "type" to JsonPrimitive(type),
            "f" to JsonObject(
                f.mapValues { (_, x) ->
                    JsonObject(mapOf("v" to x.v, "t" to JsonPrimitive(x.t), "b" to JsonPrimitive(x.b)))
                },
            ),
        ),
    )

    companion object {
        private const val MAX_ID = 300

        /** Throws IllegalArgumentException if the shape is wrong. */
        fun fromJson(json: JsonElement): Record {
            val o = json as? JsonObject ?: throw IllegalArgumentException("record is not an object")
            fun text(o: JsonObject, name: String) = (o[name] as? JsonPrimitive)?.contentOrNull
            val id = text(o, "id")
            val type = text(o, "type")
            require(!id.isNullOrEmpty() && !type.isNullOrEmpty()) { "record has no id or type" }
            require(id.length <= MAX_ID && type.length <= MAX_ID && (id + type).none(Char::isISOControl)) { "bad id or type" }
            val fields = o["f"] as? JsonObject ?: throw IllegalArgumentException("record has no fields")
            return Record(id, type, fields.mapValues { (_, x) ->
                val field = x as? JsonObject ?: throw IllegalArgumentException("bad field")
                val t = requireNotNull(text(field, "t")) { "field has no time" }
                Field(field["v"] ?: JsonNull, t, text(field, "b") ?: "")
            })
        }

        fun parse(text: String): Record = fromJson(Json.parseToJsonElement(text))
    }
}

const val TASK = "task"
const val STEP = "step"
const val LIST = "list"

val Record.title: String get() = str("title") ?: ""
val Record.notes: String get() = str("notes") ?: ""
val Record.list: String? get() = str("list")
val Record.high: Boolean get() = (int("prio") ?: 0) > 0
val Record.start: String? get() = str("start")?.takeIf(::isWhen)
val Record.deadline: String? get() = str("deadline")?.takeIf(::isWhen)
val Record.duration: Int? get() = int("duration")?.takeIf { it > 0 }
val Record.done: String? get() = str("done")
val Record.snooze: String? get() = str("snooze")
val Record.created: String? get() = str("created")
val Record.rank: Double? get() = num("rank")
val Record.series: String? get() = str("series")
val Record.template: JsonObject? get() = this["template"] as? JsonObject
val Record.repeat: Repeat? get() = this["repeat"]?.let(Repeat::fromJson)
val Record.reminders: List<Reminder>
    get() = (this["reminders"] as? JsonArray).orEmpty().mapNotNull(Reminder::fromJson)
val Record.deleted: Boolean get() = flag("deleted")
val Record.hidden: Boolean get() = flag("hidden")
val Record.name: String get() = str("name") ?: ""
val Record.taskId: String? get() = str("task")
val Record.stepDone: Boolean get() = flag("done") || str("done")?.let { it != "false" } == true

/** An alert [minutes] before the start or the deadline. */
data class Reminder(val anchor: String, val minutes: Int) {
    fun toJson() = JsonObject(mapOf("a" to JsonPrimitive(anchor), "m" to JsonPrimitive(minutes)))

    companion object {
        const val START = "start"
        const val DEADLINE = "deadline"

        fun fromJson(e: JsonElement): Reminder? {
            val o = e as? JsonObject ?: return null
            val a = (o["a"] as? JsonPrimitive)?.contentOrNull
            val m = (o["m"] as? JsonPrimitive)?.intOrNull
            return if ((a == START || a == DEADLINE) && m != null && m >= 0) Reminder(a, m) else null
        }
    }
}

fun json(v: String?): JsonElement = if (v == null) JsonNull else JsonPrimitive(v)

/** Whole numbers without ".0", as the Mac writes them, so that both devices store the same text. */
fun json(v: Number?): JsonElement = when {
    v == null -> JsonNull
    v is Double && v % 1.0 == 0.0 && v in -1e15..1e15 -> JsonPrimitive(v.toLong())
    else -> JsonPrimitive(v)
}

fun json(v: Boolean): JsonElement = JsonPrimitive(v)
fun json(v: List<Reminder>): JsonElement = if (v.isEmpty()) JsonNull else JsonArray(v.map { it.toJson() })

/** Everything the app knows, indexed once per change. Deleted and doubled ones stay in [records] only. */
class Snapshot(val records: Map<String, Record> = emptyMap()) {
    private val live = records.values.filter { !it.deleted }
    private val doubled = extraOccurrences(live.filter { it.type == TASK && it.done == null })
    val tasks: List<Record> = live.filter { it.type == TASK && it.id !in doubled }
    val lists: List<Record> = live.filter { it.type == LIST }.sortedWith(byRank { it.name })
    private val steps = live.filter { it.type == STEP && it.taskId != null }.groupBy { it.taskId!! }

    val open: List<Record> = tasks.filter { it.done == null }

    fun task(id: String): Record? = records[id]?.takeIf { it.type == TASK && !it.deleted }
    fun steps(taskId: String): List<Record> = steps[taskId].orEmpty().sortedWith(byRank { it.id })
    fun list(id: String?): Record? = records[id]?.takeIf { it.type == LIST && !it.deleted }
    fun listNamed(name: String): Record? = lists.firstOrNull { it.name.equals(name.trim(), ignoreCase = true) }
    fun nextRank(): Double = (tasks.maxOfOrNull { it.rank ?: 0.0 } ?: 0.0) + 1
}

fun byRank(tie: (Record) -> String): Comparator<Record> =
    compareBy<Record> { it.rank ?: Double.MAX_VALUE }.thenBy { it.created ?: "" }.thenBy { tie(it) }

/** The edits that put things back as they are in [this] snapshot. New records are marked deleted. */
fun Snapshot.inverse(edits: List<Edit>): List<Edit> = edits.asReversed().map { e ->
    val old = records[e.id]
    if (old == null) Edit(e.id, e.type, mapOf("deleted" to json(true)))
    else Edit(e.id, e.type, (e.set.keys + e.copied.keys).associateWith { name ->
        old.f[name]?.v ?: if (name == "deleted") json(false) else JsonNull
    })
}
