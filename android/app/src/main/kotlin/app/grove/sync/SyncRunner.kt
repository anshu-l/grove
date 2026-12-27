package app.grove.sync

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings.Global
import androidx.annotation.VisibleForTesting
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import app.grove.core.Endpoint
import app.grove.core.HttpLink
import app.grove.core.Keys
import app.grove.core.NotOurMac
import app.grove.core.PairLink
import app.grove.core.SyncEngine
import app.grove.core.backoffMs
import app.grove.core.nearbyAddress
import app.grove.data.Repo
import app.grove.data.Settings
import java.io.IOException
import java.net.Proxy
import java.net.URL
import java.net.URLConnection
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Decides when to look for the Mac and when to talk to it. What is said is up to core's SyncEngine. */
class SyncRunner(private val ctx: Context, private val scope: CoroutineScope, private val repo: Repo, private val settings: Settings) {
    /** How the last search or exchange ended. */
    enum class Last { Unknown, Good, NoLan, Missed, Refused }

    private class Session(val engine: SyncEngine, val link: HttpLink)

    @VisibleForTesting
    var open: (Lan, URL) -> URLConnection = { lan, url -> lan.network?.openConnection(url, Proxy.NO_PROXY) ?: url.openConnection(Proxy.NO_PROXY) }

    private val finder = Finder(ctx)
    private val last = MutableStateFlow(Last.Unknown)
    private val live = MutableStateFlow(false)
    private val allowed = MutableStateFlow(ctx.mayUseLan())

    /** A reason to try again now: a local change, the screen coming on, a tap on "Try now". */
    private val hurry = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** One exchange at a time, whoever asks for it. */
    private val mutex = Mutex()
    private val holders = MutableStateFlow(0)
    private val visible = MutableStateFlow(0)

    val state: Flow<SyncState> = combine(repo.pair, repo.waiting, last, live, allowed) { pair, waiting, last, live, allowed ->
        when {
            pair == null -> SyncState.NotPaired
            !allowed -> SyncState.NotAllowed
            live && waiting == 0 -> SyncState.UpToDate(live = true)
            live -> SyncState.Working
            last == Last.Unknown -> SyncState.Looking
            last == Last.Refused -> SyncState.Refused(pair.name)
            last == Last.Missed -> SyncState.NotFound(pair.name, waiting)
            last == Last.Good && waiting == 0 -> SyncState.UpToDate(live = false)
            last == Last.Good -> SyncState.Working
            else -> SyncState.Away(waiting)
        }
    }.distinctUntilChanged()

    init {
        scope.launch {
            holders.map { it > 0 }.distinctUntilChanged().collectLatest { if (it) run() }
        }
    }

    /** Something was changed on this phone. */
    fun changed() {
        if (repo.pair.value == null) return
        hurry.tryEmit(Unit)
        if (holders.value == 0) enqueue()
    }

    fun retry() {
        allowed.value = ctx.mayUseLan()
        last.value = Last.Unknown
        hurry.tryEmit(Unit)
    }

    fun nudge() {
        hurry.tryEmit(Unit)
    }

    /** Keeps the two in step for as long as the caller runs: a screen that is showing, or [InstantService]. */
    suspend fun hold(screen: Boolean) {
        allowed.value = ctx.mayUseLan()
        if (screen) visible.update { it + 1 }
        holders.update { it + 1 }
        try {
            awaitCancellation()
        } finally {
            holders.update { it - 1 }
            if (screen) visible.update { it - 1 }
            if (repo.waiting.value > 0 && holders.value == 0) enqueue()
        }
    }

    private suspend fun run() {
        repo.load()
        combine(repo.pair, ctx.lans(), allowed) { pair, lan, ok -> Triple(pair, lan, ok) }.collectLatest { (pair, lan, ok) ->
            if (pair == null || !ok) return@collectLatest
            if (lan == null) {
                if (last.value != Last.Refused) last.value = Last.NoLan
                return@collectLatest
            }
            while (true) {
                val session = seek(pair, lan, rounds = Int.MAX_VALUE) ?: return@collectLatest
                try {
                    live.value = true
                    stay(session)
                } catch (_: IOException) {
                    // The Mac went to sleep or away. Look for it again.
                } finally {
                    live.value = false
                }
            }
        }
    }

