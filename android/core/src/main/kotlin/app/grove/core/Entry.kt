package app.grove.core

import kotlinx.serialization.json.JsonElement

/**
 * One stored record and what sync knows about it, per field:
 * [known] is the time of the write the Mac is known to have; a field whose time differs is waiting.
 * [lost] holds values that lost a merge and can still be chosen.
 */
data class Entry(
    val record: Record,
    val known: Map<String, String> = emptyMap(),
    val lost: Map<String, Field> = emptyMap(),
) {
    val waiting: Set<String> get() = record.f.filter { (name, x) -> known[name] != x.t }.keys
    val dirty: Boolean get() = record.f.any { (name, x) -> known[name] != x.t }

    /** The Mac has [copy]. Edits made since it was sent keep the record dirty. */
    fun acknowledged(copy: Record) = copy(known = known + copy.times())

    /** The Mac's copy arrived. [waiting] as it was before the answer said anything about this record. */
    fun received(remote: Record, waiting: Set<String> = this.waiting): Entry {
        val m = merge(record, remote, waiting)
        val notes = lost + m.conflicts.associate { it.name to it.lost }
        return copy(
            record = m.record,
            known = known + remote.times(),
            lost = notes.filter { (name, x) -> m.record.f[name]?.let { same(it.v, x.v) } != true },
        )
    }

    /** Nothing is known about the other side: another Mac, or a store it had to start again. */
    fun unsent() = copy(known = emptyMap())

    companion object {
        fun arrived(remote: Record) = Entry(remote, remote.times())
    }
}

/**
 * Applies one local edit. All edits of one action share the stamp [t].
 * `copied` fields keep the stamp of the value they were copied from, so a late copy never beats a newer edit.
 */
fun Entry?.write(e: Edit, t: String): Entry {
    val old = this ?: Entry(Record(e.id, e.type, emptyMap()))
    val f = LinkedHashMap(old.record.f)
    for ((name, x) in e.copied) f[name] = f[name]?.let { newer(it, x) } ?: x
    for ((name, v) in e.set) {
        val before = f[name]
        val b = when {
            before == null -> ""
            old.known[name] != before.t -> before.b
            else -> before.t
        }
        f[name] = Field(v, t, b)
    }
    return old.copy(record = old.record.copy(f = f), lost = old.lost - e.set.keys)
}

/** A set of field writes to one record. Creating a record is an edit whose id is new. */
data class Edit(
    val id: String,
    val type: String,
    val set: Map<String, JsonElement>,
    val copied: Map<String, Field> = emptyMap(),
)
