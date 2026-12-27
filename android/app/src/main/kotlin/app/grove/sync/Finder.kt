package app.grove.sync

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import app.grove.core.Endpoint
import app.grove.core.isNearby
import java.net.Inet4Address
import java.net.InetAddress
import kotlin.coroutines.resume
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull

/** Finds the paired Mac on the local network by Bonjour. */
class Finder(ctx: Context) {
    private val nsd = ctx.getSystemService(NsdManager::class.java)
    private val wifi = ctx.applicationContext.getSystemService(WifiManager::class.java)

    /** Addresses of the Mac whose `id` is [beacon], each time it appears. Other Groves are ignored. */
    fun watch(beacon: String): Flow<Endpoint> = callbackFlow {
        val seen = Channel<NsdServiceInfo>(Channel.UNLIMITED)
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(service: NsdServiceInfo) {
                seen.trySend(service)
            }
            override fun onServiceLost(service: NsdServiceInfo) = Unit
            override fun onDiscoveryStarted(type: String) = Unit
            override fun onDiscoveryStopped(type: String) = Unit
            override fun onStartDiscoveryFailed(type: String, error: Int) = Unit
            override fun onStopDiscoveryFailed(type: String, error: Int) = Unit
        }
        launch {
            // One at a time: before Android 14 a second resolve fails while one is running.
            for (service in seen) {
                val found = withTimeoutOrNull(5_000) { resolve(service) } ?: continue
                if (found.attributes["id"]?.decodeToString() != beacon) continue
                for (a in found.addresses()) send(Endpoint(a, found.port))
            }
        }
        try {
            nsd.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: SecurityException) {
            // The permission was withdrawn a moment ago. The other ways of finding the Mac fail by themselves.
        }
        awaitClose {
            try {
                nsd.stopServiceDiscovery(listener)
            } catch (_: IllegalArgumentException) {
                // It never started.
            }
        }
    }

    // registerServiceInfoCallback would follow later changes, but it needs Android 14, and one answer is enough here.
    @Suppress("DEPRECATION")
    private suspend fun resolve(service: NsdServiceInfo): NsdServiceInfo? = suspendCancellableCoroutine { go ->
        nsd.resolveService(service, object : NsdManager.ResolveListener {
            override fun onServiceResolved(info: NsdServiceInfo) {
                if (go.isActive) go.resume(info)
            }
            override fun onResolveFailed(info: NsdServiceInfo, error: Int) {
                if (go.isActive) go.resume(null)
            }
        })
    }

    private fun NsdServiceInfo.addresses(): List<InetAddress> {
        @Suppress("DEPRECATION")
        val all = if (Build.VERSION.SDK_INT >= 34) hostAddresses else listOfNotNull(host)
        return all.filter { isNearby(it) && !(it !is Inet4Address && it.isLinkLocalAddress) }.sortedBy { it !is Inet4Address }
    }

    /**
     * Without this the phone drops Bonjour messages while no screen of ours is showing. It costs battery,
     * so it is only held for the few seconds of a search.
     */
    suspend fun <T> listening(block: suspend () -> T): T {
        val lock = wifi?.createMulticastLock("grove")?.apply { setReferenceCounted(false) }
        lock?.acquire()
        try {
            return block()
        } finally {
            lock?.release()
        }
    }

    private companion object {
        const val TYPE = "_grove._tcp"
    }
}
