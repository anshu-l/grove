package app.grove.data

import app.grove.core.Ask
import app.grove.core.Edit
import app.grove.core.Entry
import app.grove.core.Hlc
import app.grove.core.LIST
import app.grove.core.PairLink
import app.grove.core.Record
import app.grove.core.STEP
import app.grove.core.Snapshot
import app.grove.core.SyncStore
import app.grove.core.TASK
import app.grove.core.exchanged
import app.grove.core.inverse
import app.grove.core.merge
import app.grove.core.newDeviceId
import app.grove.core.outgoing
import app.grove.core.write
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * All records, in memory and in SQLite. Every change is saved in one transaction before the screens
 * see it. Methods without `suspend` block and belong on a background thread.
 */
class Repo(private val db: Db, private val vault: Vault) : SyncStore {
    private val lock = Any()
    private var entries: HashMap<String, Entry>? = null
    private lateinit var clock: Hlc
    private var cursor = ""
    private var askAll = false

    /** The last part of every stamp written here. Set once loaded. */
    lateinit var device: String
        private set

    private val snapFlow = MutableStateFlow<Snapshot?>(null)
    private val waitingFlow = MutableStateFlow(0)
    private val pairFlow = MutableStateFlow<PairLink?>(null)
    private val lostFlow = MutableStateFlow<Map<String, Entry>>(emptyMap())

    /** Null while loading. */
    val snapshot: StateFlow<Snapshot?> = snapFlow

    /** How many records still have to reach the Mac. */
    val waiting: StateFlow<Int> = waitingFlow
    val pair: StateFlow<PairLink?> = pairFlow

    /** Records with a value from the other device that lost and can still be chosen. */
    val lost: StateFlow<Map<String, Entry>> = lostFlow

    /** Called after every change; true when it was made on this phone. */
    var onChange: (local: Boolean) -> Unit = {}

    suspend fun load(): Snapshot = withContext(Dispatchers.IO) {
        synchronized(lock) { loaded() }
        snapFlow.value!!
    }

    private fun loaded(): HashMap<String, Entry> {
        entries?.let { return it }
        device = db.meta(DEVICE) ?: newDeviceId().also { db.save(emptyList(), mapOf(DEVICE to it)) }
        val all = db.load()
        clock = Hlc(device, all.values.flatMap { e -> e.record.f.values.map { it.t } }.maxOrNull())
        pairFlow.value = db.meta(PAIR)?.let(vault::open)?.let(PairLink::parse)
        cursor = db.meta(CURSOR) ?: ""
        entries = all
        publish(all)
        return all
    }

    private fun publish(all: Map<String, Entry>) {
        snapFlow.value = Snapshot(all.mapValues { it.value.record })
        waitingFlow.value = if (pairFlow.value == null) 0 else all.values.count { it.dirty }
        lostFlow.value = all.filterValues { it.lost.isNotEmpty() }
    }

    /** Saves [edits] together and returns the edits that undo them. */
    suspend fun apply(edits: List<Edit>): List<Edit> = change { edits }

    /** Like [apply], for edits that depend on what is stored now. */
    suspend fun change(make: Snapshot.() -> List<Edit>): List<Edit> = withContext(Dispatchers.IO) {
        val undo = synchronized(lock) {
            loaded()
            val now = snapFlow.value!!
            val edits = now.make()
            if (edits.isEmpty()) return@withContext emptyList()
            writeAll(edits)
            now.inverse(edits)
        }
        onChange(true)
        undo
    }

    private fun writeAll(edits: List<Edit>) {
        val all = loaded()
        val t = clock.next()
        val changed = LinkedHashMap<String, Entry>()
        for (e in edits) changed[e.id] = (changed[e.id] ?: all[e.id]).write(e, t)
        db.save(changed.values)
        all += changed
        publish(all)
    }

    // Sync

    override fun ask(withRecords: Boolean): Ask = synchronized(lock) {
        val all = loaded()
        Ask(if (askAll) "" else cursor, if (withRecords) outgoing(all) else emptyList())
    }

    override fun apply(ask: Ask, received: List<Record>, cursor: String, more: Boolean): Boolean {
        val changed: Boolean
        val again: Boolean
        synchronized(lock) {
            val all = loaded()
            received.forEach { r -> r.f.values.forEach { clock.observe(it.t) } }
            val out = exchanged(all, ask.records, received, ask.since, cursor)
            changed = out.any { (id, e) -> e.record != all[id]?.record || e.lost != all[id]?.lost }
            db.save(out.values, mapOf(CURSOR to cursor))
            this.cursor = cursor
            askAll = false
            all += out
            if (changed) publish(all) else if (out.isNotEmpty()) waitingFlow.value = all.values.count { it.dirty }
            again = more || all.values.any { it.dirty }
        }
        if (changed) onChange(false)
        return again
    }

    /** Next time, compare all records and not only news. Repairs what a restored backup made us miss. */
    fun askEverything() {
        synchronized(lock) { askAll = true }
    }

    /** Pair with a Mac, or stop with null. Either way everything counts as unsent again. */
    suspend fun setPair(link: PairLink?) = withContext(Dispatchers.IO) {
        synchronized(lock) {
            val all = loaded()
            val fresh = all.mapValues { it.value.unsent() }
            db.save(fresh.values, mapOf(PAIR to link?.toUri()?.let(vault::close), CURSOR to null))
            all += fresh
            cursor = ""
            pairFlow.value = link
            publish(all)
        }
    }

    /** Removes every task from this phone only. Unpair first, or the next exchange brings them back. */
    suspend fun erase() = withContext(Dispatchers.IO) {
        synchronized(lock) {
            val all = loaded()
            db.clear()
            all.clear()
            publish(all)
        }
        onChange(true)
    }

    // Export and import

    suspend fun export(): String {
        val snap = load()
        return JsonObject(
            mapOf(
                "app" to JsonPrimitive("grove"),
                "version" to JsonPrimitive(1),
                "records" to JsonArray(snap.records.values.sortedBy { it.id }.map { it.toJson() }),
            ),
        ).toString()
    }

    /** Merges a file made by [export]; returns how many tasks are new. Throws if it is not one. */
    suspend fun import(text: String): Int = withContext(Dispatchers.IO) {
        val root = Json.parseToJsonElement(text) as? JsonObject
        val list = root?.get("records") as? JsonArray
        require(list != null && list.size <= MAX_RECORDS) { "not a Grove file" }
        val limit = System.currentTimeMillis() + DAY_MS
        val records = list.map(Record::fromJson).onEach { r ->
            require(r.type in setOf(TASK, STEP, LIST) && r.f.values.all { Hlc.isValid(it.t) && Hlc.millis(it.t) < limit }) {
                "not a Grove file"
            }
        }
        val added = synchronized(lock) {
            val all = loaded()
            val before = snapFlow.value!!.tasks.size
            val out = LinkedHashMap<String, Entry>()
            for (r in records) {
                r.f.values.forEach { clock.observe(it.t) }
                val mine = out[r.id] ?: all[r.id]
                // Merged like a sync, but the Mac has not seen it: what was sent before stays as it was.
                out[r.id] = mine?.let { it.copy(record = merge(it.record, r).record) } ?: Entry(r)
            }
            db.save(out.values)
            all += out
            publish(all)
            snapFlow.value!!.tasks.size - before
        }
        onChange(true)
        added
    }

    private companion object {
        const val DEVICE = "device"
        const val PAIR = "pair"
        const val CURSOR = "cursor"
        const val MAX_RECORDS = 20_000
        const val DAY_MS = 86_400_000L
    }
}
