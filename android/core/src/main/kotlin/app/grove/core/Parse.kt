package app.grove.core

import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** One understood piece of the text. [kind] is start, deadline, duration, prio, list or repeat. */
data class Span(val kind: String, val start: Int, val end: Int, val text: String, val guess: Boolean = false)

data class Parsed(
    val title: String,
    val start: String? = null,
    val deadline: String? = null,
    val duration: Int? = null,
    val high: Boolean = false,
    val list: String? = null,
    val repeat: Repeat? = null,
    val spans: List<Span> = emptyList(),
) {
    fun draft() = Draft(title, start, deadline, duration, high, list, repeat, null, spans.any { it.guess })
}

/** [ignore]: ranges whose words stay in the title, because the person removed what was understood there. */
fun parse(text: String, at: Instant, zone: ZoneId, ignore: List<IntRange> = emptyList()): Parsed =
    understand(text, at, zone, ignore).task

/**
 * [parse] while looking at another [day]: a time or a repeat without a date of its own counts from that day, so "6 pm"
 * is that evening and "every monday" starts on the first Monday from there. Words that name a date keep their meaning.
 */
fun parseOn(day: LocalDate, text: String, at: Instant, zone: ZoneId, ignore: List<IntRange> = emptyList()): Parsed {
    val plain = understand(text, at, zone, ignore)
    return if (plain.dated || day == at.atZone(zone).toLocalDate()) plain.task
    else understand(text, day.atStartOfDay(zone).toInstant(), zone, ignore).task
}

/** The last date named by an earlier part, and the minute of the day after which a guess should fall. */
internal class Carry(val date: LocalDate, val after: Int?)

internal class Understood(val task: Parsed, val dated: Boolean)

/** Neighbouring dates and times that belong together. */
private class Group(val i: Int, var j: Int, var role: String?) {
    var date: LocalDate? = null
    var clock: Clock? = null
    var part: String? = null
    var ahead: Int? = null
    var closed = false
    val parts = ArrayList<Group>()

    fun clashes(date: LocalDate?, clock: Clock?, part: String?, ahead: Int?) =
        (date != null && this.date != null) || (clock != null && this.clock != null) ||
            (part != null && this.part != null) || (ahead != null && this.ahead != null)

    fun take(date: LocalDate?, clock: Clock?, part: String?, ahead: Int?) {
        if (date != null) this.date = date
        if (clock != null) this.clock = clock
        if (part != null) this.part = part
        if (ahead != null) this.ahead = ahead
    }
}

/** "compare today and tomorrow", "today or tomorrow": two dates joined by a word are not a plan. */
private fun plainDates(items: List<Item>, tk: List<Token>): List<Item> {
    val drop = HashSet<Item>()
    for ((x, y) in items.zipWithNext()) {
        if (x.date != null && y.date != null && x.j + 1 == y.i && tk[x.j].w in Words.joiners) drop += listOf(x, y)
    }
    return items.filter { it !in drop }
}

private fun gather(items: List<Item>): Pair<Group?, Group?> {
    val groups = ArrayList<Group>()
    var g: Group? = null
    for (it in items) {
        if (it.kind != Kind.When) {
            g = null
            continue
        }
        val open = g
        val joins = open != null && open.j == it.i && !open.closed &&
            !(it.role != null && it.role != open.role && it.prefixed) &&
            !open.clashes(it.date, it.clock, it.part, it.ahead) && open.ahead == null && it.ahead == null
        val into = if (open != null && joins) {
            open.j = it.j
            open.role = it.role ?: open.role
            open
        } else {
            Group(it.i, it.j, it.role).also(groups::add)
        }
        into.take(it.date, it.clock, it.part, it.ahead)
        into.closed = it.suffixed
        g = into
    }
    fun pick(deadline: Boolean): Group? {
        val out = Group(0, 0, null)
        for (x in groups) {
            if ((x.role == "deadline") != deadline) continue
            if (out.clashes(x.date, x.clock, x.part, x.ahead) || (out.parts.isNotEmpty() && (out.ahead != null || x.ahead != null))) continue
            out.take(x.date, x.clock, x.part, x.ahead)
            out.parts += x
        }
        return out.takeIf { it.parts.isNotEmpty() }
    }
    return pick(false) to pick(true)
}

