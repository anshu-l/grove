package app.grove.core

import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** What Repo does with SQLite, in memory. */
private class MemoryStore(device: String = "bbbbbbbb") : SyncStore {
    val entries = LinkedHashMap<String, Entry>()
    var cursor = ""
    private val clock = Hlc(device)

    @Synchronized
    fun write(edits: List<Edit>, t: String = clock.next()) = edits.forEach { entries[it.id] = entries[it.id].write(it, t) }

    @Synchronized
    override fun ask(withRecords: Boolean): Ask {
        val out = if (withRecords) outgoing(entries) else emptyList()
        return Ask(cursor, out)
    }

    @Synchronized
    override fun apply(ask: Ask, received: List<Record>, cursor: String, more: Boolean): Boolean {
        entries += exchanged(entries, ask.records, received, ask.since, cursor)
        this.cursor = cursor
        return more || entries.values.any { it.dirty }
    }

    @Synchronized
    fun snapshot() = Snapshot(entries.mapValues { it.value.record })
    fun titles() = snapshot().tasks.map { it.title }.toSet()
}

class SyncTest {
    @Test
    fun scripts() {
        val report = Report()
        for (s in fixture("sync")["scripts"].items) {
            val phones = mapOf("phone" to MemoryStore(), "phone2" to MemoryStore("cccccccc"))
            var made = ""
            fun write(step: JsonElement) {
                val phone = phones[step["on"].text] ?: return
                phone.write(listOf(Edit(step["id"].text!!, TASK, step["changes"] as JsonObject)), step["t"].text!!)
            }
            fun generate(i: Int, t: String) = Edit("g-%04d".format(i), TASK, mapOf("title" to json("Task $i"))).let { null.write(it, t).record }
            fun records(e: JsonElement?): List<Record> = if (e is JsonArray) e.map { it.record } else {
                (e["first"].text!!.substring(2).toInt()..e["last"].text!!.substring(2).toInt()).map { generate(it, made) }
            }
            for (step in s["steps"].items) when (step["do"].text) {
                "write" -> write(step)
                "generate" -> {
                    made = step["t"].text!!
                    phones[step["on"].text]?.let { p -> for (i in 1..step["count"].number) p.entries["g-%04d".format(i)] = Entry(generate(i, made)) }
                }
                "call" -> {
                    val phone = phones.getValue(step["phone"].text!!)
                    val ask = phone.ask(true)
                    report.check(s["why"], step["request"]["since"].text ?: "", ask.since)
                    report.check(s["why"], records(step["request"]["records"]), ask.records)
                    step["meanwhile"].items.forEach(::write)
                    val reply = step["reply"]
                    if (step["lost"] == null && reply != null) {
                        val again = phone.apply(ask, records(reply["records"]), reply["cursor"].text!!, reply["more"].yes)
                        report.check(s["why"], step["callAgain"].yes, again)
                    }
                }
            }
            for ((name, phone) in phones) {
                val end = s["end"][name] ?: continue
                report.check(s["why"], end["cursor"].text, phone.cursor)
                report.check(s["why"], end["waiting"].items.map { it.text }, phone.entries.values.filter { it.dirty }.map { it.record.id }.sorted())
                report.check(s["why"], records(end["records"]), phone.entries.values.map { it.record }.sortedBy { it.id })
                val notes = phone.entries.values.filter { it.lost.isNotEmpty() }
                    .associate { e -> e.record.id to JsonObject(e.lost.mapValues { JsonObject(mapOf("v" to it.value.v, "t" to json(it.value.t))) }) }
                report.check(s["why"], end["notes"], JsonObject(notes))
            }
        }
        report.done(80)
    }

    // Against the JavaScript stand-in for the Mac app, over real HTTP.

    private var mac: Process? = null
    private val lines = LinkedBlockingQueue<String>()

    @After
    fun stop() {
        mac?.destroy()
    }

