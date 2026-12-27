package app.grove

import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteException
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import app.grove.ui.App
import app.grove.ui.Routes
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    /** Screens asked for from outside: a notification, a widget, the shortcut or a pair link. */
    private val asked = Channel<String>(Channel.BUFFERED)

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) route(intent)?.let(asked::trySend)
        setContent { App(asked.receiveAsFlow()) }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                // The one moment when Android always lets the service for instant updates start.
                try {
                    grove.repo.load()
                } catch (_: SQLiteException) {
                    return@repeatOnLifecycle // The screen says what is wrong.
                }
                grove.sync.keepScheduled()
                launch { grove.refresh() }
                grove.sync.hold(screen = true)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        route(intent)?.let(asked::trySend)
    }

    private fun route(intent: Intent): String? {
        val data = intent.data
        return when (intent.action) {
            // Without our own key this did not come from Grove: open, but do not listen.
            SPEAK -> if (intent.getStringExtra(KEY) == grove.settings.speakKey) Routes.VOICE else Routes.TODAY
            HOME -> Routes.TODAY
            TASK -> data?.schemeSpecificPart?.let(Routes::task)
            // Never paired straight from a link: the screen shows the Mac's name and asks.
            Intent.ACTION_VIEW -> if (data?.scheme == "grove") Routes.pair(data.toString()) else null
            else -> null
        }
    }

    companion object {
        const val SPEAK = "app.grove.SPEAK"
        private const val KEY = "key"
        private const val HOME = "app.grove.HOME"
        private const val TASK = "app.grove.TASK"

        private fun intent(ctx: Context, action: String) =
            Intent(ctx, MainActivity::class.java).setAction(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        fun home(ctx: Context) = intent(ctx, HOME)
        fun speak(ctx: Context) = intent(ctx, SPEAK).putExtra(KEY, ctx.grove.settings.speakKey)
        fun task(ctx: Context, id: String) = intent(ctx, TASK).setData(Uri.fromParts("grove-task", id, null))
    }
}
