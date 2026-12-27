package app.grove

import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import androidx.test.core.app.ApplicationProvider
import app.grove.core.Ask
import app.grove.core.Draft
import app.grove.core.Edit
import app.grove.core.Field
import app.grove.core.PairLink
import app.grove.core.Record
import app.grove.core.Repeat
import app.grove.core.Reminder
import app.grove.core.TASK
import app.grove.core.add
import app.grove.core.TaskColor
import app.grove.core.color
import app.grove.core.complete
import app.grove.core.delete
import app.grove.core.done
import app.grove.core.editTask
import app.grove.core.forLater
import app.grove.core.json
import app.grove.core.reopen
import app.grove.core.start
import app.grove.core.snooze
import app.grove.core.title
import app.grove.data.Db
import app.grove.data.NewerStore
import app.grove.data.Settings
import app.grove.data.Repo
import app.grove.widget.LargeWidget
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = TestApp::class, sdk = [35])
class RepoTest {
    private val app = ApplicationProvider.getApplicationContext<TestApp>()
    private val pair = PairLink(ByteArray(32) { it.toByte() }, listOf("192.168.1.20"), 47800, "Study Mac")

    private fun open() = Repo(Db(app, "test.db"), app.vault())
    private fun Repo.task(id: String) = snapshot.value!!.task(id)
    private fun remote(id: String, title: String, t: String, b: String = "") = Record(id, TASK, mapOf("title" to Field(json(title), t, b)))

    @Test
    fun `everything is still there after a restart`() = runBlocking {
        val first = open()
        first.load()
        first.setPair(pair)
        first.apply(listOf(Edit("a", TASK, mapOf("title" to json("Buy milk")))))
        first.apply(first.ask(true), emptyList(), "e1:7", false)
        first.apply(listOf(Edit("b", TASK, mapOf("title" to json("Later")))))

        val second = open()
        assertEquals("Buy milk", second.load().task("a")?.title)
        assertEquals("Study Mac", second.pair.value?.name)
        assertEquals(1, second.waiting.value)
        val ask = second.ask(true)
        assertEquals("e1:7", ask.since)
        assertEquals(listOf("b"), ask.records.map { it.id })
    }

    /** What Grove 1.0 wrote, without the colour and order that came later. */
    @Test
    fun `the file of the first version opens with everything in it`() = runBlocking {
        app.openOrCreateDatabase("test.db", 0, null).use { db ->
            db.execSQL("CREATE TABLE record (id TEXT PRIMARY KEY, json TEXT NOT NULL, known TEXT NOT NULL, lost TEXT NOT NULL) WITHOUT ROWID")
            db.execSQL("CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID")
            val t = "000001a2b3c4d-0000-phone"
            val record = Record("old", TASK, mapOf("title" to Field(json("Buy milk"), t, ""), "deadline" to Field(json("2026-12-30"), t, "")))
            db.execSQL("INSERT INTO record VALUES (?, ?, '{}', '{}')", arrayOf("old", record.toJson().toString()))
            db.version = 1
        }
        val repo = open()
        assertEquals("Buy milk", repo.load().task("old")?.title)
        assertNull(repo.task("old")?.color)
        repo.apply(listOf(Edit("old", TASK, mapOf("color" to json("red")))))
        assertEquals(TaskColor.Red, open().load().task("old")?.color)
    }