    private fun startMac(): PairLink {
        val script = File(System.getProperty("grove.mac"))
        val process = try {
            ProcessBuilder("node", script.path, "--seed").redirectErrorStream(true).apply { environment()["PORT"] = "0" }.start()
        } catch (_: IOException) {
            null
        }
        assumeTrue("needs node", process != null)
        mac = process
        thread(isDaemon = true) { process!!.inputStream.bufferedReader().forEachLine(lines::add) }
        while (true) {
            val line = checkNotNull(lines.poll(10, TimeUnit.SECONDS)) { "the stand-in did not start" }
            PairLink.parse(line)?.let { return it }
        }
    }

    private fun tell(command: String) = mac!!.outputStream.run {
        write("$command\n".toByteArray())
        flush()
    }

    private fun engine(pair: PairLink, store: MemoryStore, link: Link = link(pair)) = SyncEngine(Keys(pair.secret), link, store, "Test phone", "bbbbbbbb")
    private fun link(pair: PairLink) = HttpLink(Endpoint(InetAddress.getLoopbackAddress(), pair.port!!))

    @Test
    fun `changes made apart meet on both sides`() {
        val pair = startMac()
        tell("add Water the plants")
        val phone = MemoryStore()
        val now = java.time.Instant.now()
        phone.write(phone.snapshot().add((1..450).map { Draft("Phone task $it") }, now, null))
        val engine = engine(pair, phone)
        for (i in 1..20) if (!engine.exchange() && "Water the plants" !in phone.titles()) Thread.sleep(100)
        assertEquals(454, phone.titles().size) // three were there from the start
        assertFalse(phone.entries.values.any { it.dirty })

        val other = MemoryStore("cccccccc")
        assertTrue(SyncEngine(Keys(pair.secret), link(pair), other, "Second", "cccccccc").exchange())
        assertEquals(phone.titles(), other.titles())
    }

    @Test
    fun `a held call is answered at once by a change on the Mac, and can be cancelled`() {
        val pair = startMac()
        val phone = MemoryStore()
        val link = link(pair)
        val engine = engine(pair, phone, link)
        engine.exchange()
        thread { Thread.sleep(600); tell("add From the Mac") }
        val began = System.nanoTime()
        assertTrue(engine.exchange(wait = 20))
        val took = (System.nanoTime() - began) / 1_000_000
        assertTrue("From the Mac" in phone.titles())
        assertTrue("took $took ms", took in 500..5_000)

        thread { Thread.sleep(300); link.cancel() }
        assertThrows(IOException::class.java) { engine.exchange(wait = 20) }
    }

    @Test
    fun `another secret is not our Mac`() {
        val pair = startMac()
        val stranger = PairLink(randomBytes(32), emptyList(), pair.port, "x")
        assertThrows(NotOurMac::class.java) { engine(stranger, MemoryStore()).exchange() }
    }

    @Test
    fun `odd ids are refused`() {
        fun read(id: String) = Record.parse("""{"id":${json(id)},"type":"task","f":{}}""")
        assertEquals("a:2026-12-27/x", read("a:2026-12-27/x").id)
        for (bad in listOf("", "a\nb", "a\u0000", "\u007f", "x".repeat(301))) assertThrows(IllegalArgumentException::class.java) { read(bad) }
    }

    @Test
    fun `only local addresses`() {
        fun near(s: String) = isNearby(InetAddress.getByName(s))
        for (a in listOf("10.1.2.3", "172.20.10.1", "192.168.1.4", "169.254.3.3", "127.0.0.1", "::1", "fe80::1", "fd12::3")) assertTrue(a, near(a))
        for (a in listOf("8.8.8.8", "172.32.0.1", "100.64.0.1", "0.0.0.0", "224.0.0.251", "2001:4860:4860::8888")) assertFalse(a, near(a))
        assertThrows(IOException::class.java) { HttpLink(Endpoint(InetAddress.getByName("8.8.8.8"), 80)).post("/", "", 0, 100) }
    }
}
