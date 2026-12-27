package app.grove.sync

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.ServiceCompat
import app.grove.MainActivity
import app.grove.R
import app.grove.grove
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * "Instant updates": keeps one call to the Mac open while it can be reached, so that a change made there
 * shows on the home screen at once. Away from that Wi-Fi it only waits. Android offers no other way to
 * hear from a device on the local network while the app is closed.
 */
class InstantService : Service() {
    private var job: Job? = null

    /** Someone may be about to look at the widget. */
    private val screenOn = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) = ctx.grove.sync.nudge()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            ServiceCompat.startForeground(
                this, NOTICE_ID, notice(),
                if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0,
            )
        } catch (e: IllegalStateException) {
            // The system restarted us at a moment when it does not allow this. The next app open will.
            if (!notAllowed(e)) throw e
            stopSelf()
            return START_NOT_STICKY
        }
        if (job == null) {
            registerReceiver(screenOn, IntentFilter(Intent.ACTION_SCREEN_ON))
            job = grove.scope.launch { grove.sync.hold(screen = false) }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (job != null) unregisterReceiver(screenOn)
        job?.cancel()
        super.onDestroy()
    }

    private fun notice(): Notification {
        val channel = NotificationChannel(CHANNEL, getString(R.string.channel_sync), NotificationManager.IMPORTANCE_LOW)
        channel.setShowBadge(false)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        val open = PendingIntent.getActivity(this, 0, MainActivity.home(this), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notify)
            .setColor(getColor(R.color.accent))
            .setContentTitle(getString(R.string.instant_title))
            .setContentText(getString(R.string.instant_text))
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    companion object {
        private const val CHANNEL = "sync"
        private const val NOTICE_ID = 3

        private fun notAllowed(e: IllegalStateException) = Build.VERSION.SDK_INT >= 31 && e is ForegroundServiceStartNotAllowedException

        /**
         * Starts or stops the service. Android only allows a start while the app is showing, after a restart,
         * after an app update and a few other moments; at any other time the 15-minute look has to do.
         */
        fun match(ctx: Context, wanted: Boolean) {
            val intent = Intent(ctx, InstantService::class.java)
            if (!wanted) {
                ctx.stopService(intent)
                return
            }
            try {
                ctx.startForegroundService(intent)
            } catch (e: IllegalStateException) {
                if (!notAllowed(e)) throw e
            }
        }
    }
}
