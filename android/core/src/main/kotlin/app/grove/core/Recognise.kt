package app.grove.core

import java.time.LocalDate
import java.time.YearMonth
import kotlin.math.roundToInt

// A port of core/src/parse.js, function by function. The rules are written out in core/fixtures/README.md.
// Regular expressions say [0-9] because \d means more on Android than on the JVM.

/** [a]..[b] is the chunk, [s]..[e] the word without outer punctuation, [w] the folded word or null if ignored. */
internal class Token(val a: Int, val b: Int, val s: Int, val e: Int, var w: String?, val tail: String)

private const val OPENERS = "(\"'[{“‘"
private const val CLOSERS = ".,;:!?)\"'’”]}।…"
internal const val WS = "\\s\\u00a0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000\\ufeff"
private val CHUNK = Regex("[^$WS]+")
private val TIMES = Regex(
    "([(\"']*[0-9]{1,2}(?:[:.][0-9]{2})?(?:am|pm)?)([-–])([0-9]{1,2}(?:[:.][0-9]{2})?(?:am|pm)?[.,;:!?)\"']*)",
    RegexOption.IGNORE_CASE,
)

internal fun fold(s: String): String = buildString(s.length) {
    for (c in s.lowercase()) when (c) {
        in '\u0966'..'\u096f' -> append('0' + (c - '\u0966'))
        in '\u0958'..'\u095f' -> append("कखगजडढफय"[c - '\u0958'])
        '\u093c' -> Unit
        '\u0901' -> append('\u0902')
        '’' -> append('\'')
        else -> append(c)
    }
}

internal fun tokenize(text: String): List<Token> = CHUNK.findAll(text).flatMap { m ->
    val at = m.range.first
    val r = TIMES.matchEntire(m.value) ?: return@flatMap sequenceOf(m.value to at)
    // "3-4pm" is three words: 3, -, 4pm
    val (x, dash, y) = r.destructured
    sequenceOf(x to at, dash to at + x.length, y to at + x.length + 1)
}.map { (raw, a) ->
    val b = a + raw.length
    if (raw.all { it == '!' }) return@map Token(a, b, a, b, "!", "")
    var s = 0
    var e = raw.length
    while (s < e && raw[s] in OPENERS) s++
    while (e > s && raw[e - 1] in CLOSERS) e--
    Token(a, b, a + s, a + e, fold(raw.substring(s, e)), raw.substring(e))
}.toList()

internal class Clock(val j: Int, val h: Int, val m: Int, val exact: Boolean, val to: Clock? = null)

internal enum class Kind { Prio, List, Repeat, When, Duration }

/** One detail, covering the tokens [i] until [j]. */
internal class Item(
    val kind: Kind,
    val i: Int,
    val j: Int,
    val date: LocalDate? = null,
    val clock: Clock? = null,
    val part: String? = null,
    val ahead: Int? = null,
    val role: String? = null,
    val prefixed: Boolean = false,
    val suffixed: Boolean = false,
    val min: Int? = null,
    val rule: Repeat? = null,
)

internal fun recognise(tk: List<Token>, today: LocalDate): List<Item> = Recogniser(tk, today).run()

private class Recogniser(private val tk: List<Token>, private val today: LocalDate) {
    private val n = tk.size
    private fun w(i: Int): String? = tk.getOrNull(i)?.w
    private fun <T> Map<String, T>.at(i: Int): T? = w(i)?.let { this[it] }
    private infix fun Set<String>.has(i: Int): Boolean = w(i)?.let { it in this } == true
    private fun match(r: Regex, i: Int): List<String>? = w(i)?.let(r::matchEntire)?.groupValues

    private fun int(i: Int, hindi: Boolean = false): Int? {
        val x = w(i) ?: return null
        if (DIGITS.matches(x)) return x.toInt()
        return Words.numbers[x] ?: if (hindi) Words.hindiNumbers[x] else null
    }

    // Lengths of time

    private class Length(val j: Int, val min: Int)

    private fun length(j: Int, min: Double): Length? = min.roundToInt().takeIf { it in 1..1440 }?.let { Length(j, it) }

