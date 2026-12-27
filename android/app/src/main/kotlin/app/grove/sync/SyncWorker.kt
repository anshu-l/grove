package app.grove.sync

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import app.grove.async
import app.grove.grove

class SyncWorker(ctx: Context, params: WorkerParameters) : CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext.grove
        val good = app.sync.once()
        // The widget says so when it is showing old information.
        app.widgets.refresh()
        // After a few tries the 15-minute look takes over.
        return if (good || runAttemptCount >= 4) Result.success() else Result.retry()
    }
}

/** The phone has joined a Wi-Fi, whether or not the app was running. */
class LanReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) = async(ctx) { sync.once(rounds = 1) }
}
