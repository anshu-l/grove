package app.grove.alerts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.grove.async
import app.grove.core.complete
import app.grove.core.snooze
import java.time.Instant
import java.time.LocalDateTime
import kotlinx.coroutines.delay

/** Alarms, notification buttons and widget ticks. */
class ActionReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val action = intent.action
        val task = intent.data?.schemeSpecificPart
        async(ctx) {
            when (action) {
                // Saving a change refreshes alerts and widgets by itself.
                DONE -> if (task != null) {
                    alerts.cancel(task)
                    repo.change { complete(task, LocalDateTime.now(), Instant.now()) }
                    refresh()
                }
                SNOOZE -> if (task != null) {
                    alerts.cancel(task)
                    repo.change { snooze(task, Instant.now()) }
                    refresh()
                }
                TICK -> if (task != null) {
                    widgets.tick(task)
                    delay(UNDO_MS)
                    widgets.settle(task)
                }
                UNDO -> if (task != null) widgets.undo(task)
                else -> refresh()
            }
        }
    }

    companion object {
        const val ALARM = "app.grove.ALARM"
        const val REFRESH = "app.grove.REFRESH"
        const val DONE = "app.grove.DONE"
        const val SNOOZE = "app.grove.SNOOZE"
        const val TICK = "app.grove.TICK"
        const val UNDO = "app.grove.UNDO"
        const val UNDO_MS = 6_000L
    }
}

/** Restart, app update, clock or time zone change, exact-alarm permission change. */
class SystemReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) = async(ctx) {
        refresh()
        // The system forgets its promise to report the next Wi-Fi when it restarts.
        sync.keepScheduled()
    }
}