    private fun length(i: Int): Length? {
        val unit: String?
        val min: Double
        val j: Int
        val joined = match(LENGTH, i)
        val both = match(H_M, i)
        if (joined != null) {
            unit = Words.units[joined[2]]
            min = joined[1].toDouble() * if (unit == "hour") 60 else 1
            j = i + 1
        } else if (both != null) {
            return length(i + 1, both[1].toDouble() * 60 + both[2].toInt())
        } else if (w(i) == "half") {
            val k = if (w(i + 1) == "an") i + 2 else i + 1
            return if (Words.units.at(k) == "hour") length(k + 1, 30.0) else null
        } else {
            unit = Words.units.at(i + 1)
            if (unit != "min" && unit != "hour") return null
            val x = w(i) ?: return null
            if (w(i + 1)!!.length == 1 && (x.isEmpty() || x[0] !in '0'..'9')) return null
            val hour = unit == "hour"
            val q = when {
                QUANTITY.matches(x) -> x.toDouble()
                x == "a" || x == "an" -> 1.0
                hour && x in Words.half -> 0.5
                hour && x in Words.oneAndHalf -> 1.5
                hour && x in Words.twoAndHalf -> 2.5
                else -> int(i, true)?.toDouble() ?: return null
            }
            min = q * if (hour) 60 else 1
            j = i + 2
        }
        if (unit == "hour" && min % 60 == 0.0) { // "1 hour 30 min", "1h 30m"
            val a = match(MINUTES, j)
            if (a != null && a[1].toInt() < 60) return length(j + 1, min + a[1].toInt())
            val x = w(j)
            if (x != null && DIGITS.matches(x) && Words.units.at(j + 1) == "min" && x.toInt() < 60) return length(j + 2, min + x.toInt())
        }
        return length(j, min)
    }

    // "in 3 days", "3 din baad", "in 2 hours"

    private class Relative(val j: Int, val date: LocalDate?, val ahead: Int?)

    private fun relative(i: Int): Relative? {
        val lead = w(i) == "in" || w(i) == "after"
        val k = if (lead) i + 1 else i
        length(k)?.let { len ->
            if (lead) return Relative(len.j, null, len.min)
            return if (Words.later has len.j) Relative(len.j + 1, null, len.min) else null
        }
        val q = (if (w(k) == "a" || w(k) == "an") 1 else int(k, true))?.takeIf { it > 0 } ?: return null
        val unit = Words.units.at(k + 1) ?: return null
        var j = k + 2
        if (!lead) {
            if (!(Words.later has j)) return null
            j++
        }
        return when (unit) {
            "day" -> Relative(j, today.plusDays(q.toLong()), null)
            "week" -> Relative(j, today.plusWeeks(q.toLong()), null)
            "month" -> Relative(j, today.plusMonths(q.toLong()), null)
            else -> null
        }
    }

    // Dates

    private class Day(val j: Int, val date: LocalDate)

    private fun real(y: Int, m: Int, d: Int): LocalDate? =
        if (m in 1..12 && d >= 1 && d <= YearMonth.of(y, m).lengthOfMonth()) LocalDate.of(y, m, d) else null

    private fun dayMonth(d: Int, m: Int, y: Int?): LocalDate? {
        if (y != null) return real(if (y < 100) 2000 + y else y, m, d)
        return (0 until 9).firstNotNullOfOrNull { k -> real(today.year + k, m, d)?.takeIf { it >= today } }
    }

    private fun nextDayOfMonth(day: Int): LocalDate? {
        if (day !in 1..31) return null
        return generateSequence(YearMonth.from(today)) { it.plusMonths(1) }
            .firstNotNullOf { m -> real(m.year, m.monthValue, day)?.takeIf { it >= today } }
    }

    private fun ordinal(i: Int): Int? = match(ORDINAL, i)?.get(1)?.toInt()
    private fun plainDay(i: Int): Int? = ordinal(i) ?: w(i)?.takeIf(DIGITS::matches)?.toInt()
    private fun year(i: Int): Int? = w(i)?.takeIf(YEAR::matches)?.toInt()
    private fun comingWeekday(d: Int): LocalDate =
        today.plusDays(((d - today.dayOfWeek.value + 7) % 7).let { if (it == 0) 7 else it }.toLong())