/** Minutes of the day a time may mean, in order. Over 1440 is after midnight of that night. */
private class Choice(val list: List<Int>, val guess: Boolean, val soft: Boolean = false)

private fun choices(c: Clock, part: String?): Choice {
    if (c.exact) return Choice(listOf(c.h * 60 + c.m), false)
    val h = c.h % 12
    return when (part) {
        "morning" -> Choice(listOf(h * 60 + c.m), false)
        "afternoon" -> Choice(listOf((if (h <= 7) h + 12 else h) * 60 + c.m), false)
        "evening" -> Choice(listOf((h + 12) * 60 + c.m), false)
        "night" -> Choice(listOf(if (h == 0 && c.m == 0) 1439 else (if (h < 6) h + 24 else h + 12) * 60 + c.m), false)
        else -> Choice(listOf(h, h + 12).map { it * 60 + c.m }.filter { it in 420 until 1320 }, true)
    }
}

private class Settled(val v: String, val guess: Boolean) {
    val date: LocalDate get() = dateOf(v)
    val minute: Int? get() = timeOf(v)?.let { it.hour * 60 + it.minute }
}

private fun atMinute(date: LocalDate, min: Int): String =
    whenText(date.plusDays(min / 1440L), LocalTime.of(min % 1440 / 60, min % 60))

