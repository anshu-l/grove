package app.grove

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.test.core.app.ApplicationProvider
import app.grove.core.Draft
import app.grove.core.Edit
import app.grove.core.Endpoint
import app.grove.core.HttpLink
import app.grove.core.Keys
import app.grove.core.PairLink
import app.grove.core.Record
import app.grove.core.Repeat
import app.grove.core.Snapshot
import app.grove.core.SyncEngine
import app.grove.core.TASK
import app.grove.core.TaskColor
import app.grove.core.add
import app.grove.core.color
import app.grove.core.deadlines
import app.grove.core.drag
import app.grove.core.complete
import app.grove.core.delete
import app.grove.core.done
import app.grove.core.json
import app.grove.core.start
import app.grove.core.title
import app.grove.data.Db
import app.grove.data.Repo
import java.io.BufferedReader
import java.io.File
import java.net.InetAddress
import java.net.Proxy
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.shadows.ShadowNetworkCapabilities

/** The real phone code against the real Mac app. Skipped unless started by crosstest/run.sh. */
@RunWith(RobolectricTestRunner::class)
@Config(application = TestApp::class, sdk = [35])
class RealMacTest {
    private val app = ApplicationProvider.getApplicationContext<TestApp>()
    private val secret = ByteArray(32) { (it * 7 + 3).toByte() }
    private val home by lazy { File(System.getenv("GROVE_WORK"), "home-${System.nanoTime()}").apply { mkdirs() } }
    private val own by lazy { Repo(Db(app, "cross.db"), app.vault()) }

    /** True when the app itself does the syncing, not the test. */
    private var whole = false
    private val phone get() = if (whole) app.repo else own
    private val started = ArrayList<Process>()

    @After
    fun stop() = started.forEach { it.destroy(); it.waitFor(5, TimeUnit.SECONDS) }

    // The Mac: its own code edits the task file while the app is closed, and the app itself answers the phone.

    private inner class Side {
        private val process = ProcessBuilder(System.getenv("GROVE_MAC_SIDE"), home.path).redirectErrorStream(true).start().also { started += it }
        val out: BufferedReader = process.inputStream.bufferedReader()

        fun tell(vararg words: String): String {
            process.outputStream.run { write((words.joinToString("\t") + "\n").toByteArray()); flush() }
            val answer = out.readLine() ?: error("the Mac side stopped at ${words.toList()}")
            check(answer.substringBefore('\t') in setOf("ok", "port", "dump")) { "$answer at ${words.toList()}" }
            return answer
        }

        fun quit() {
            process.outputStream.run { write("quit\n".toByteArray()); flush() }
            assertTrue(process.waitFor(5, TimeUnit.SECONDS))
        }
    }

    private fun <T> closedMac(block: Side.() -> T): T = Side().run { block().also { quit() } }

    private fun <T> openMac(block: (port: Int) -> T): T {
        val process = ProcessBuilder(System.getenv("GROVE_MAC_APP")).redirectErrorStream(true).redirectOutput(File(home, "app.log")).apply {
            environment()["GROVE_HOME"] = home.path
            environment()["GROVE_LOOPBACK"] = "1"
        }.start().also { started += it }
        try {
            repeat(100) {
                assertTrue("the Mac app stopped by itself", process.isAlive)
                val ports = ProcessBuilder("lsof", "-nP", "-a", "-p", "${Process::class.java.getMethod("pid").invoke(process)}", "-iTCP", "-sTCP:LISTEN", "-Fn").start().inputStream.bufferedReader().readLines()
                val names = ports.filter { it.startsWith("n") }
                assertTrue("only this Mac may reach it: $names", names.all { it.startsWith("n127.0.0.1:") })
                names.firstOrNull()?.let { return block(it.substringAfterLast(':').toInt()) }
                Thread.sleep(100)
            }
            error("the Mac app does not listen")
        } finally {
            process.destroy()
            assertTrue(process.waitFor(10, TimeUnit.SECONDS))
        }
    }

    private fun engine(port: Int) = SyncEngine(Keys(secret), HttpLink(Endpoint(InetAddress.getLoopbackAddress(), port)), phone, "Test phone", phone.device)

    /** What the app does when it finds the Mac: exchange until nothing waits. */
    private fun sync() = openMac<Unit> { port ->
        val engine = engine(port)
        repeat(10) { engine.exchange(); if (phone.waiting.value == 0 && it > 0) return@openMac }
        error("still ${phone.waiting.value} waiting")
    }

    private val snap: Snapshot get() = phone.snapshot.value!!
    private fun Snapshot.named(title: String): Record = open.first { it.title == title }
    private fun edit(title: String, vararg f: Pair<String, JsonElement>) = runBlocking { phone.apply(listOf(Edit(snap.named(title).id, TASK, f.toMap()))) }
    private fun addHere(vararg d: Draft) = runBlocking { phone.change { add(d.toList(), Instant.now(), null) } }

