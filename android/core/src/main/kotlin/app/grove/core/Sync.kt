package app.grove.core

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.Inet6Address
import java.net.InetAddress
import java.net.URL
import java.net.URLConnection
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

/** One request: what the Mac is not known to have, and how far it has applied the Mac's changes. */
data class Ask(val since: String, val records: List<Record>)

/** Local storage as the engine sees it. */
interface SyncStore {
    /** The next request. With [withRecords] false it only asks. */
    fun ask(withRecords: Boolean): Ask

    /** Applies the answer to [ask] in one transaction, cursor included. True when another call is needed. */
    fun apply(ask: Ask, received: List<Record>, cursor: String, more: Boolean): Boolean
}

private fun epoch(cursor: String) = cursor.substringBeforeLast(':', "")

/** Dirty records that fit in one message, in id order. */
fun outgoing(entries: Map<String, Entry>): List<Record> {
    val out = ArrayList<Record>()
    var bytes = 0
    for (e in entries.values.filter { it.dirty }.sortedBy { it.record.id }) {
        if (out.size == PAGE) break
        bytes += e.record.toJson().toString().toByteArray().size + 1
        if (out.isNotEmpty() && bytes > PAGE_BYTES) break
        out += e.record
    }
    return out
}

/** What an answer changes. [old] is the cursor before it, [new] the one that came with it. */
fun exchanged(entries: Map<String, Entry>, sent: List<Record>, received: List<Record>, old: String, new: String): Map<String, Entry> {
    val out = LinkedHashMap<String, Entry>()
    // Decided first: once the sent fields count as known, a losing edit would no longer get its note.
    val waiting = received.associate { it.id to entries[it.id]?.waiting.orEmpty() }
    if (epoch(old) != epoch(new)) entries.forEach { (id, e) -> if (e.known.isNotEmpty()) out[id] = e.unsent() }
    for (r in sent) (out[r.id] ?: entries[r.id])?.let { out[r.id] = it.acknowledged(r) }
    for (r in received) out[r.id] = (out[r.id] ?: entries[r.id])?.received(r, waiting.getValue(r.id)) ?: Entry.arrived(r)
    return out
}

private const val PAGE = 200
private const val PAGE_BYTES = 1_000_000

/** Sends a sealed body and returns the sealed answer, which may take [waitSeconds][Link.post] and some patience. */
interface Link {
    fun post(path: String, body: String, waitSeconds: Int, patienceMs: Int): String

    /** Ends a call that is being held open, from any thread. */
    fun cancel()
}

/** The Mac at this address does not know our secret. */
class NotOurMac : IOException("not the paired Mac")

/** Talks to one address. Blocking on purpose: the caller chooses the thread. */
class SyncEngine(
    private val keys: Keys,
    private val link: Link,
    private val store: SyncStore,
    private val name: String,
    private val device: String,
) {
    /** The first call to an address carries no tasks: only our Mac can answer it. */
    var met = false
        private set

    /** The Mac's clock minus ours in ms, as of the last answer. */
    var skew: Long = 0
        private set

    /**
     * Sends everything that is waiting and applies everything new. When there is nothing to send, the
     * Mac may hold the call for up to [wait] seconds. Returns true if records arrived.
     */
    fun exchange(wait: Int = 0): Boolean {
        var any = false
        var first = true
        repeat(MAX_CALLS) {
            val ask = store.ask(withRecords = met)
            val hold = if (first && met && ask.records.isEmpty()) wait else 0
            val answer = call(ask, hold)
            met = true
            first = false
            val received = (answer["records"] as? JsonArray).orEmpty().mapNotNull(::readRecord)
            val cursor = answer.text("cursor") ?: throw IOException("answer without a cursor")
            any = any || received.isNotEmpty()
            val again = store.apply(ask, received, cursor, answer.prim("more")?.booleanOrNull == true)
            if (!again) return any
        }
        throw IOException("the exchange does not end")
    }

    private fun call(ask: Ask, hold: Int): JsonObject {
        val rid = hex(randomBytes(16))
        val request = JsonObject(
            mapOf(
                "rid" to JsonPrimitive(rid),
                "since" to JsonPrimitive(ask.since),
                "records" to JsonArray(ask.records.map { it.toJson() }),
                "wait" to JsonPrimitive(hold),
                "name" to JsonPrimitive(name),
                "hello" to JsonPrimitive(device),
            ),
        )
        val body = link.post("/v2/${keys.space}", keys.seal(request.toString(), "req"), hold, if (met) 10_000 else 3_000)
        val answer = keys.open(body.trim(), "res:$rid")?.let(::objectOf) ?: throw NotOurMac()
        skew = instantOf(answer.text("now"))?.toEpochMilli()?.minus(System.currentTimeMillis()) ?: 0
        return answer
    }

    /** A record this version cannot read must not stop the others. */
    private fun readRecord(e: JsonElement): Record? = try {
        Record.fromJson(e).takeIf { r -> r.id.length in 1..300 && r.f.values.all { Hlc.isValid(it.t) && (it.b.isEmpty() || Hlc.isValid(it.b)) } }
    } catch (_: IllegalArgumentException) {
        null
    }

    private companion object {
        const val MAX_CALLS = 1_000
    }
}

