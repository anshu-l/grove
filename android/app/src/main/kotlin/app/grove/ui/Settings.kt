package app.grove.ui

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.grove.R
import app.grove.core.minutesText
import app.grove.core.timeText
import app.grove.data.Appearance
import app.grove.data.VoiceLanguage
import app.grove.sync.NEARBY
import app.grove.sync.SyncState
import app.grove.sync.agoText
import app.grove.sync.help
import app.grove.sync.line
import java.io.IOException
import java.time.LocalDate
import kotlin.math.abs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun WelcomeScreen() {
    val ui = ui
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(28.dp),
        Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
    ) {
        Icon(painterResource(R.drawable.ic_notify), null, Modifier.size(44.dp), tokens.accent)
        Text("Grove", color = tokens.ink, style = Type.title)
        Text("Your next deadlines at a glance, and new tasks as fast as you can say them.", color = tokens.muted, style = Type.lead)
        MainButton("Start", {
            ui.app.settings.update { it.copy(welcomed = true) }
            ui.nav.navigate(Routes.TODAY) { popUpTo(ui.nav.graph.id) { inclusive = true } }
        }, Modifier.padding(top = 16.dp))
    }
}

/** The state of sync and the words for it, renewed each minute. */
@Composable
private fun syncState(): Pair<SyncState, String> {
    val ui = ui
    val pair by ui.app.repo.pair.collectAsState()
    val state by ui.app.sync.state.collectAsState(if (pair == null) SyncState.NotPaired else SyncState.Looking)
    val prefs by ui.app.settings.prefs.collectAsState()
    rememberNow().value
    val ago = prefs.lastSync.takeIf { it > 0 }?.let { agoText(System.currentTimeMillis() - it) }
    return state to state.line(ago)
}

@Composable
fun MoreScreen() {
    val ui = ui
    val (_, sync) = syncState()
    Page("More", ui::back) {
        for ((name, route) in listOf(
            "Search" to Routes.SEARCH, "Upcoming" to Routes.UPCOMING, "All tasks" to Routes.ALL, "Done" to Routes.DONE,
            "Reorder today" to Routes.REORDER, "Lists" to Routes.LISTS,
        )) ValueRow(name, null, { ui.go(route) })
        Line()
        ValueRow("Sync", null, { ui.go(if (ui.app.repo.pair.value == null) Routes.pair() else Routes.SYNC) }, about = sync)
        ValueRow("Settings", null, { ui.go(Routes.SETTINGS) })
    }
}

@Composable
fun SettingsScreen() {
    val ui = ui
    val ctx = LocalContext.current
    val prefs by ui.app.settings.prefs.collectAsState()
    val pair by ui.app.repo.pair.collectAsState()
    val (_, sync) = syncState()
    var sheet by remember { mutableStateOf<String?>(null) }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) ui.scope.launch { ui.tell(if (ctx.write(uri, ui.app.repo.export())) "Exported" else "The file could not be written") }
    }
    val import = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) ui.scope.launch {
            ui.tell(
                try {
                    val n = ui.app.repo.import(ctx.read(uri))
                    if (n == 1) "1 task added" else "$n tasks added"
                } catch (_: IOException) {
                    "The file could not be read"
                } catch (_: IllegalArgumentException) { // Also what a broken JSON file throws.
                    "This is not a Grove export. Nothing was changed."
                },
            )
        }
    }
    Page("Settings", ui::back) {
        Section("Sync")
        ValueRow(if (pair == null) "Pair with a Mac" else pair!!.name, null, { ui.go(if (pair == null) Routes.pair() else Routes.SYNC) }, about = sync)
        Section("Tasks")
        val visits = rememberVisits()
        val muted = remember(visits) { !ui.app.alerts.canNotify }
        val loose = remember(visits) { !ui.app.alerts.canBeExact }
        ValueRow("Reminders", null, { ui.go(Routes.REMINDERS) }, about = if (muted) "Off: notifications are not allowed" else prefs.reminder?.let { if (it == 0) "At the start or deadline" else "${minutesText(it)} before" } ?.let { if (loose) "$it, can be a few minutes late" else it } ?: "Only where you add one")
        ValueRow("Voice language", null, { sheet = "voice" }, about = prefs.voice.label)
        Section("Look")
        ValueRow("Appearance", null, { sheet = "look" }, about = if (prefs.appearance == Appearance.System) "Like the phone" else prefs.appearance.name)
        SwitchRow("Solid widgets", prefs.widgetSolid, "For busy wallpapers. Otherwise a little of the wallpaper shows through.") { on ->
            ui.app.settings.update { it.copy(widgetSolid = on) }
            ui.app.scope.launch { ui.app.widgets.refresh() }
        }
        Section("Your data")
        ValueRow("Export tasks", null, { export.launch("Grove ${LocalDate.now()}.json") }, about = "Everything in one JSON file")
        ValueRow("Import tasks", null, { import.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) }, about = "Adds to what is here, without doubles")
        // The author's credit. It is always shown: see LICENSE.
        Section("About")
        val web = LocalUriHandler.current
        val visit = { address: String -> runCatching { web.openUri(address) }.onFailure { ui.tell("No browser to open the link") }; Unit }
        ValueRow("Made by Anshul", null, null, about = "The creator of Grove")
        ValueRow("GitHub", null, { visit("https://github.com/anshu-l") }, about = "github.com/anshu-l")
        ValueRow("LinkedIn", null, { visit("https://www.linkedin.com/in/anshul-kumar-singh-784539287/") }, about = "Connect with Anshul")
        Text(
            "Grove has no account, no server and no tracking. Tasks stay on this phone and on the Mac you pair.",
            Modifier.padding(top = 24.dp), tokens.muted, style = Type.small,
        )
    }
    val close = { sheet = null }
    when (sheet) {
        "voice" -> Sheet("Voice language", close) {
            for (v in VoiceLanguage.entries) ChoiceRow(v.label, prefs.voice == v) { ui.app.settings.update { it.copy(voice = v) }; close() }
        }
        "look" -> Sheet("Appearance", close) {
            for (a in Appearance.entries) ChoiceRow(if (a == Appearance.System) "Like the phone" else a.name, prefs.appearance == a) {
                ui.app.settings.update { it.copy(appearance = a) }
                close()
            }
        }
    }
}