    /** Holds one call open at a time. A change here ends the wait and is sent at once. */
    private suspend fun stay(s: Session) {
        while (true) {
            s.link.listen()
            // Listening before looking whether anything waits, so that no change can fall in between.
            val poke = scope.launch(start = CoroutineStart.UNDISPATCHED) { hurry.first(); s.link.stopWaiting() }
            try {
                exchange(s, wait = if (repo.waiting.value > 0) 0 else HOLD)
            } catch (e: IOException) {
                if (!s.link.stopped) throw e
            } finally {
                poke.cancel()
            }
        }
    }

    /**
     * Finds the Mac and exchanges everything once. The address that worked last time is tried first,
     * because asking is quicker than searching: only our Mac can answer, and the first question carries
     * no tasks. Then Bonjour, the hints from the QR code, and the hotspot the phone is on.
     *
     * With endless [rounds], for a screen or the service, a Mac that opens again is noticed in two ways. Its Bonjour
     * announcement gets through even while the phone sleeps, because we keep listening for a day after they last met.
     * And every [KNOCK_MS] we ask at the last address; that timer stands still while the phone sleeps, so it costs little.
     */
    private suspend fun seek(pair: PairLink, lan: Lan, rounds: Int): Session? = coroutineScope {
        val keys = Keys(pair.secret)
        // An address from Bonjour, or null for "try again now".
        val signals = Channel<Endpoint?>(Channel.UNLIMITED)
        val endless = rounds == Int.MAX_VALUE
        val search = launch {
            // Begun anew now and then: a Mac that vanished without a goodbye is not reported again when it returns.
            while (true) withTimeoutOrNull(RENEW_MS) { finder.watch(keys.beacon).collect { signals.send(it) } }
        }
        val ear = launch {
            val left = settings.now.lastSync + DAY_MS - System.currentTimeMillis()
            if (endless && left > 0) withTimeoutOrNull(left) { finder.listening { awaitCancellation() } }
        }
        val pokes = launch { hurry.collect { signals.trySend(null) } }
        var refused = false

        suspend fun ask(e: Endpoint?): Session? {
            if (e == null) return null
            val session = Session(pair, keys, e, lan)
            return try {
                awake { exchange(session, 0) }
                settings.update { it.copy(macAddress = "${e.address.hostAddress}:${e.port}") }
                session
            } catch (_: NotOurMac) {
                refused = refused || text(e) == settings.now.macAddress
                null
            } catch (_: IOException) {
                null
            }
        }

        suspend fun round(): Session? {
            val before = endpoint(settings.now.macAddress)
            ask(before)?.let { return it }
            val fresh = withTimeoutOrNull(SEARCH_MS) {
                for (e in signals) if (e != null && e != before) ask(e)?.let { return@withTimeoutOrNull it }
                null
            }
            if (fresh != null) return fresh
            val port = pair.port ?: before?.port ?: return null
            val hints = pair.hosts.mapNotNull(::nearbyAddress) + listOfNotNull(lan.gateway)
            for (a in hints.distinct()) if (a != before?.address) ask(Endpoint(a, port))?.let { return it }
            return null
        }

        var found: Session? = null
        var failures = 0
        while (found == null && failures < rounds) {
            found = if (visible.value > 0) round() else finder.listening { round() }
            if (found != null) break
            failures++
            if (refused || failures > 1 || !endless) last.value = if (refused) Last.Refused else Last.Missed
            if (failures >= rounds) break
            val pause = backoffMs(failures).let { if (endless) minOf(it, KNOCK_MS) else it }
            val signal = withTimeoutOrNull(pause) { signals.receive() }
            found = ask(signal)
        }
        search.cancel()
        ear.cancel()
        pokes.cancel()
        found
    }

