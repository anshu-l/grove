package app.grove.core

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.temporal.ChronoUnit

// Local calendar text: "YYYY-MM-DD" or "YYYY-MM-DDTHH:MM". It follows the wall clock when you travel.

fun isWhen(s: String): Boolean = try {
    when (s.length) {
        10 -> { LocalDate.parse(s); true }
        16 -> { LocalDateTime.parse(s); true }
        else -> false
    }
} catch (_: DateTimeException) {
    false
}

fun dateOf(s: String): LocalDate = LocalDate.parse(s.substring(0, 10))
fun timeOf(s: String): LocalTime? = if (s.length > 10) LocalTime.parse(s.substring(11)) else null
fun whenText(date: LocalDate, time: LocalTime? = null): String =
    if (time == null) date.toString() else date.toString() + "T" + clock(time)

fun withDate(s: String, date: LocalDate): String = whenText(date, timeOf(s))

fun utc(now: Instant): String = now.truncatedTo(ChronoUnit.SECONDS).toString()
fun instantOf(s: String?): Instant? = try {
    s?.let(Instant::parse)
} catch (_: DateTimeException) {
    null
}

private fun clock(t: LocalTime) = "%02d:%02d".format(java.util.Locale.ROOT, t.hour, t.minute)

// Words for people.

fun timeText(t: LocalTime, h24: Boolean): String {
    if (h24) return clock(t)
    val h = if (t.hour % 12 == 0) 12 else t.hour % 12
    val half = if (t.hour < 12) "am" else "pm"
    return if (t.minute == 0) "$h $half" else "$h:%02d $half".format(java.util.Locale.ROOT, t.minute)
}

private val DAYS = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
private val MONTHS = listOf(
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December",
)

fun monthName(d: LocalDate): String = MONTHS[d.monthValue - 1]
fun dayName(d: LocalDate): String = DAYS[d.dayOfWeek.value - 1]
fun dayName(iso: Int): String = DAYS[iso - 1]

/** "Monday, 28 December" */
fun longDate(d: LocalDate): String = "${dayName(d)}, ${d.dayOfMonth} ${monthName(d)}"

/** "28 Dec", with the year when it is not this one. */
fun shortDate(d: LocalDate, today: LocalDate): String {
    val s = "${d.dayOfMonth} ${monthName(d).take(3)}"
    return if (d.year == today.year) s else "$s ${d.year}"
}

/** Today, Tomorrow, Yesterday, a weekday within the week, else a date. */
fun dayText(d: LocalDate, today: LocalDate): String = when (val days = ChronoUnit.DAYS.between(today, d)) {
    0L -> "Today"
    1L -> "Tomorrow"
    -1L -> "Yesterday"
    in 2L..6L -> dayName(d)
    else -> shortDate(d, today)
}

/** "Today, 6 pm" */
fun whenWords(s: String, today: LocalDate, h24: Boolean): String =
    dayText(dateOf(s), today) + (timeOf(s)?.let { ", " + timeText(it, h24) } ?: "")

/** "30 min", "1 h", "1 h 30 min" */
fun minutesText(m: Int): String = when {
    m < 60 -> "$m min"
    m % 60 == 0 -> "${m / 60} h"
    else -> "${m / 60} h ${m % 60} min"
}

/** "10 min before start", "At the deadline" */
fun reminderText(r: Reminder): String {
    val anchor = if (r.anchor == Reminder.START) "start" else "deadline"
    if (r.minutes == 0) return "At the $anchor"
    val amount = if (r.minutes % 1440 == 0) (r.minutes / 1440).let { if (it == 1) "1 day" else "$it days" }
    else minutesText(r.minutes)
    return "$amount before $anchor"
}
