package app.grove

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.database.sqlite.SQLiteException
import android.graphics.drawable.Icon
import androidx.compose.runtime.mutableStateListOf
import app.grove.alerts.Alerts
import app.grove.core.Draft
import app.grove.data.Db
import app.grove.data.KeystoreVault
import app.grove.data.NewerStore
import app.grove.data.Repo
import app.grove.data.Settings
import app.grove.data.Vault
import app.grove.sync.SyncRunner
import app.grove.ui.Capture
import app.grove.widget.Widgets
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Holds the few objects that live as long as the process. */
open class GroveApp : Application() {
    /** A full or unreadable storage is told, not crashed on. Anything else is a bug and stays loud. */
    private val trouble = CoroutineExceptionHandler { _, e ->
        if (e !is SQLiteException) throw e
        problem.value = if (e is NewerStore) Problem.Newer else Problem.Storage
    }
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + trouble)

    enum class Problem { Newer, Storage }
    val problem = MutableStateFlow<Problem?>(null)

    /** Typed or spoken, but not added yet. They outlive the screens, so nothing that opens another one can lose them. */
    val capture by lazy { Capture().apply { type(settings.now.typed) } }
    val review = mutableStateListOf<Draft>()

    lateinit var settings: Settings
        private set
    lateinit var repo: Repo
        private set
    lateinit var sync: SyncRunner
        private set
    lateinit var alerts: Alerts
        private set
    lateinit var widgets: Widgets
        private set

    open fun vault(): Vault = KeystoreVault()

    override fun onCreate() {
        super.onCreate()
        settings = Settings(this)
        repo = Repo(Db(this) { settings.update { it.copy(damaged = true) } }, vault())
        sync = SyncRunner(this, scope, repo, settings)
        alerts = Alerts(this, repo, settings)
        widgets = Widgets(this, repo, settings)
        repo.onChange = { local ->
            if (local) sync.changed()
            scope.launch { refresh() }
        }
        addShortcut()
        scope.launch {
            repo.load()
            refresh()
            sync.keepScheduled()
        }
    }

    /** Hold the icon to speak. Made here, because a static one cannot follow the id of a debug build. */
    private fun addShortcut() {
        val speak = ShortcutInfo.Builder(this, "speak")
            .setShortLabel(getString(R.string.shortcut_speak))
            .setIcon(Icon.createWithResource(this, R.drawable.ic_shortcut_mic))
            .setIntent(MainActivity.speak(this))
            .build()
        getSystemService(ShortcutManager::class.java)?.dynamicShortcuts = listOf(speak)
    }

    /** Alarms and widgets are derived from the tasks, so they are simply worked out again. */
    suspend fun refresh() {
        alerts.refresh()
        widgets.refresh()
    }
}

val Context.grove: GroveApp get() = applicationContext as GroveApp

/** Runs [block] within the ten seconds a broadcast may take. */
fun BroadcastReceiver.async(ctx: Context, block: suspend GroveApp.() -> Unit) {
    val pending = goAsync()
    val app = ctx.grove
    app.scope.launch {
        try {
            withTimeoutOrNull(9_000) { app.block() }
        } finally {
            pending.finish()
        }
    }
}