    /** The announcement of a Mac may have woken the phone for a moment only. */
    private suspend fun <T> awake(block: suspend () -> T): T {
        val lock = ctx.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "grove:sync")
        lock.acquire(20_000)
        try {
            return block()
        } finally {
            if (lock.isHeld) lock.release()
        }
    }

    private fun Session(pair: PairLink, keys: Keys, e: Endpoint, lan: Lan): Session {
        // Straight to the Mac: through the Wi-Fi even when it has no internet, and never through a proxy.
        val link = HttpLink(e) { url -> open(lan, url) }
        return Session(SyncEngine(keys, link, repo, phoneName(), repo.device), link)
    }

    private suspend fun exchange(s: Session, wait: Int) = mutex.withLock {
        val now = System.currentTimeMillis()
        if (now - settings.now.lastFull > DAY_MS) repo.askEverything()
        s.link.cancellable { s.engine.exchange(wait) }
        last.value = Last.Good
        val off = (s.engine.skew / 60_000).toInt()
        settings.update {
            it.copy(
                lastSync = System.currentTimeMillis(),
                lastFull = if (now - it.lastFull > DAY_MS) now else it.lastFull,
                clockOff = if (abs(off) >= 5) off else 0,
            )
        }
    }

    /** Socket reads ignore interruption, so cancelling closes the connection instead. */
    private suspend fun HttpLink.cancellable(block: () -> Unit) = coroutineScope {
        val watcher = launch(Dispatchers.Default) {
            try {
                awaitCancellation()
            } finally {
                cancel()
            }
        }
        withContext(Dispatchers.IO) { block() }
        watcher.cancel()
    }

    // Background

    /** One exchange when no screen or service is running. False when it is worth trying again. */
    suspend fun once(rounds: Int = 2): Boolean {
        repo.load()
        val pair = repo.pair.value ?: return true
        allowed.value = ctx.mayUseLan()
        if (!allowed.value) return true
        val lan = ctx.lan()
        if (lan == null) {
            last.value = Last.NoLan
            arm()
            return true
        }
        if (holders.value > 0) {
            hurry.tryEmit(Unit)
            return withTimeoutOrNull(8_000) { last.first { it == Last.Good } } != null
        }
        return seek(pair, lan, rounds) != null
    }

    suspend fun pair(link: PairLink?) {
        last.value = Last.Unknown
        settings.update { it.copy(lastSync = 0, lastFull = 0, macAddress = null, clockOff = 0) }
        repo.setPair(link)
        keepScheduled()
    }

    private fun onLan() = Constraints.Builder().setRequiredNetworkRequest(lanRequest(), NetworkType.CONNECTED).build()

    private fun enqueue(policy: ExistingWorkPolicy = ExistingWorkPolicy.REPLACE) {
        WorkManager.getInstance(ctx).enqueueUniqueWork(
            NOW, policy, OneTimeWorkRequestBuilder<SyncWorker>().setConstraints(onLan()).build(),
        )
    }

    /**
     * Have the system wake us when the phone joins a Wi-Fi. It does so once per registration, and at once
     * if there already is one, so this only makes sense while there is none. The same wish is given to
     * WorkManager as a second path.
     */
    private fun arm() {
        try {
            ctx.getSystemService(ConnectivityManager::class.java).registerNetworkCallback(lanRequest(), joined())
        } catch (_: RuntimeException) {
            // Too many registrations. WorkManager still has the wish.
        }
        enqueue(ExistingWorkPolicy.KEEP)
    }

    // Mutable, because the system adds which network it was.
    private fun joined(): PendingIntent = PendingIntent.getBroadcast(
        ctx, 0, Intent(ctx, LanReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0,
    )

    /**
     * While paired: a look every 15 minutes, also without Wi-Fi, because that is when the phone notices it
     * has left one and must wait for the next. Without Wi-Fi it ends at once.
     */
    fun keepScheduled() {
        val work = WorkManager.getInstance(ctx)
        if (repo.pair.value == null) {
            work.cancelUniqueWork(REGULAR)
            work.cancelUniqueWork(NOW)
            ctx.getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(joined())
        } else {
            work.enqueueUniquePeriodicWork(
                REGULAR, ExistingPeriodicWorkPolicy.KEEP, PeriodicWorkRequestBuilder<SyncWorker>(15, TimeUnit.MINUTES).build(),
            )
            if (ctx.lan() == null) arm()
        }
        InstantService.match(ctx, wanted = repo.pair.value != null && settings.now.instant && ctx.mayUseLan())
    }

    private fun phoneName(): String = Global.getString(ctx.contentResolver, Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: Build.MODEL

    private fun text(e: Endpoint) = "${e.address.hostAddress}:${e.port}"
    private fun endpoint(text: String?): Endpoint? {
        val address = nearbyAddress(text?.substringBeforeLast(':') ?: return null) ?: return null
        return text.substringAfterLast(':').toIntOrNull()?.let { Endpoint(address, it) }
    }

    private companion object {
        const val HOLD = 25
        const val SEARCH_MS = 4_000L
        const val KNOCK_MS = 15_000L
        const val RENEW_MS = 60_000L
        const val DAY_MS = 86_400_000L
        const val NOW = "sync-now"
        const val REGULAR = "sync"
    }
}