    @Test
    fun `an edit made during a call stays waiting`() = runBlocking {
        val r = open()
        r.load()
        r.setPair(pair)
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("One")))))
        val ask = r.ask(true)
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("Two")))))
        assertTrue(r.apply(ask, emptyList(), "e1:1", false))
        assertEquals(1, r.waiting.value)
        assertEquals("Two", r.ask(true).records.single().title)
    }

    @Test
    fun `a losing title can still be chosen, also after a restart`() = runBlocking {
        val r = open()
        r.load()
        r.setPair(pair)
        r.apply(r.ask(true), listOf(remote("a", "Report", "1766800000001-0000-aaaaaaaa")), "e1:1", false)
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("Mine")))))
        val late = System.currentTimeMillis() + 5_000
        r.apply(r.ask(true), listOf(remote("a", "Theirs", "$late-0000-aaaaaaaa", "1766800000001-0000-aaaaaaaa")), "e1:3", false)
        assertEquals("Theirs", r.task("a")?.title)
        val again = open()
        again.load()
        assertEquals(json("Mine"), again.lost.value["a"]?.lost?.get("title")?.v)
        again.apply(listOf(Edit("a", TASK, mapOf("title" to json("Mine")))))
        assertTrue(again.lost.value.isEmpty())
        // Written after a stamp from the future, it must still win.
        assertTrue(again.snapshot.value!!.records.getValue("a").f.getValue("title").t > "$late")
    }

    @Test
    fun `once a day everything is compared`() = runBlocking {
        val r = open()
        r.load()
        r.setPair(pair)
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("One")))))
        r.apply(r.ask(true), emptyList(), "e1:1", false)
        assertTrue(r.ask(true).records.isEmpty())
        r.askEverything()
        val ask = r.ask(false)
        assertEquals("", ask.since)
        assertTrue(r.apply(ask, emptyList(), "e1:1", false))
        assertEquals(Ask("e1:1", listOf(r.snapshot.value!!.records.getValue("a"))), r.ask(true))
    }

    @Test
    fun `undo restores the same record, and the next occurrence goes`() = runBlocking {
        val r = open()
        val now = LocalDateTime.now()
        val edits = r.load().add(listOf(Draft("Gym", start = "${now.toLocalDate()}T07:00", repeat = Repeat("day"))), Instant.now(), 10)
        r.apply(edits)
        val id = edits.single().id
        val undo = r.change { complete(id, now, Instant.now()) }
        assertNotNull(r.task(id)?.done)
        assertEquals("${now.toLocalDate().plusDays(1)}T07:00", r.snapshot.value!!.open.single().start)
        r.apply(undo)
        assertNull(r.task(id)?.done)
        assertEquals(listOf(id), r.snapshot.value!!.open.map { it.id })
    }

    @Test
    fun `an edited next occurrence stays, and an old one from the history touches nothing else`() = runBlocking {
        val repo = open()
        repo.load()
        val day = LocalDate.now()
        fun done(id: String) = runBlocking { repo.change { complete(id, LocalDateTime.now(), Instant.now()) } }
        fun openIds() = repo.snapshot.value!!.open.map { it.id }.toSet()
        repo.change { add(listOf(Draft("Gym", start = "$day", repeat = Repeat("day"))), Instant.now(), null) }
        val first = openIds().single()
        done(first)
        val second = openIds().single()
        repo.change { reopen(first) }
        assertEquals(setOf(first), openIds())

        // Its place in the list is not an edit of the task.
        done(first)
        repo.apply(listOf(Edit(second, TASK, mapOf("order" to json(2048)))))
        repo.change { reopen(first) }
        assertEquals(setOf(first), openIds())

        done(first)
        assertEquals(setOf(second), openIds())
        repo.apply(listOf(Edit(second, TASK, mapOf("notes" to json("Leg day")))))
        repo.change { reopen(first) }
        assertEquals(setOf(first, second), openIds())

        done(first)
        done(second)
        val third = openIds().single()
        repo.change { reopen(first) }
        assertEquals(setOf(first, third), openIds())
    }

    @Test
    fun `taking the date away is never meant for the later ones`() = runBlocking {
        val repo = open()
        repo.load()
        repo.change { add(listOf(Draft("Gym", start = "${LocalDate.now()}", repeat = Repeat("day"))), Instant.now(), null) }
        val gym = repo.snapshot.value!!.open.single()
        val none = mapOf("start" to kotlinx.serialization.json.JsonNull)
        assertEquals(emptyMap<String, Any>(), forLater(gym, none))
        assertEquals(setOf("title"), forLater(gym, none + ("title" to json("Run"))).keys)
        // With a deadline left, the series goes on without a start.
        assertEquals(setOf("start", "deadline"), forLater(gym, none + ("deadline" to json("${LocalDate.now()}"))).keys)
        repo.apply(listOf(editTask(gym, none, onlyThis = true)))
        repo.change { complete(gym.id, LocalDateTime.now(), Instant.now()) }
        assertEquals("${LocalDate.now().plusDays(1)}", repo.snapshot.value!!.open.single().start)
    }

    @Test
    fun `only this one keeps the series as it was`() = runBlocking {
        val r = open()
        val today = LocalDate.now()
        val edits = r.load().add(listOf(Draft("Gym", start = "${today}T07:00", repeat = Repeat("day"))), Instant.now(), null)
        r.apply(edits)
        val id = edits.single().id
        r.change { listOf(editTask(task(id)!!, mapOf("start" to json("${today}T09:00"), "title" to json("Gym late")), onlyThis = true)) }
        r.change { delete(id, today) }
        val next = r.snapshot.value!!.open.single()
        assertEquals("Gym" to "${today.plusDays(1)}T07:00", next.title to next.start)
    }

    @Test
    fun `export and import add nothing twice, and keep the secret out`() = runBlocking {
        val r = open()
        r.load()
        r.setPair(pair)
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("Buy milk")))))
        val file = r.export()
        assertFalse(file.contains("AAECAwQF"))
        assertEquals(0, r.import(file))
        r.erase()
        assertEquals(1, r.import(file))
        assertThrows(IllegalArgumentException::class.java) { runBlocking { r.import("{\"app\":\"grove\",\"records\":[{\"id\":\"x\"}]}") } }
        assertThrows(IllegalArgumentException::class.java) { runBlocking { r.import("not json") } }
        Unit
    }

    @Test
    fun `a row that cannot be read is left alone, and the rest still opens`() = runBlocking {
        val r = open()
        r.load()
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("Good")))))
        val db = Db(app, "test.db")
        for ((id, bad) in listOf("b" to "{not json", "c" to "{\"id\":\"c\"}", "d" to "[]"))
            db.writableDatabase.execSQL("INSERT INTO record VALUES(?, ?, '{}', '{}')", arrayOf(id, bad))
        val again = open()
        assertEquals(listOf("Good"), again.load().open.map { it.title })
        again.apply(listOf(Edit("e", TASK, mapOf("title" to json("New")))))
        db.readableDatabase.rawQuery("SELECT count(*) FROM record", null).use { it.moveToFirst(); assertEquals(5, it.getInt(0)) }
    }

    @Test
    fun `a damaged file is set aside and never deleted`() = runBlocking {
        val file = app.getDatabasePath("damaged.db")
        file.parentFile!!.mkdirs()
        val junk = ByteArray(9_000) { (it * 31).toByte() }
        file.writeBytes(junk)
        var told = 0
        val r = Repo(Db(app, "damaged.db") { told++ }, app.vault())
        r.load()
        r.apply(listOf(Edit("a", TASK, mapOf("title" to json("New start")))))
        assertEquals(1, told)
        val kept = file.parentFile!!.listFiles()!!.single { it.name.startsWith("damaged.db-damaged-") }
        assertTrue(junk.contentEquals(kept.readBytes()))
        assertEquals(listOf("New start"), Repo(Db(app, "damaged.db"), app.vault()).load().open.map { it.title })
    }

    @Test
    fun `a file from a newer version is refused and not changed`() = runBlocking {
        val db = Db(app, "newer.db")
        db.writableDatabase.version = 9
        db.close()
        assertThrows(NewerStore::class.java) { runBlocking { Repo(Db(app, "newer.db"), app.vault()).load() } }
        android.database.sqlite.SQLiteDatabase.openDatabase(app.getDatabasePath("newer.db").path, null, 0).use { assertEquals(9, it.version) }
    }

    @Test
    fun `buttons of an old notification do not bring an erased task back`() = runBlocking {
        val r = open()
        r.load()
        assertTrue(r.change { snooze("gone", Instant.now()) }.isEmpty())
        assertTrue(r.change { complete("gone", LocalDateTime.now(), Instant.now()) }.isEmpty())
        assertTrue(r.snapshot.value!!.records.isEmpty())
    }

    @Test
    fun `only Grove itself can start listening`() {
        assertEquals(app.settings.speakKey, MainActivity.speak(app).getStringExtra("key"))
        assertEquals(app.settings.speakKey, Settings(app).speakKey)
        val main = org.robolectric.Robolectric.buildActivity(MainActivity::class.java)
        val route = MainActivity::class.java.getDeclaredMethod("route", android.content.Intent::class.java).apply { isAccessible = true }
        assertEquals("voice", route.invoke(main.get(), MainActivity.speak(app)))
        val stranger = android.content.Intent(app, MainActivity::class.java).setAction(MainActivity.SPEAK)
        assertEquals("today", route.invoke(main.get(), stranger))
        val link = android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("grove://voice"))
        assertTrue(route.invoke(main.get(), link).toString().startsWith("pair"))
    }

    @Test
    fun `a reminder that is due this minute sounds once, whatever is saved meanwhile`() = runBlocking {
        val notices = app.getSystemService(NotificationManager::class.java)
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        app.repo.load()
        val soon = LocalDateTime.now().plusMinutes(10)
        val at = "%tF".format(soon) + "T%02d:%02d".format(soon.hour, soon.minute)
        // Everything up to now is handled, then a change is saved whose reminder fell due some seconds ago.
        app.alerts.refresh()
        app.repo.apply(listOf(Edit("a", TASK, mapOf("title" to json("Call Mum"), "start" to json(at), "reminders" to json(listOf(Reminder("start", 10)))))))
        app.alerts.refresh()
        assertEquals("Call Mum", shadowOf(notices.activeNotifications.single().notification).contentTitle)
        notices.cancelAll()
        app.repo.apply(listOf(Edit("a", TASK, mapOf("notes" to json("Birthday")))))
        app.alerts.refresh()
        assertEquals(0, notices.activeNotifications.size)
    }

    @Test
    fun `an old reminder stays silent and the next one gets an alarm`() = runBlocking {
        val notices = app.getSystemService(NotificationManager::class.java)
        val soon = LocalDateTime.now().plusMinutes(10)
        val text = "%tF".format(soon) + "T%02d:%02d".format(soon.hour, soon.minute)
        app.repo.load()
        app.settings.update { it.copy(alertedUpTo = System.currentTimeMillis() - 120_000) }
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        app.repo.apply(listOf(Edit("a", TASK, mapOf("title" to json("Call Mum"), "start" to json(text), "reminders" to json(listOf(Reminder("start", 15), Reminder("start", 2)))))))
        // Written after the moment it was due, so it stays silent.
        app.alerts.refresh()
        assertEquals(0, shadowOf(notices).size())
        assertNotNull(shadowOf(app.getSystemService(android.app.AlarmManager::class.java)).scheduledAlarms.firstOrNull())
    }

    @Test
    fun `ticking on the widget finishes the task and undo brings it back`() = runBlocking {
        app.repo.load()
        val manager = AppWidgetManager.getInstance(app)
        val id = shadowOf(manager).createWidget(LargeWidget::class.java, R.layout.widget)
        assertEquals(listOf(id), manager.getAppWidgetIds(ComponentName(app, LargeWidget::class.java)).toList())
        app.repo.apply(listOf(Edit("a", TASK, mapOf("title" to json("Pay the fee"), "deadline" to json(LocalDate.now().toString())))))
        app.widgets.refresh()
        val view = shadowOf(manager).getViewFor(id)
        assertEquals("Pay the fee", view.findViewById<android.widget.TextView>(R.id.title).text.toString())
        app.widgets.tick("a")
        assertNotNull(app.repo.snapshot.value!!.task("a")?.done)
        assertEquals("Pay the fee", shadowOf(manager).getViewFor(id).findViewById<android.widget.TextView>(R.id.title).text.toString())
        app.widgets.undo("a")
        assertNull(app.repo.snapshot.value!!.task("a")?.done)
    }
}
