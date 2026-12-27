package app.grove.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/** The value that lost a merge, kept locally so the person can still choose it. */
data class Conflict(val name: String, val lost: Field)

data class Merged(val record: Record, val conflicts: List<Conflict>)

private val WATCHED = setOf("title", "notes", "start", "deadline")

/** Equal JSON values, where 1 and 1.0 are the same number. */
fun same(a: JsonElement, b: JsonElement): Boolean = when {
    a == b -> true
    a is JsonNull || b is JsonNull -> false
    a is JsonPrimitive && b is JsonPrimitive ->
        !a.isString && !b.isString && a.doubleOrNull != null && a.doubleOrNull == b.doubleOrNull
    a is JsonArray && b is JsonArray -> a.size == b.size && a.indices.all { same(a[it], b[it]) }
    a is JsonObject && b is JsonObject -> a.size == b.size && a.all { (k, v) -> b[k]?.let { same(v, it) } == true }
    else -> false
}

private fun text(v: JsonElement): String = if (v is JsonPrimitive) v.contentOrNull ?: "" else v.toString()

/** By Unicode code point, so every platform agrees. */
private fun compareText(a: String, b: String): Int {
    val x = a.codePoints().toArray()
    val y = b.codePoints().toArray()
    for (i in 0 until minOf(x.size, y.size)) if (x[i] != y[i]) return x[i] - y[i]
    return x.size - y.size
}

/** Larger time wins. Equal times normally mean the same write; the rest only keeps every device agreed. */
fun newer(a: Field, b: Field): Field = when {
    a.t != b.t -> if (a.t > b.t) a else b
    !same(a.v, b.v) -> if (compareText(text(a.v), text(b.v)) >= 0) a else b
    else -> if (a.b >= b.b) a else b
}

private fun device(x: Field) = x.t.takeLast(8)

/**
 * Merges a remote record into the local one. [waiting] names the local fields the Mac is not
 * known to have. A losing value is reported when the other device wrote the winner without
 * having seen it. A winner that is only a copy (`b == t`, see Actions) has seen nothing.
 */
fun merge(local: Record, remote: Record, waiting: Set<String> = emptySet()): Merged {
    val f = LinkedHashMap(local.f)
    val conflicts = ArrayList<Conflict>()
    for ((name, b) in remote.f) {
        val a = local.f[name]
        if (a == null) {
            f[name] = b
            continue
        }
        val win = newer(a, b)
        val lose = if (win === a) b else a
        f[name] = win
        if (name !in WATCHED || a.t == b.t || same(a.v, b.v)) continue
        val unaware = if (win.b == win.t) lose.b != lose.t else win.b < lose.t
        val unseen = lose === a && name in waiting && lose.b != win.t && win.b != lose.t
        if (device(win) != device(lose) && (unaware || unseen)) conflicts += Conflict(name, lose)
    }
    return Merged(Record(local.id, local.type, f), conflicts.sortedBy { it.name })
}
