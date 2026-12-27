package app.grove.core

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/** [every] is "day", "weekday", "week" or "month"; [days] are 1..7 with Monday 1; [day] is the day of the month. */
data class Repeat(val every: String, val n: Int = 1, val days: List<Int> = emptyList(), val day: Int? = null) {

    fun toJson(): JsonObject = JsonObject(buildMap {
        put("every", JsonPrimitive(every))
        put("n", JsonPrimitive(n))
        if (days.isNotEmpty()) put("days", JsonArray(days.map(::JsonPrimitive)))
        if (day != null) put("day", JsonPrimitive(day))
    })

    /** The first date the rule gives after [anchor] that is not before [today]. */
    fun next(anchor: LocalDate, today: LocalDate): LocalDate {
        fun ok(d: LocalDate) = d > anchor && d >= today
        val behind = ChronoUnit.DAYS.between(anchor, today).coerceAtLeast(0)
        return when (every) {
            "weekday" -> generateSequence(maxOf(anchor.plusDays(1), today)) { it.plusDays(1) }
                .first { it.dayOfWeek <= DayOfWeek.FRIDAY }
            "week" -> {
                val wanted = days.ifEmpty { listOf(anchor.dayOfWeek.value) }
                val monday = anchor.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
                val skip = ChronoUnit.DAYS.between(monday, today).coerceAtLeast(0) / (7L * n)
                generateSequence(skip) { it + 1 }
                    .flatMap { w -> wanted.asSequence().map { monday.plusDays(w * 7 * n + it - 1) } }.first(::ok)
            }
            "month" -> {
                val dom = day ?: anchor.dayOfMonth
                val from = YearMonth.from(anchor)
                val skip = ChronoUnit.MONTHS.between(from, YearMonth.from(today)).coerceAtLeast(0) / n
                generateSequence(skip) { it + 1 }.map { k ->
                    val m = from.plusMonths(k * n)
                    m.atDay(minOf(dom, m.lengthOfMonth()))
                }.first(::ok)
            }
            else -> anchor.plusDays(((behind + n - 1) / n).coerceAtLeast(1) * n)
        }
    }

    companion object {
        fun fromJson(e: JsonElement): Repeat? {
            val o = e as? JsonObject ?: return null
            val every = (o["every"] as? JsonPrimitive)?.contentOrNull ?: return null
            if (every !in setOf("day", "weekday", "week", "month")) return null
            return Repeat(
                every,
                ((o["n"] as? JsonPrimitive)?.intOrNull ?: 1).coerceAtLeast(1),
                (o["days"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.intOrNull }
                    .filter { it in 1..7 }.distinct().sorted(),
                (o["day"] as? JsonPrimitive)?.intOrNull?.takeIf { it in 1..31 },
            )
        }
    }
}

/** "Every day", "Every week on Monday and Thursday", "Every month on the 31st" */
fun repeatText(r: Repeat?): String {
    if (r == null) return "Never"
    val base = when (r.every) {
        "weekday" -> "Weekdays"
        else -> if (r.n == 1) "Every ${r.every}" else "Every ${r.n} ${r.every}s"
    }
    return when {
        r.every == "week" && r.days.isNotEmpty() ->
            base + " on " + if (r.days.size == 1) dayName(r.days[0]) else r.days.joinToString { dayName(it).take(3) }
        r.every == "month" && r.day != null -> "$base on the ${ordinal(r.day)}"
        else -> base
    }
}

private fun ordinal(n: Int): String = "$n" + when {
    n % 100 in 11..13 -> "th"
    n % 10 == 1 -> "st"
    n % 10 == 2 -> "nd"
    n % 10 == 3 -> "rd"
    else -> "th"
}
