package app.grove.core

import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId

/** One moment when the phone should speak up. [reminder] is null for a snoozed alert. */
data class Alert(val taskId: String, val at: Instant, val reminder: Reminder?)

/** Nothing sounds between [from] and [to]; alerts wait until [to]. */
data class Quiet(val from: LocalTime, val to: LocalTime) {
    fun shift(at: Instant, zone: ZoneId): Instant {
        val local = at.atZone(zone)
        val t = local.toLocalTime()
        val inside = if (from <= to) t >= from && t < to else t >= from || t < to
        if (from == to || !inside) return at
        val day = if (t < to) local.toLocalDate() else local.toLocalDate().plusDays(1)
        return day.atTime(to).atZone(zone).toInstant()
    }
}

/** A date without a time is announced in the morning. */
private val MORNING: LocalTime = LocalTime.of(9, 0)

/** Every alert of every open task, soonest first. Derived from the records, so none can go stale. */
fun Snapshot.alerts(zone: ZoneId, quiet: Quiet? = null): List<Alert> = open.flatMap { t ->
    val planned = t.reminders.distinct().mapNotNull { r ->
        val anchor = (if (r.anchor == Reminder.START) t.start else t.deadline) ?: return@mapNotNull null
        val at = dateOf(anchor).atTime(timeOf(anchor) ?: MORNING).atZone(zone).toInstant()
        Alert(t.id, at.minusSeconds(r.minutes * 60L), r)
    }
    planned + listOfNotNull(instantOf(t.snooze)?.let { Alert(t.id, it, null) })
}.map { a -> if (quiet == null) a else a.copy(at = quiet.shift(a.at, zone)) }.sortedBy { it.at }