private suspend fun Context.write(uri: Uri, text: String): Boolean = withContext(Dispatchers.IO) {
    try {
        contentResolver.openOutputStream(uri, "wt")?.use { it.write(text.toByteArray()) } != null
    } catch (_: IOException) {
        false
    }
}

private suspend fun Context.read(uri: Uri): String = withContext(Dispatchers.IO) {
    contentResolver.openInputStream(uri)?.use { input ->
        val limited = input.readNBytesUpTo(20_000_000)
        limited.decodeToString()
    } ?: throw IOException("no file")
}

private fun java.io.InputStream.readNBytesUpTo(max: Int): ByteArray {
    val out = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val n = read(buffer)
        if (n < 0) return out.toByteArray()
        out.write(buffer, 0, n)
        if (out.size() > max) throw IOException("too large")
    }
}

/** True again each time the person comes back from the system settings. */
@Composable
private fun rememberVisits(): Int {
    var n by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) {
        n++
        onPauseOrDispose {}
    }
    return n
}

@SuppressLint("InlinedApi")
@Composable
fun RemindersScreen() {
    val ui = ui
    val ctx = LocalContext.current
    val prefs by ui.app.settings.prefs.collectAsState()
    var clock by remember { mutableStateOf<String?>(null) }
    val visits = rememberVisits()
    val canNotify = remember(visits) { ui.app.alerts.canNotify }
    val exact = remember(visits) { ui.app.alerts.canBeExact }
    val h24 = h24()
    fun changed() = ui.app.scope.launch { ui.app.alerts.refresh() }
    Page("Reminders", ui::back) {
        if (!canNotify) ValueRow("Notifications are off", null, {
            ctx.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName))
        }, tokens.attention, "Grove cannot remind you until they are allowed.")
        if (!exact) ValueRow("Allow exact times", null, {
            ctx.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.fromParts("package", ctx.packageName, null)))
        }, about = "Without this, reminders can come a few minutes late.")
        Section("New tasks with a time")
        for (m in listOf(null, 0, 10, 30, 60)) ChoiceRow(
            when (m) { null -> "No reminder"; 0 -> "At the start or deadline"; else -> "${minutesText(m)} before" }, prefs.reminder == m,
        ) { ui.app.settings.update { it.copy(reminder = m) } }
        Line()
        SwitchRow("Quiet hours", prefs.quietOn, "Reminders wait until the end.") { on -> ui.app.settings.update { it.copy(quietOn = on) }; changed() }
        if (prefs.quietOn) {
            ValueRow("From", timeText(prefs.quietFrom, h24), { clock = "from" })
            ValueRow("To", timeText(prefs.quietTo, h24), { clock = "to" })
        }
    }
    if (clock != null) TimeDialog(if (clock == "from") prefs.quietFrom else prefs.quietTo, { clock = null }) { t ->
        ui.app.settings.update { if (clock == "from") it.copy(quietFrom = t) else it.copy(quietTo = t) }
        changed()
    }
}

