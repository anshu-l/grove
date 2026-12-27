package app.grove.alerts

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import app.grove.MainActivity
import app.grove.R
import app.grove.core.Alert
import app.grove.core.Hlc
import app.grove.core.Record
import app.grove.core.Snapshot
import app.grove.core.alerts
import app.grove.core.deadline
import app.grove.core.done
import app.grove.core.nextRefresh
import app.grove.core.reminderText
import app.grove.core.start
import app.grove.core.title
import app.grove.core.whenWords
import app.grove.data.Repo
import app.grove.data.Settings
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Only the soonest alert has an alarm. Whenever anything changes, or the alarm goes off, everything is
 * worked out from the tasks again, so an alert for a finished or moved task cannot be left behind.
 */
class Alerts(private val ctx: Context, private val repo: Repo, private val settings: Settings) {
    private val alarms = ctx.getSystemService(AlarmManager::class.java)
    private val notices = ctx.getSystemService(NotificationManager::class.java)
    private val mutex = Mutex()

    init {
        notices.createNotificationChannels(
            listOf(
                NotificationChannel(REMINDERS, ctx.getString(R.string.channel_reminders), NotificationManager.IMPORTANCE_HIGH),
                NotificationChannel(TIMER, ctx.getString(R.string.channel_timer), NotificationManager.IMPORTANCE_DEFAULT),
            ),
        )
    }

    /** Both the app and its reminder channel can be switched off in the system settings. */
    val canNotify: Boolean
        get() = notices.areNotificationsEnabled() &&
            notices.getNotificationChannel(REMINDERS)?.importance != NotificationManager.IMPORTANCE_NONE

    /** From Android 14 people have to allow this themselves; without it alerts can be a few minutes late. */
    val canBeExact: Boolean get() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    suspend fun refresh() = mutex.withLock {
        val snap = repo.load()
        val now = System.currentTimeMillis()
        removeStale(snap)

        val all = snap.alerts(ZoneId.systemDefault(), settings.now.quiet)
        // After a restart, still show what was missed, but not from days ago.
        // The last minute is looked at again each time: a change saved just now must not swallow an alert that is due now.
        val upTo = settings.now.alertedUpTo
        val from = minOf(maxOf(upTo, now - MISSED_MS), now - GRACE_MS)
        val told = settings.now.announced
        val due = all.filter { it.at.toEpochMilli() in (from + 1)..now && key(it) !in told }
        for ((id, alerts) in due.groupBy { it.taskId }) {
            val task = snap.task(id) ?: continue
            if (alerts.last().at.toEpochMilli() >= writtenAt(task) - GRACE_MS) show(task, alerts.last())
        }

        val timer = settings.now.timer
        val timerEnd = timer?.endsAt()
        if (timerEnd != null && timerEnd in (minOf(upTo, now) + 1)..now) snap.task(timer.taskId)?.let { showTimer(it) }
        val recent = (told + due.map(::key)).filterTo(HashSet()) { it.substringAfterLast('|').toLong() > now - 2 * GRACE_MS }
        settings.update { it.copy(alertedUpTo = now, announced = recent) }

        val next = listOfNotNull(all.firstOrNull { it.at.toEpochMilli() > now }?.at?.toEpochMilli(), timerEnd?.takeIf { it > now }).minOrNull()
        setAlarm(next)
        // Not worth waking the phone for: the widget is only read with the screen on.
        val refresh = snap.nextRefresh(LocalDateTime.now()).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        alarms.set(AlarmManager.RTC, refresh, broadcast(ActionReceiver.REFRESH))
    }

    fun cancel(taskId: String) = notices.cancel(taskId, REMINDER_ID)

