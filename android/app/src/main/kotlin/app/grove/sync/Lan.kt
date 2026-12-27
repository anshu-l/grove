package app.grove.sync

import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import app.grove.core.isNearby
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged

/** A network the Mac could be on. [network] is null when the phone itself is the hotspot. */
data class Lan(val network: Network?, val gateway: InetAddress?)

/** From Android 17 people decide whether an app may talk to other devices on their network. */
const val NEARBY = "android.permission.ACCESS_LOCAL_NETWORK"

fun Context.mayUseLan(): Boolean =
    Build.VERSION.SDK_INT < 37 || checkSelfPermission(NEARBY) == PackageManager.PERMISSION_GRANTED

/** Deliberately without "has internet": a hotspot with no connection of its own is enough for two devices. */
fun lanRequest(): NetworkRequest = NetworkRequest.Builder()
    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
    .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
    .build()

/** [lost] is a network that has just gone but may still be listed. */
fun Context.lan(lost: Network? = null): Lan? {
    val manager = getSystemService(ConnectivityManager::class.java)
    // The replacement for allNetworks is a callback, which cannot answer "right now".
    @Suppress("DEPRECATION")
    val network = manager.allNetworks.firstOrNull { n ->
        n != lost && manager.getNetworkCapabilities(n)?.let {
            !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || it.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        } == true
    }
    if (network != null) return Lan(network, manager.getLinkProperties(network)?.gateway())
    return if (sharesHotspot()) Lan(null, null) else null
}

private fun LinkProperties.gateway(): InetAddress? =
    routes.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }?.gateway?.takeIf(::isNearby)

/** There is no public way to ask; a hotspot shows up as a second Wi-Fi interface with a private address. */
private fun sharesHotspot(): Boolean = try {
    NetworkInterface.getNetworkInterfaces().asSequence().any { i ->
        HOTSPOT.containsMatchIn(i.name) && i.isUp && i.inetAddresses.asSequence().any { it is Inet4Address && it.isSiteLocalAddress }
    }
} catch (_: SocketException) {
    false
}

private val HOTSPOT = Regex("^(ap|swlan|softap|wlan)\\d*")

/** The current [Lan] and every change of it. */
fun Context.lans(): Flow<Lan?> = callbackFlow {
    val manager = getSystemService(ConnectivityManager::class.java)
    val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = tell(null)
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = tell(null)
        override fun onLost(network: Network) = tell(network)
        private fun tell(lost: Network?) {
            trySend(lan(lost))
        }
    }
    trySend(lan())
    manager.registerNetworkCallback(lanRequest(), callback)
    awaitClose { manager.unregisterNetworkCallback(callback) }
}.conflate().distinctUntilChanged()