@Composable
fun SyncScreen() {
    val ui = ui
    val ctx = LocalContext.current
    val prefs by ui.app.settings.prefs.collectAsState()
    val pair by ui.app.repo.pair.collectAsState()
    val (state, line) = syncState()
    var confirm by remember { mutableStateOf<String?>(null) }
    val permit = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        ui.app.sync.retry()
        ui.app.sync.keepScheduled()
        if (!ok) ctx.openAppSettings()
    }
    Page(pair?.name ?: "Sync", ui::back) {
        if (pair == null) {
            Text("Not paired. Your tasks are only on this phone.", color = tokens.muted, style = Type.body)
            MainButton("Pair with a Mac", { ui.go(Routes.pair()) }, Modifier.padding(top = 12.dp))
            return@Page
        }
        Text(line, color = if (state is SyncState.Refused) tokens.attention else tokens.ink, style = Type.lead)
        state.help()?.let { Text(it, Modifier.padding(top = 6.dp), tokens.muted, style = Type.body) }
        if (prefs.clockOff != 0) Text(
            "The clocks of your phone and your Mac are ${minutesText(abs(prefs.clockOff))} apart. Reminders follow each device's own clock.",
            Modifier.padding(top = 6.dp), tokens.muted, style = Type.body,
        )
        Row(Modifier.padding(top = 8.dp, bottom = 8.dp)) {
            when (state) {
                SyncState.NotAllowed -> MainButton("Allow", { permit.launch(NEARBY) })
                is SyncState.Refused -> MainButton("Pair again", { ui.go(Routes.pair()) })
                is SyncState.NotFound, is SyncState.Away -> QuietButton("Try now", { ui.app.sync.retry() }, Modifier.outdent())
                else -> Unit
            }
        }
        Line()
        InstantSwitch()
        Line()
        ValueRow("Unpair", null, { confirm = "unpair" }, about = "Your tasks stay on this phone and on the Mac.")
        ValueRow("Erase tasks on this phone", null, { confirm = "erase" }, tokens.attention)
        Text("Tasks go straight from this phone to your Mac over the Wi-Fi, encrypted with a key only these two have.", Modifier.padding(top = 16.dp), tokens.muted, style = Type.small)
    }
    val close = { confirm = null }
    if (confirm != null) Sheet(if (confirm == "unpair") "Unpair from ${pair?.name}?" else "Erase all tasks on this phone?", close) {
        Text(
            if (confirm == "unpair") "Changes stop going back and forth. Pairing again later combines both lists."
            else "This phone is unpaired first, so your Mac keeps its tasks. What has not been synced is lost.",
            color = tokens.muted, style = Type.body,
        )
        Row(Modifier.fillMaxWidth().padding(top = 16.dp), Arrangement.SpaceBetween) {
            QuietButton("Cancel", close, Modifier.outdent(), tokens.muted)
            QuietButton(if (confirm == "unpair") "Unpair" else "Unpair and erase", {
                val erase = confirm == "erase"
                close()
                ui.app.scope.launch {
                    ui.app.sync.pair(null)
                    if (erase) ui.app.repo.erase()
                }
                ui.back()
            }, color = tokens.attention)
        }
    }
}

/** Used right after pairing too. */
@Composable
fun InstantSwitch() {
    val ui = ui
    val ctx = LocalContext.current
    val prefs by ui.app.settings.prefs.collectAsState()
    SwitchRow(
        "Instant updates", prefs.instant,
        "Changes made on the Mac show in your widgets at once. Android requires a small silent notification for this. " +
            "Without it, they can take 15 minutes, or longer while the phone sleeps.",
    ) { on ->
        ui.app.settings.update { it.copy(instant = on) }
        ui.app.sync.keepScheduled()
    }
    if (prefs.instant && Build.MANUFACTURER.equals("samsung", ignoreCase = true)) ValueRow(
        "Keep Grove awake", null, { ctx.openNeverSleeping() },
        about = "Samsung puts apps to sleep when you have not opened them for a few days, and then sync stops: add Grove to \u201CNever sleeping apps\u201D.",
    )
}

/** The page Samsung documents for its own list, or this app's settings where it is missing. */
private fun Context.openNeverSleeping() = try {
    startActivity(
        Intent("com.samsung.android.sm.ACTION_OPEN_CHECKABLE_LISTACTIVITY").setPackage("com.samsung.android.lool").putExtra("activity_type", 2),
    )
} catch (_: ActivityNotFoundException) {
    openAppSettings()
} catch (_: SecurityException) {
    openAppSettings()
}