    private fun JsonObject.texts(name: String) = getValue(name).jsonArray.map { it.jsonPrimitive.content }.toSet()

    /** Every record with every stamp, and the list a person sees, must be the same on both. Returns the Mac's notes of lost values. */
    private fun assertSame(): Set<String> {
        val mac = Json.parseToJsonElement(closedMac { tell("dump") }.substringAfter("dump\t")).jsonObject
        val theirs = mac.getValue("records").jsonArray.map(Record::fromJson).associateBy { it.id }
        val mine = snap.records
        assertEquals(mine.keys, theirs.keys)
        for ((id, r) in mine) assertEquals(r, theirs[id])
        assertEquals(snap.open.map { it.id }.toSet(), mac.texts("open"))
        // The Deadlines list, in the same order.
        assertEquals(snap.deadlines().map { it.id }, mac.getValue("list").jsonArray.map { it.jsonPrimitive.content })
        return mac.texts("notes")
    }

    @Test
    fun `everything done apart is the same on both after meeting`() {
        assumeTrue("start with crosstest/run.sh", System.getenv("GROVE_MAC_SIDE") != null)
        val today = LocalDate.now()
        File(home, "test-key").writeBytes(secret)
        runBlocking { phone.load() }

        // Tasks on both before they ever met.
        closedMac {
            tell("meta", "welcomed", "1")
            tell("meta", "settings", """{"widgetShown":false,"keyCode":80,"keyMods":6912}""")
            tell("add", "Buy milk")
            tell("add", "Report", "${today.plusDays(2)}T18:00", "", "College")
            tell("step", "Report", "Check the results")
            tell("add", "Gym", "${today}T07:00", """{"every":"day","n":1}""")
            tell("add", "Book tickets")
        }
        addHere(Draft("Call Mum", start = "${today}T20:00"), Draft("Read chapter 4", list = "Books"), Draft("Stretch", start = "${today}T06:30", repeat = Repeat("day")))
        runBlocking { phone.setPair(PairLink(secret, emptyList(), null, "Test Mac")) }
        sync()
        assertEquals(emptySet<String>(), assertSame())
        assertEquals(setOf("Buy milk", "Report", "Gym", "Book tickets", "Call Mum", "Read chapter 4", "Stretch"), snap.open.map { it.title }.toSet())

        // Apart: both add, edit, delete and undo, complete, and change the same title.
        closedMac {
            tell("add", "Added on the Mac")
            tell("set", "Report", """{"deadline":"${today.plusDays(3)}"}""")
            tell("set", "Buy milk", """{"title":"Buy milk and eggs"}""")
            tell("deleteThenUndo", "Read chapter 4")
            tell("delete", "Book tickets")
            tell("done", "Gym")
            tell("done", "Stretch")
        }
        Thread.sleep(20) // The phone writes last, so its title wins.
        addHere(Draft("Added on the phone"))
        edit("Report", "notes" to json("Results first"))
        edit("Buy milk", "title" to json("Buy oat milk"))
        runBlocking {
            val undo = phone.change { delete(named("Call Mum").id, today) }
            assertTrue(snap.open.none { it.title == "Call Mum" })
            phone.apply(undo)
            for (name in listOf("Gym", "Stretch")) phone.change { complete(named(name).id, LocalDateTime.now(), Instant.now()) }
        }
        assertTrue(phone.waiting.value > 0)
        sync()
        val notes = assertSame()

        val open = snap.open
        assertEquals(
            listOf("Added on the Mac", "Added on the phone", "Buy oat milk", "Call Mum", "Gym", "Read chapter 4", "Report", "Stretch"),
            open.map { it.title }.sorted(),
        )
        // Completed on both, yet one next occurrence of each.
        assertEquals("${today.plusDays(1)}T07:00", snap.named("Gym").start)
        assertEquals("${today.plusDays(1)}T06:30", snap.named("Stretch").start)
        assertEquals(2, snap.tasks.count { it.done != null })
        // Edits to different fields both stay.
        val report = snap.named("Report")
        assertEquals("Results first" to "${today.plusDays(3)}", report.f["notes"]?.v?.jsonPrimitive?.content to report.f["deadline"]?.v?.jsonPrimitive?.content)
        // The title that lost can still be chosen, on at least one of them.
        val milk = snap.named("Buy oat milk").id
        val here = phone.lost.value[milk]?.lost?.get("title")?.v
        assertTrue("$here / $notes", here == json("Buy milk and eggs") || "$milk title \"Buy milk and eggs\"" in notes)

        // Colours and an order made by hand cross in both directions.
        closedMac { tell("set", "Gym", """{"color":"blue"}""") }
        edit("Report", "color" to json("red"))
        val rows = snap.deadlines().map { it.id }
        runBlocking { phone.change { drag(rows, named("Report").id, 0) } }
        sync()
        assertSame()
        assertEquals(TaskColor.Blue to TaskColor.Red, snap.named("Gym").color to snap.named("Report").color)
        assertEquals(listOf(snap.named("Report").id) + rows.filter { it != snap.named("Report").id }, snap.deadlines().map { it.id })

        // Nothing changes by meeting again.
        val before = snap.records
        sync()
        assertSame()
        assertEquals(before, snap.records)
    }

