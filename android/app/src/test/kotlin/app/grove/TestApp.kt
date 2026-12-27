package app.grove

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import androidx.activity.ComponentActivity
import androidx.work.Configuration
import app.grove.core.Edit
import app.grove.core.LIST
import app.grove.core.Reminder
import app.grove.core.Repeat
import app.grove.core.STEP
import app.grove.core.TASK
import app.grove.core.json
import app.grove.core.utc
import app.grove.data.Vault
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.SimpleTimeZone
import java.util.TimeZone
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.robolectric.Shadows
import kotlinx.serialization.json.JsonElement

/** The app as it is, without the phone's secure hardware. */
class TestApp : GroveApp(), Configuration.Provider {
    // Robolectric creates the application before the provider that would start WorkManager.
    override val workManagerConfiguration = Configuration.Builder().build()

    /** The empty screen that tests draw on. It is made known here, so that no build of the app contains it. */
    override fun onCreate() {
        super.onCreate()
        val packages = Shadows.shadowOf(packageManager)
        val name = ComponentName(this, ComponentActivity::class.java)
        packages.addActivityIfNotPresent(name)
        packages.addIntentFilterForActivity(name, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
    }

    /** Nothing may run on into the next test. */
    override fun onTerminate() {
        runBlocking { withTimeoutOrNull(3_000) { scope.coroutineContext.job.cancelAndJoin() } }
        super.onTerminate()
    }

    override fun vault() = object : Vault {
        override fun close(text: String) = text
        override fun open(sealed: String) = sealed
    }
}

/** Puts this process in a time zone where it is a little after 10 in the morning. */
fun morning() {
    val utc = Instant.now().atOffset(ZoneOffset.UTC)
    val minutes = 10 * 60 + 5 - (utc.hour * 60 + utc.minute)
    TimeZone.setDefault(SimpleTimeZone(minutes * 60_000, "GMT" + (if (minutes < 0) "-" else "+") + "%02d:%02d".format(Math.abs(minutes) / 60, Math.abs(minutes) % 60)))
}

/** An ordinary day. */
fun GroveApp.seed() = runBlocking {
    settings.update { it.copy(welcomed = true) }
    val d = LocalDate.now()
    fun task(id: String, title: String, vararg f: Pair<String, JsonElement>) =
        Edit(id, TASK, mapOf("title" to json(title), "created" to json(utc(Instant.now()))) + f)
    fun list(id: String, name: String, rank: Int) = Edit(id, LIST, mapOf("name" to json(name), "rank" to json(rank)))
    repo.apply(
        listOf(
            list("college", "College", 1), list("home", "Home", 2),
            task("report", "Submit the deep learning report", "start" to json("${d}T11:00"), "duration" to json(90), "deadline" to json("${d}T18:00"), "prio" to json(1), "color" to json("red"), "list" to json("college"), "notes" to json("Results table first, then the discussion."), "reminders" to json(listOf(Reminder("start", 10), Reminder("deadline", 60)))),
            Edit("report/a", STEP, mapOf("task" to json("report"), "title" to json("Check the results table"), "rank" to json(1), "done" to json(utc(Instant.now())))),
            Edit("report/b", STEP, mapOf("task" to json("report"), "title" to json("Write the discussion"), "rank" to json(2))),
            Edit("report/c", STEP, mapOf("task" to json("report"), "title" to json("Export as PDF"), "rank" to json(3))),
            task("call", "Call the dentist", "start" to json("${d}T14:30"), "duration" to json(15)),
            task("fee", "Pay the hostel fee", "deadline" to json("${d}T17:00"), "list" to json("college")),
            task("gym", "Gym", "start" to json("${d}T19:00"), "duration" to json(60), "repeat" to Repeat("week", days = listOf(1, 3, 5, 7)).toJson(), "series" to json("gym")),
            task("milk", "Buy milk and fruit", "start" to json("$d"), "list" to json("home"), "rank" to json(1)),
            task("read", "Read chapter 4", "start" to json("$d"), "duration" to json(45), "rank" to json(2)),
            task("library", "Return the library books", "deadline" to json("${d.minusDays(2)}"), "list" to json("college")),
            task("desk", "Tidy the desk", "start" to json("${d.minusDays(1)}")),
            task("viva", "Prepare for the viva", "deadline" to json("${d.plusDays(1)}T10:00"), "prio" to json(1), "list" to json("college")),
            task("bill", "Electricity bill", "color" to json("orange"), "deadline" to json("${d.plusDays(3)}"), "list" to json("home")),
            task("ticket", "Book the train tickets home for the holidays", "color" to json("blue"), "deadline" to json("${d.plusDays(4)}T09:30")),
            task("passport", "Renew passport", "deadline" to json("${d.plusDays(16)}")),
            task("slides", "Slides for the seminar", "deadline" to json("${d.plusDays(9)}"), "list" to json("college")),
            task("idea", "Learn to make sourdough"),
            task("email", "Email the supervisor", "done" to json(utc(Instant.now()))),
        ) + history(d),
    )
}

/** A year with good weeks, bad weeks and a holiday; the same on every run. */
private fun history(today: LocalDate): List<Edit> {
    val dice = java.util.Random(7)
    val names = listOf("Problem set", "Lab report", "Call home", "Gym", "Groceries", "Read a paper", "Club meeting", "Laundry")
    return (1..340).flatMap { back ->
        val d = today.minusDays(back.toLong())
        val busy = if (back in 150..178) 0.0 else if (d.dayOfWeek.value > 5) 1.0 else 2.4
        (0 until (dice.nextDouble() * dice.nextDouble() * busy * 3).toInt()).map { n ->
            val due = if (dice.nextInt(3) > 0) json("${d.plusDays(dice.nextInt(4) - 1L)}") else kotlinx.serialization.json.JsonNull
            Edit("past-$back-$n", TASK, mapOf("title" to json(names[dice.nextInt(names.size)]), "deadline" to due, "done" to json(utc(d.atTime(9 + n, 0).atZone(java.time.ZoneId.systemDefault()).toInstant()))))
        }
    }
}