    private fun date(i: Int, lead: Boolean, before: Boolean): Day? {
        val x = w(i)?.takeIf { it.isNotEmpty() } ?: return null
        if (x == "day" && w(i + 1) == "after") {
            if (w(i + 2) == "tomorrow") return Day(i + 3, today.plusDays(2))
            return if (i + 2 >= n || whenAhead(i + 2)) Day(i + 2, today.plusDays(2)) else null
        }
        Words.relativeDays[x]?.let { return Day(i + 1, today.plusDays(it.toLong())) }
        val following = Words.weekdays.at(i + 1)
        if (x in Words.nextWords && following != null) {
            return Day(i + 2, today.plusDays(7L - today.dayOfWeek.value + following))
        }
        if (x in Words.thisWords && following != null) return Day(i + 2, comingWeekday(following))
        val weekday = Words.weekdays[x]
        if (weekday != null && !(x in Words.riskyWeekdays && !lead && !before && !whenAhead(i + 1))) {
            return Day(i + 1, comingWeekday(weekday))
        }
        match(ISO, i)?.let { m -> return real(m[1].toInt(), m[2].toInt(), m[3].toInt())?.let { Day(i + 1, it) } }
        match(SLASHED, i)?.let { m ->
            if (!lead && x in FRACTIONS) return null
            return dayMonth(m[1].toInt(), m[2].toInt(), m[3].toIntOrNull())?.let { Day(i + 1, it) }
        }
        val day = plainDay(i)
        if (day != null) {
            val k = if (w(i + 1) == "of") i + 2 else i + 1
            Words.months.at(k)?.let { month ->
                val y = year(k + 1)
                return dayMonth(day, month, y)?.let { Day(k + 1 + if (y != null) 1 else 0, it) }
            }
            if (Words.tarikh has i + 1) return nextDayOfMonth(day)?.let { Day(i + 2, it) }
            if (lead && ordinal(i) != null && !(Words.notHourNext has i + 1)) return nextDayOfMonth(day)?.let { Day(i + 1, it) }
            return null
        }
        val month = Words.months[x]
        val dayAfter = plainDay(i + 1)
        if (month != null && dayAfter != null) {
            val y = year(i + 2)
            return dayMonth(dayAfter, month, y)?.let { Day(i + 2 + if (y != null) 1 else 0, it) }
        }
        return null
    }

    // Clock times. [lead]: 2 after at/by/@/due/deadline, 1 after other prefixes, 0 none.

    private fun time(j: Int, h: Int, m: Int, exact: Boolean): Clock? {
        if (m > 59) return null
        val ap = Words.ampm.at(j)
        if (!exact && ap != null && h in 1..12) return Clock(j + 1, h % 12 + if (ap == "pm") 12 else 0, m, true)
        if (h > 23) return null
        return Clock(j, h, m, exact || h == 0 || h > 12)
    }

    private fun clock(i: Int, lead: Int, before: Boolean): Clock? {
        val x = w(i)?.takeIf { it.isNotEmpty() } ?: return null
        match(AM_PM, i)?.let { m ->
            val h = m[1].toInt()
            return if (h in 1..12) time(i + 1, h % 12 + if (m[3][0] == 'p') 12 else 0, m[2].toIntOrNull() ?: 0, true) else null
        }
        if (x == "noon" || x == "midnight") {
            if (lead == 0 && !before && i + 1 < n && date(i + 1, lead = false, before = false) == null) return null
            return if (x == "noon") Clock(i + 1, 12, 0, true) else Clock(i + 1, 23, 59, true)
        }
        if ((x == "half" || x == "quarter") && (w(i + 1) == "past" || (x == "quarter" && w(i + 1) == "to"))) {
            val h = int(i + 2)?.takeIf { it in 1..12 } ?: return null
            val back = w(i + 1) == "to"
            return time(i + 3, if (back) hourBefore(h) else h, if (x == "half") 30 else if (back) 45 else 15, false)
        }
        // Hindi: 6 baje, saade 6 baje, dedh baje
        if (x in Words.oneAndHalf && Words.baje has i + 1) return time(i + 2, 1, 30, false)
        if (x in Words.twoAndHalf && Words.baje has i + 1) return time(i + 2, 2, 30, false)
        val plus = if (x in Words.plusHalf) 30 else if (x in Words.plusQuarter) 15 else if (x in Words.minusQuarter) -15 else 0
        if (plus != 0) {
            val h = int(i + 1, true)
            if (h == null || h !in 1..12 || !(Words.baje has i + 2)) return null
            return if (plus > 0) time(i + 3, h, plus, false) else time(i + 3, hourBefore(h), 45, false)
        }
        match(COLON, i)?.let { m ->
            val tail = if (Words.baje has i + 1) 2 else 1
            if (m[2] == "." && tail == 1 && lead == 0 && Words.ampm.at(i + 1) == null) return null
            return time(i + tail, m[1].toInt(), m[3].toInt(), m[1].length == 2 && m[1][0] == '0')
        }
        val any = int(i, true)
        if (any != null && (Words.baje has i + 1 || w(i + 1) == "o'clock")) return time(i + 2, any, 0, false)
        val h = int(i) ?: return null
        if (Words.ampm.at(i + 1) != null) return if (h in 1..12) time(i + 1, h, 0, false) else null
        val minutes = Words.minuteWords.at(i + 1)
        if (minutes != null && (lead > 0 || Words.ampm.at(i + 2) != null)) return time(i + 2, h, minutes, false)
        if (lead == 0 || h !in 1..23 || Words.notHourNext has i + 1 || Words.units.at(i + 1) != null) return null
        if (lead == 1 && i + 1 < n && tk[i].tail.isEmpty() && !whenAhead(i + 1)) return null
        return time(i + 1, h, 0, false)
    }