    private fun wifi(there: Boolean) {
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val network = ShadowNetwork.newInstance(77)
        shadowOf(manager).run {
            clearAllNetworks()
            if (there) {
                addNetwork(network, null)
                setNetworkCapabilities(network, ShadowNetworkCapabilities.newInstance().also { shadowOf(it).addTransportType(NetworkCapabilities.TRANSPORT_WIFI) })
            }
            for (c in networkCallbacks.toList()) if (there) c.onAvailable(network) else c.onLost(network)
        }
    }

    private fun waitFor(what: String, seconds: Int, yes: () -> Boolean): Long {
        val from = System.nanoTime()
        while (!yes()) {
            if (System.nanoTime() - from > seconds * 1_000_000_000L) error("$what: not within $seconds s")
            Thread.sleep(50)
        }
        return (System.nanoTime() - from) / 1_000_000
    }

    /**
     * The app's own background sync, with no screen and no hint from anyone. Bonjour does not exist here, so this is
     * the harder case: the phone has to notice by itself that the Mac answers again.
     */
    @Test
    fun `a Mac that was closed is found again soon after it opens`() {
        assumeTrue("start with crosstest/run.sh", System.getenv("GROVE_MAC_SIDE") != null)
        whole = true
        File(home, "test-key").writeBytes(secret)
        closedMac {
            tell("meta", "welcomed", "1")
            tell("meta", "settings", """{"widgetShown":false,"keyCode":80,"keyMods":6912}""")
            tell("add", "From before")
        }
        wifi(true)
        runBlocking { app.repo.load() }
        openMac { port ->
            runBlocking { app.sync.pair(PairLink(secret, listOf("127.0.0.1"), port, "Test Mac")) }
            app.sync.open = { _, url -> url.openConnection(Proxy.NO_PROXY) } // Going through a certain network needs a real phone.
            app.scope.launch { app.sync.hold(screen = false) }
            waitFor("first sync", 30) { snap.open.any { it.title == "From before" } && phone.waiting.value == 0 }
        }

        // Quit for long enough that a phone which tries less and less often would be far from its next try.
        val closed = System.nanoTime()
        addHere(Draft("Added on the phone while the Mac was closed"))
        closedMac { tell("add", "Added on the Mac while it was closed") }
        Thread.sleep(maxOf(0, 95_000 - (System.nanoTime() - closed) / 1_000_000))
        openMac<Unit> {
            val took = waitFor("after reopening", 90) { snap.open.any { it.title == "Added on the Mac while it was closed" } && phone.waiting.value == 0 }
            println("Reopened Mac: both ways after $took ms")
            assertTrue("took $took ms", took < 30_000)
        }
        assertSame()
        assertEquals(3, snap.open.size)

        // Out of the Wi-Fi, the Mac stays open, and back.
        wifi(false)
        addHere(Draft("Added away from home"))
        openMac<Unit> {
            Thread.sleep(3_000)
            assertEquals(1, phone.waiting.value)
            wifi(true)
            val took = waitFor("after rejoining", 90) { phone.waiting.value == 0 }
            println("Back on the Wi-Fi: after $took ms")
            assertTrue("took $took ms", took < 30_000)
        }
        assertSame()
    }

    @Test
    fun `a change on the Mac reaches a waiting phone at once`() {
        assumeTrue("start with crosstest/run.sh", System.getenv("GROVE_MAC_SIDE") != null)
        File(home, "test-key").writeBytes(secret)
        runBlocking { phone.load(); phone.setPair(PairLink(secret, emptyList(), null, "Test Mac")) }
        val mac = Side()
        val engine = engine(mac.tell("serve").substringAfter("port\t").toInt())
        engine.exchange()
        var sent = 0L
        thread { Thread.sleep(500); sent = System.nanoTime(); mac.tell("add", "Now") }
        engine.exchange(wait = 20)
        val took = (System.nanoTime() - sent) / 1_000_000
        assertNotNull(snap.open.firstOrNull { it.title == "Now" })
        assertTrue("took $took ms", sent > 0 && took < 1_000)
        println("Mac to phone: $took ms")
        mac.quit()
    }
}