    // SCHEDULE_EXACT_ALARM can be withdrawn at any time, even between the check and the call.
    @SuppressLint("MissingPermission")
    private fun setAlarm(at: Long?) {
        val intent = broadcast(ActionReceiver.ALARM)
        if (at == null) return alarms.cancel(intent)
        try {
            if (canBeExact) return alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
        } catch (_: SecurityException) {
            // Fall through to the alarm that needs no permission.
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
    }

    /** A reminder that was already in the past when it was written is not news. */
    private fun writtenAt(t: Record): Long = TIMING.mapNotNull { t.f[it]?.t }.filter(Hlc::isValid).maxOfOrNull(Hlc::millis) ?: 0

    private fun key(a: Alert) = "${a.taskId}|${a.at.toEpochMilli()}"

    private fun timing(t: Record) = TIMING.joinToString("|") { t[it].toString() }

    private fun removeStale(snap: Snapshot) {
        for (n in notices.activeNotifications) {
            if (n.id != REMINDER_ID || n.tag == null) continue
            val task = snap.task(n.tag)
            if (task == null || task.done != null || timing(task) != n.notification.extras.getString(KEY)) cancel(n.tag)
        }
    }

    private fun show(task: Record, alert: Alert) {
        val h24 = DateFormat.is24HourFormat(ctx)
        val today = LocalDate.now()
        val about = listOfNotNull(
            alert.reminder?.let(::reminderText) ?: "Snoozed reminder",
            task.start?.let { "Starts " + whenWords(it, today, h24).lowercaseFirst() },
            task.deadline?.let { "Due " + whenWords(it, today, h24).lowercaseFirst() },
        ).joinToString(". ")
        val n = Notification.Builder(ctx, REMINDERS)
            .setSmallIcon(R.drawable.ic_notify)
            .setColor(ctx.getColor(R.color.accent))
            .setContentTitle(task.title)
            .setContentText(about)
            .setStyle(Notification.BigTextStyle().bigText(about))
            .setCategory(Notification.CATEGORY_REMINDER)
            .setWhen(alert.at.toEpochMilli())
            .setShowWhen(true)
            .setAutoCancel(true)
            .setContentIntent(open(task.id))
            .addAction(Notification.Action.Builder(null, "Done", broadcast(ActionReceiver.DONE, task.id)).build())
            .addAction(Notification.Action.Builder(null, "Snooze 10 min", broadcast(ActionReceiver.SNOOZE, task.id)).build())
            .addExtras(Bundle().apply { putString(KEY, timing(task)) })
            .build()
        post(task.id, REMINDER_ID, n)
    }

    private fun showTimer(task: Record) = post(
        task.id, TIMER_ID,
        Notification.Builder(ctx, TIMER)
            .setSmallIcon(R.drawable.ic_notify)
            .setColor(ctx.getColor(R.color.accent))
            .setContentTitle("Time is up")
            .setContentText(task.title)
            .setAutoCancel(true)
            .setContentIntent(open(task.id))
            .build(),
    )

    private fun post(tag: String, id: Int, n: Notification) {
        val allowed = Build.VERSION.SDK_INT < 33 ||
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (allowed) notices.notify(tag, id, n)
    }

    private fun open(taskId: String): PendingIntent = PendingIntent.getActivity(
        ctx, 0, MainActivity.task(ctx, taskId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun broadcast(action: String, taskId: String? = null): PendingIntent = PendingIntent.getBroadcast(
        ctx, 0,
        // The task is in the data, not in an extra, because that is what makes two intents different.
        Intent(ctx, ActionReceiver::class.java).setAction(action)
            .apply { if (taskId != null) data = Uri.fromParts("grove-task", taskId, null) },
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun String.lowercaseFirst() = if (startsWith("To") || startsWith("Yes")) replaceFirstChar { it.lowercase() } else this

    private companion object {
        const val REMINDERS = "reminders"
        const val TIMER = "timer"
        const val REMINDER_ID = 1
        const val TIMER_ID = 2
        const val KEY = "grove.timing"
        const val MISSED_MS = 12 * 3_600_000L
        const val GRACE_MS = 60_000L
        val TIMING = listOf("start", "deadline", "reminders", "snooze")
    }
}