/** Like [parse], and says whether the text itself named a date. */
internal fun understand(text: String, at: Instant, zone: ZoneId, ignore: List<IntRange> = emptyList(), carry: Carry? = null): Understood {
    fun local(i: Instant) = i.atZone(zone).toLocalDateTime().truncatedTo(ChronoUnit.MINUTES)
    val now = local(at)
    val today = now.toLocalDate()
    val nowMin = now.hour * 60 + now.minute
    val tk = tokenize(text)
    for (t in tk) if (ignore.any { t.s <= it.last && it.first < t.e }) t.w = null
    val items = plainDates(recognise(tk, today), tk)
    var (s0, d0) = gather(items)
    val repeat = items.firstOrNull { it.kind == Kind.Repeat }
    if (repeat?.part != null) { // "every morning"
        if (s0 == null && d0 == null) s0 = Group(0, 0, null)
        s0?.let { if (it.part == null) it.part = repeat.part }
    }
    var duration = items.firstOrNull { it.kind == Kind.Duration }?.min

    /** First date the repeat allows, from [from] on. */
    fun onRule(from: LocalDate): LocalDate {
        val r = repeat?.rule ?: return from
        return generateSequence(from) { it.plusDays(1) }.first { d ->
            when (r.every) {
                "weekday" -> d.dayOfWeek.value <= 5
                "week" -> r.days.isEmpty() || d.dayOfWeek.value in r.days
                "month" -> r.day == null || d.dayOfMonth == minOf(r.day, YearMonth.from(d).lengthOfMonth())
                else -> true
            }
        }
    }

    fun settle(g: Group, base: Carry?, repeats: Boolean): Settled {
        g.ahead?.let { return Settled(local(at.plusSeconds(it * 60L)).let { t -> whenText(t.toLocalDate(), t.toLocalTime()) }, false) }
        val opt = g.clock?.let { c ->
            val to = c.to
            if (to != null && to.exact && !c.exact) { // "3 to 4 pm": the last such hour before the end
                val end = to.h * 60 + to.m
                val m = listOf(c.h % 12 + 12, c.h % 12).map { it * 60 + c.m }.firstOrNull { it < end }
                choices(if (m == null) c else Clock(c.j, m / 60, c.m, true), g.part)
            } else {
                choices(c, g.part)
            }
        } ?: g.part?.let { Choice(listOf(Words.daypartDefaults.getValue(it)), guess = true, soft = true) }
        val named = g.date
        if (repeats) {
            var d = onRule(named ?: today)
            if (opt == null) return Settled(d.toString(), false)
            var min = if (d == today) opt.list.firstOrNull { it > nowMin } else opt.list.first()
            if (min == null && named != null) min = opt.list.last()
            if (min == null) {
                d = onRule(today.plusDays(1))
                min = opt.list.first()
            }
            return Settled(atMinute(d, min), opt.guess)
        }
        if (opt == null) return Settled(named!!.toString(), false)
        val d = named ?: base?.date
        if (d != null) {
            val baseAfter = base?.after ?: -1
            val after = if (d == today) maxOf(nowMin, baseAfter) else if (named != null) -1 else baseAfter
            val min = opt.list.firstOrNull { it > after } ?: opt.list.last()
            if (opt.soft && d == today && min <= nowMin) return Settled(d.toString(), false)
            return Settled(atMinute(d, min), opt.guess)
        }
        opt.list.firstOrNull { it > nowMin }?.let { return Settled(atMinute(today, it), opt.guess) }
        if (opt.soft && (g.part == "evening" || g.part == "night")) return Settled(today.toString(), false)
        return Settled(atMinute(today.plusDays(1), opt.list.first()), opt.guess)
    }

    var s: Settled? = null
    var d: Settled? = null
    val startGroup = s0
    val dueGroup = d0
    if (startGroup != null) s = settle(startGroup, carry, repeat != null)
    else if (repeat != null && dueGroup == null) s = Settled(onRule(today).toString(), false)
    if (dueGroup != null) {
        val bare = dueGroup.date == null && dueGroup.ahead == null
        val begun = s
        if (bare && begun != null) {
            d = settle(dueGroup, Carry(begun.date, begun.minute), false)
            if (begun.minute == null) s = null // "tomorrow by 6pm" is one deadline
        } else {
            d = settle(dueGroup, carry, repeat != null && begun == null)
        }
    }
    val to = startGroup?.clock?.to
    val from = s?.minute
    if (to != null && from != null) {
        val end = (if (to.exact) listOf(to.h) else listOf(to.h % 12, to.h % 12 + 12)).map { it * 60 + to.m }.firstOrNull { it > from }
        if (end != null && duration == null) duration = end - from
    }

    val spans = ArrayList<Span>()
    val gone = BooleanArray(tk.size)
    fun take(kind: String, i: Int, j: Int, guess: Boolean) {
        val a = tk[i].s
        val b = tk[j - 1].e
        spans += Span(kind, a, b, text.substring(a, b), guess)
        for (k in i until j) gone[k] = true
    }
    fun timed(p: Group, r: Settled?) = r?.guess == true && (p.clock != null || p.part != null)
    startGroup?.parts?.forEach { take(if (s != null) "start" else "deadline", it.i, it.j, timed(it, s)) }
    dueGroup?.parts?.forEach { take("deadline", it.i, it.j, timed(it, d)) }
    for (x in items) when (x.kind) {
        Kind.When -> Unit
        Kind.Repeat -> take("repeat", x.i, x.j, x.part != null && (s ?: d)?.guess == true)
        Kind.Prio -> take("prio", x.i, x.j, false)
        Kind.List -> take("list", x.i, x.j, false)
        Kind.Duration -> take("duration", x.i, x.j, false)
    }
    spans.sortBy { it.start }

    val kept = tk.filterIndexed { k, _ -> !gone[k] }
    val rest = buildString {
        kept.forEachIndexed { k, t ->
            if (k > 0 && kept[k - 1].b < t.a) append(' ')
            append(text, t.a, t.b)
        }
    }
    val clean = rest.replace(EDGE_START, "").replace(EDGE_END, "").replace(LAST_STOP, "$1").trim()
    val anchor = (s ?: d)?.date
    return Understood(
        Parsed(
            title = if (spans.isNotEmpty() && LETTER.containsMatchIn(clean)) clean else CHUNKS.findAll(text).joinToString(" ") { it.value },
            start = s?.v,
            deadline = d?.v,
            duration = duration?.takeIf { it > 0 },
            high = items.any { it.kind == Kind.Prio },
            list = items.firstOrNull { it.kind == Kind.List }?.let { text.substring(tk[it.i].s + 1, tk[it.i].e) },
            repeat = repeat?.rule?.let { r ->
                when {
                    r.every == "week" && r.days.isEmpty() -> r.copy(days = listOf(anchor!!.dayOfWeek.value))
                    r.every == "month" && r.day == null -> r.copy(day = anchor!!.dayOfMonth)
                    else -> r
                }
            },
            spans = spans,
        ),
        dated = startGroup?.date != null || dueGroup?.date != null,
    )
}

private val EDGE_START = Regex("^[$WS,;:\\-–—]+")
private val EDGE_END = Regex("[$WS,;:\\-–—]+$")
private val LAST_STOP = Regex("(^|[^.])[.।]$")
private val CHUNKS = Regex("[^$WS]+")
internal val LETTER = Regex("[\\p{L}\\p{N}]")