    private fun hourBefore(h: Int) = if (h == 1) 12 else h - 1

    /** "3 to 4 pm", "3-4pm", "5 se 6 baje": one of the two ends must be a clear time. */
    private fun range(i: Int): Clock? {
        val clear = clock(i, 0, false)
        val a = clear ?: int(i, true)?.takeIf { it in 1..12 }?.let { Clock(i + 1, it, 0, false) } ?: return null
        if (w(a.j) !in RANGE && !(Words.se has a.j)) return null
        var b = clock(a.j + 1, 0, false)
        if (b == null && clear != null) {
            val h = int(a.j + 1)
            if (h != null && h in 1..12 && Words.units.at(a.j + 2) == null && !(Words.notHourNext has a.j + 2)) b = Clock(a.j + 2, h, 0, false)
        }
        return if (b == null) null else Clock(b.j, a.h, a.m, a.exact, b)
    }

    private fun whenAhead(i: Int): Boolean {
        if (i >= n) return false
        if (w(i) == "at" || w(i) == "@") return clock(i + 1, 2, false) != null
        return Words.dayparts.at(i) != null || w(i) == "tonight" || clock(i, 0, false) != null || Words.deadlineSuffix has i ||
            (!(Words.riskyWeekdays has i) && date(i, lead = false, before = false) != null)
    }

    // One date, time or part of the day, with the words around it

    private class Hit(val j: Int, val date: LocalDate? = null, val clock: Clock? = null, val part: String? = null, val ahead: Int? = null)

    private fun whenAt(i: Int, prev: Item?): Item? {
        val before = prev != null && prev.j == i
        var k = i
        var role: String? = null
        var lead = 0
        var any = false
        if (Words.deadlinePrefix has k || Words.startPrefix has k) {
            val word = w(k)
            role = if (Words.deadlinePrefix has k) DEADLINE else if (word == "from" || word == "starting") START else null
            lead = if (Words.openHourPrefix has k) 2 else if (word == "on" || word == "for") 0 else 1
            any = true
            k++
            while (Words.afterPrefix has k) {
                if (Words.openHourPrefix has k) lead = 2
                k++
            }
        } else if (w(k) == "the" && w(k + 1) == "day" && w(k + 2) == "after") {
            k++
        }
        val hit = relative(if (w(i) == "after") i else k)?.let { Hit(it.j, date = it.date, ahead = it.ahead) }
            ?: range(k)?.let { Hit(it.j, clock = it) }
            ?: date(k, any, before && prev?.clock != null)?.let { Hit(it.j, date = it.date) }
            ?: clock(k, lead, before)?.let { Hit(it.j, clock = it) }
            ?: (if (w(k) == "tonight") Hit(k + 1, date = today, part = "night") else null)
            ?: daypart(k, any, before)
            ?: return null
        var j = hit.j
        val prefixed = role != null
        val plain = role
        if (Words.deadlineSuffix has j) {
            role = DEADLINE
            j++
        } else if (Words.se has j) {
            j++
            if (Words.before has j) {
                role = DEADLINE
                j++
            }
        } else if (Words.ke has j && Words.liye has j + 1) {
            j += 2
        } else if (Words.particles has j) {
            j++
            if (Words.deadlineSuffix has j) {
                role = DEADLINE
                j++
            }
        }
        if (hit.clock?.to != null) role = plain // "6 se 8 baje tak" is a range, not a deadline
        return Item(Kind.When, i, j, hit.date, hit.clock, hit.part, hit.ahead, role, prefixed, suffixed = role != plain)
    }