/** 2 s, 4 s, 8 s ... 5 min. */
fun backoffMs(failures: Int): Long = (1000L shl failures.coerceIn(1, 9)).coerceAtMost(300_000L)

/** Grove only ever talks to this phone's own network: private, link-local and loopback addresses. */
fun isNearby(a: InetAddress): Boolean =
    a.isSiteLocalAddress || a.isLinkLocalAddress || a.isLoopbackAddress ||
        (a is Inet6Address && a.address[0].toInt() and 0xfe == 0xfc)

data class Endpoint(val address: InetAddress, val port: Int)

/** Plain HTTP: the body is already sealed. [open] lets the caller pick the network to go through. */
class HttpLink(private val to: Endpoint, private val open: (URL) -> URLConnection = { it.openConnection() }) : Link {
    @Volatile
    private var current: HttpURLConnection? = null

    @Volatile
    private var holding = false

    /** The wait was ended on purpose, so an error from it means nothing. */
    @Volatile
    var stopped = false
        private set

    override fun cancel() {
        current?.disconnect()
    }

    /** Allows waiting again after [stopWaiting]. */
    fun listen() {
        stopped = false
    }

    /** Ends a call the Mac is holding, now or about to be made. A call that carries tasks goes on. */
    fun stopWaiting() {
        stopped = true
        if (holding) cancel()
    }

    override fun post(path: String, body: String, waitSeconds: Int, patienceMs: Int): String {
        if (!isNearby(to.address)) throw IOException("refusing an address outside this network")
        val host = to.address.hostAddress!!.substringBefore('%').let { if (':' in it) "[$it]" else it }
        val c = open(URL("http://$host:${to.port}$path")) as HttpURLConnection
        current = c
        holding = waitSeconds > 0
        try {
            if (holding && stopped) throw IOException("no longer waiting")
            c.requestMethod = "POST"
            c.connectTimeout = CONNECT_MS
            c.readTimeout = waitSeconds * 1000 + patienceMs
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.doOutput = true
            c.setRequestProperty("Content-Type", "text/plain")
            // A kept connection may have died with the Mac's sleep, and a POST is not repeated by itself.
            c.setRequestProperty("Connection", "close")
            val bytes = body.toByteArray()
            c.setFixedLengthStreamingMode(bytes.size)
            c.outputStream.use { it.write(bytes) }
            when (val status = c.responseCode) {
                200 -> Unit
                404 -> throw NotOurMac()
                else -> throw IOException("the Mac answered $status")
            }
            return c.inputStream.use { it.readAtMost(MAX_ANSWER).decodeToString() }
        } finally {
            current = null
            holding = false
        }
    }

    private fun InputStream.readAtMost(max: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (true) {
            val n = read(buffer)
            if (n < 0) return out.toByteArray()
            out.write(buffer, 0, n)
            if (out.size() > max) throw IOException("answer too large")
        }
    }

    private companion object {
        const val CONNECT_MS = 2_000
        const val MAX_ANSWER = 8 * 1024 * 1024
    }
}

private fun objectOf(text: String): JsonObject? = try {
    Json.parseToJsonElement(text) as? JsonObject
} catch (_: SerializationException) {
    null
}

private fun JsonObject.prim(name: String) = this[name] as? JsonPrimitive
private fun JsonObject.text(name: String) = prim(name)?.contentOrNull
