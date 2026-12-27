package app.grove.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

// A port of core/src/split.js: several spoken tasks in one text.

/** Splitting only asks whether a detail is there, never which date it is. */
private val ANY_DAY: LocalDate = LocalDate.of(2026, 1, 1)
private val STOP = Regex("[.।;?!]")
private val ONE_LETTER = Regex("\\p{L}")
private val TRIM_START = Regex("^[$WS,;]+")
private val TRIM_END = Regex("[$WS,;.।]+$")

private class Look(val words: List<String>, val timed: Boolean, val english: Boolean, val hindi: Boolean)

private fun look(tk: List<Token>): Look {
    val items = recognise(tk, ANY_DAY)
    val used = items.flatMapTo(HashSet()) { it.i until it.j }
    val words = tk.filterIndexed { k, _ -> k !in used }.mapNotNull { it.w?.takeIf(String::isNotEmpty) }
        .dropWhile { it in Words.fillers }.dropLastWhile { it in Words.hai }
    val enough = words.size >= 2
    return Look(
        words,
        timed = words.isNotEmpty() && items.any { it.kind == Kind.When },
        english = enough && words.first() in Words.verbs,
        hindi = enough && words.last() in Words.hindiVerbs,
    )
}

private fun twoTasks(left: List<Token>, right: List<Token>): Boolean {
    val l = look(left)
    val r = look(right)
    if (r.words.size == 2 && r.english && r.words[1] in Words.pronouns) return false // "send it"
    if (r.english && r.words[0] in Words.nounVerbs && l.english && l.words[0] in Words.shoppingVerbs &&
        r.words[1] !in Words.determiners
    ) return false // "buy milk and water bottles"
    if (l.english || l.hindi) return r.english || r.hindi || (l.timed && r.timed)
    return l.timed && (r.english || r.timed)
}

private class Piece(val from: Int, val to: Int, val hard: Boolean)

fun split(text: String): List<String> = text.split(Regex("\n+")).flatMap(::splitLine).filter(LETTER::containsMatchIn)

private fun splitLine(line: String): List<String> {
    val all = tokenize(line)
    val items = recognise(all, ANY_DAY)
    fun inside(i: Int) = items.any { it.i < i && i < it.j } // never cut "every mon, wed and fri"
    val pieces = ArrayList<Piece>()
    var from = 0
    var hard = false
    fun close(to: Int, next: Int, nextHard: Boolean) {
        if (to > from) {
            pieces += Piece(from, to, hard)
            hard = nextHard
        } else if (nextHard) {
            hard = true
        }
        from = next
    }
    all.forEachIndexed { i, t ->
        val w = t.w
        val following = all.getOrNull(i + 1)?.w
        val again = (w == "phir" && following == "se") || (w == "फिर" && following == "से")
        if (w in Words.splitWords && !again && !inside(i) && i > 0 && i < all.size - 1) {
            close(i, i + 1, false)
        } else if (!inside(i + 1) && i < all.size - 1) {
            val shortened = t.tail == "." && w != null && (w in Words.abbreviations || ONE_LETTER.matches(w))
            if (STOP.containsMatchIn(t.tail) && !shortened) close(i + 1, i + 1, true)
            else if (',' in t.tail) close(i + 1, i + 1, false)
        }
    }
    close(all.size, all.size, false)

    val parts = ArrayList<IntRange>()
    for (p in pieces) {
        val last = parts.lastOrNull()
        val piece = all.subList(p.from, p.to)
        val before = last?.let { all.subList(it.first, it.last + 1) }
        val cut = before != null &&
            if (p.hard) look(piece).words.isNotEmpty() && look(before).words.isNotEmpty() else twoTasks(before, piece)
        if (last == null || cut) parts += p.from until p.to
        else parts[parts.lastIndex] = last.first until p.to
    }
    return parts.map { line.substring(all[it.first].a, all[it.last].b).replace(TRIM_START, "").replace(TRIM_END, "") }
}

/** Every task in the text. A date said once carries on to later tasks that have a time and no date. */
fun parseAll(text: String, at: Instant, zone: ZoneId): List<Parsed> {
    var carry: Carry? = null
    return split(text).map { part ->
        val u = understand(part, at, zone, carry = carry)
        val v = u.task.start ?: u.task.deadline
        if (v != null && (u.dated || dateOf(v) == carry?.date)) {
            val minute = timeOf(v)?.let { it.hour * 60 + it.minute }
            carry = Carry(dateOf(v), minute ?: if (u.dated) null else carry?.after)
        }
        u.task
    }
}