    private fun daypart(k: Int, any: Boolean, before: Boolean): Hit? {
        if (w(k) == "this") Words.dayparts.at(k + 1)?.let { return Hit(k + 2, date = today, part = it) }
        if (w(k) == "in" && w(k + 1) == "the") Words.dayparts.at(k + 2)?.let { return Hit(k + 3, part = it) }
        val part = Words.dayparts.at(k) ?: return null
        var a = k + 1
        val particle = Words.particles has a && w(a) !in POSSESSIVE
        if (particle) a++
        val follows = (if (w(a) == "at" || w(a) == "@") clock(a + 1, 2, true) else clock(a, 0, true)) != null
        return if (any || before || particle || follows || Words.deadlineSuffix has a) Hit(k + 1, part = part) else null
    }

    // Repeats

    private class Rule(val j: Int, val rule: Repeat, val part: String? = null)

    /** "mon, wed and fri" */
    private fun days(i: Int): Pair<Int, List<Int>>? {
        val list = sortedSetOf<Int>()
        var j = i
        while (true) {
            list += Words.weekdays.at(j) ?: break
            j++
            if (Words.weekdays.at(j) != null) continue
            if (Words.and has j && Words.weekdays.at(j + 1) != null) j++
        }
        return if (list.isEmpty()) null else j to list.toList()
    }

    /** "every month on 1", "weekly on monday" */
    private fun onTail(hit: Rule): Rule {
        var j = hit.j
        if (w(j) == "on") {
            j++
            if (w(j) == "the") j++
        }
        if (hit.rule.every == "month") {
            val day = plainDay(j)
            val tarikh = Words.tarikh has j + 1
            if (day != null && day in 1..31 && (j > hit.j || tarikh)) return Rule(j + if (tarikh) 2 else 1, hit.rule.copy(day = day))
        }
        if (hit.rule.every == "week" && j > hit.j) days(j)?.let { (end, days) -> return Rule(end, hit.rule.copy(days = days)) }
        return hit
    }

    private fun repeatAt(i: Int): Rule? {
        var hit: Rule? = null
        if (Words.dailyWords has i) {
            hit = Rule(i + 1, Repeat("day"))
        } else if (w(i) == "on" && w(i + 1) == "weekdays") {
            hit = Rule(i + 2, Repeat("weekday"))
        } else if (Words.every has i) {
            var k = i + 1
            var q = 1
            val number = int(k, true)
            if (w(k) == "other") {
                q = 2
                k++
            } else if (number != null && number > 0 && Words.units.at(k + 1) != null) {
                q = number
                k++
            }
            val unit = Words.units.at(k)
            val list = days(k)
            val part = Words.dayparts.at(k)
            hit = when {
                unit == "day" || unit == "week" || unit == "month" -> onTail(Rule(k + 1, Repeat(unit, q)))
                Words.dailyWords has k -> Rule(k + 1, Repeat("day"))
                w(k) == "weekday" || w(k) == "weekdays" -> Rule(k + 1, Repeat("weekday"))
                list != null -> Rule(list.first, Repeat("week", q, list.second))
                q == 1 && part != null -> Rule(k + 1, Repeat("day"), part)
                else -> null
            }
        }
        return if (hit != null && Words.particles has hit.j) Rule(hit.j + 1, hit.rule, hit.part) else hit
    }

    private val items = ArrayList<Item>()
    private val used = BooleanArray(n)

    private fun add(item: Item) {
        items += item
        for (k in item.i until item.j) used[k] = true
    }

    private fun none(kind: Kind) = items.none { it.kind == kind }

    /** First pass, left to right. */
    private fun first(i: Int, x: String, prev: Item?): Item? {
        if (x == "!") return Item(Kind.Prio, i, i + 1)
        if (x[0] == '#' && x.length > 1 && x.drop(1).any { it !in '0'..'9' } && none(Kind.List)) return Item(Kind.List, i, i + 1)
        if (none(Kind.Repeat)) repeatAt(i)?.let { return Item(Kind.Repeat, i, it.j, part = it.part, rule = it.rule) }
        whenAt(i, prev)?.let { return it }
        if (none(Kind.Duration) && !(Words.every has i - 1)) {
            val len = length(if (x == "for") i + 1 else i)
            if (len != null && w(len.j) !in NOT_LENGTH && !(Words.before has len.j)) {
                val j = if (Words.ke has len.j && Words.liye has len.j + 1) len.j + 2 else if (Words.deadlineSuffix has len.j) len.j + 1 else len.j
                return Item(Kind.Duration, i, j, min = len.min)
            }
        }
        val next = w(i + 1)
        return if (next != null && (x to next) in Words.priorityPhrases) Item(Kind.Prio, i, i + 2) else null
    }

    private fun free(from: Int, to: Int): Boolean = (from until to).none { !used[it] && w(it) != "" }

    /** Second pass: words that only count in the right place. */
    private fun second(i: Int, x: String): Item? {
        var j = i + 1
        val touching = (i > 0 && used[i - 1]) || (j < n && used[j])
        val quiet = Words.quietRepeats[x]
        if (quiet != null && none(Kind.Repeat)) {
            val hit = onTail(Rule(j, quiet))
            return if (free(hit.j, n) || touching || hit.j > j) Item(Kind.Repeat, i, hit.j, rule = hit.rule) else null
        }
        val negated = Words.not has i - 1
        if (x in Words.priority && !negated) {
            if (Words.hai has j && free(j + 1, n)) j++
            return if (free(0, i) || free(j, n) || touching) Item(Kind.Prio, i, j) else null
        }
        if (x == "high" && !negated && (free(j, n) || (j < n && used[j]) || (tk[i].tail.isNotEmpty() && free(0, i)))) return Item(Kind.Prio, i, j)
        return null
    }

    fun run(): List<Item> {
        var prev: Item? = null
        var i = 0
        while (i < n) {
            val item = w(i)?.takeIf { it.isNotEmpty() }?.let { first(i, it, prev) }
            if (item != null) add(item)
            prev = item?.takeIf { it.kind == Kind.When || it.kind == Kind.Repeat }
            i = item?.j ?: (i + 1)
        }
        do {
            var again = false
            for (k in 0 until n) {
                val x = w(k)
                if (used[k] || x.isNullOrEmpty()) continue
                second(k, x)?.let {
                    add(it)
                    again = true
                }
            }
        } while (again)
        return items.sortedBy { it.i }
    }

    companion object {
        const val START = "start"
        const val DEADLINE = "deadline"
        val DIGITS = Regex("[0-9]{1,2}")
        val QUANTITY = Regex("[0-9]{1,3}(\\.[0-9]{1,2})?")
        val LENGTH = Regex("([0-9]{1,3}(?:\\.[0-9]{1,2})?)(m|min|mins|minute|minutes|h|hr|hrs|hour|hours)")
        val H_M = Regex("([0-9]{1,2})h([0-9]{1,2})m?")
        val MINUTES = Regex("([0-9]{1,2})(m|min|mins|minutes)")
        val ORDINAL = Regex("([0-9]{1,2})(st|nd|rd|th)")
        val YEAR = Regex("20[0-9][0-9]")
        val ISO = Regex("(20[0-9][0-9])-([0-9]{2})-([0-9]{2})")
        val SLASHED = Regex("([0-9]{1,2})/([0-9]{1,2})(?:/([0-9]{2}|20[0-9][0-9]))?")
        val AM_PM = Regex("([0-9]{1,2})(?:[:.]([0-9]{2}))?(am|pm|a\\.m|p\\.m)")
        val COLON = Regex("([0-9]{1,2})([:.])([0-9]{2})")
        val FRACTIONS = setOf("1/2", "1/3", "2/3", "1/4", "3/4", "24/7")
        val RANGE = setOf("to", "-", "–")
        val POSSESSIVE = setOf("ka", "ke", "ki", "का", "के", "की")
        val NOT_LENGTH = setOf("before", "early", "late")
    }
}
