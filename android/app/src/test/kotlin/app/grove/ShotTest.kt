package app.grove

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.drawable.BitmapDrawable
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import app.grove.core.Draft
import app.grove.core.PairLink
import app.grove.core.longDate
import app.grove.core.name
import app.grove.core.json
import app.grove.core.completed
import app.grove.core.TASK
import app.grove.core.Edit
import app.grove.core.start
import app.grove.core.due
import app.grove.core.deadlines
import app.grove.core.deadline
import app.grove.core.color
import app.grove.core.TaskColor
import androidx.compose.ui.test.performTouchInput
import app.grove.core.parseAll
import app.grove.core.template
import app.grove.core.title
import app.grove.core.widgetList
import app.grove.data.Appearance
import app.grove.data.Settings
import app.grove.ui.App
import app.grove.ui.Capture
import app.grove.ui.GroveTheme
import app.grove.ui.ListeningPage
import app.grove.ui.ReviewPage
import app.grove.ui.Routes
import app.grove.ui.WithUi
import app.grove.ui.heard
import app.grove.widget.WidgetKind
import app.grove.widget.Widgets
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@OptIn(com.github.takahirom.roborazzi.ExperimentalRoborazziApi::class)
/** Every main screen, in light and dark, at the size of a large phone. The pictures land in shots/. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(application = TestApp::class, sdk = [35], qualifiers = "w384dp-h824dp-420dpi")
class ShotTest(private val look: String) {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()
    private val app get() = compose.activity.grove

    @Before
    fun prepare() {
        morning()
        app.seed()
        app.settings.update { it.copy(appearance = if (look == "dark") Appearance.Dark else Appearance.Light) }
    }

    private fun show(route: String) {
        compose.setContent { App(first = route) }
        compose.waitForIdle()
    }

    private fun shoot(name: String) = compose.onRoot().captureRoboImage("../shots/$name-$look.png")

    /** With the sheet or menu that lies over it. */
    private fun shootAll(name: String) {
        compose.waitForIdle()
        captureScreenRoboImage("../shots/$name-$look.png")
    }
    private fun screen(name: String, route: String) {
        show(route)
        shoot(name)
    }

    @Test fun today() = screen("today", Routes.TODAY)
    @Test fun more() = screen("more", Routes.MORE)
    @Test fun upcoming() = screen("upcoming", Routes.UPCOMING)
    @Test fun all() = screen("all", Routes.ALL)
    @Test fun done() = screen("done", Routes.DONE)
    @Test fun reorder() = screen("reorder", Routes.REORDER)
    @Test fun lists() = screen("lists", Routes.LISTS)
    @Test fun settings() = screen("settings", Routes.SETTINGS)
    @Test fun reminders() = screen("reminders", Routes.REMINDERS)
    @Test fun details() = screen("details", Routes.task("report"))
    @Test fun detailsRepeating() = screen("details-repeating", Routes.task("gym"))
    @Test fun focus() = screen("focus", Routes.focus("report"))
    @Test fun pair() = screen("pair", Routes.pair())

    @Test
    fun welcome() {
        app.settings.update { it.copy(welcomed = false) }
        screen("welcome", Routes.WELCOME)
    }

    @Test
    fun pairConfirm() {
        show(Routes.pair(PairLink(ByteArray(32), listOf("192.168.1.20"), 47800, "Study Mac").toUri()))
        shootAll("pair-confirm")
    }

    // Android's largest text size.

    @Test
    fun todayLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        screen("large-text-today", Routes.TODAY)
    }

    @Test
    fun detailsLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        screen("large-text-details", Routes.task("gym"))
    }

    @Test
    fun widgetsLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        widgets("large-text-widgets", solid = false)
    }

    @Test
    fun sync() {
        runBlocking { app.repo.setPair(PairLink(ByteArray(32), emptyList(), 47800, "Study Mac")) }
        screen("sync", Routes.SYNC)
    }

    @Test
    fun overdueOpen() {
        show(Routes.TODAY)
        compose.onNodeWithText("1 overdue, 1 from earlier").performClick()
        shoot("today-overdue")
    }

    @Test
    fun capture() {
        show(Routes.TODAY)
        compose.onNodeWithContentDescription("Add a task").performTextInput("Submit lab file by friday 6pm high #college")
        shoot("capture")
    }

    @Test
    fun whenSheet() {
        show(Routes.task("report"))
        compose.onNodeWithText("When").performScrollTo().performClick()
        shootAll("when")
    }

    @Test
    fun search() {
        show(Routes.SEARCH)
        compose.onNodeWithContentDescription("Title, notes, list or step").performTextInput("report")
        shoot("search")
    }

    @Test
    fun empty() {
        runBlocking { app.repo.erase() }
        screen("today-empty", Routes.TODAY)
    }

    private val appearance get() = if (look == "dark") Appearance.Dark else Appearance.Light

    @Test
    fun voiceListening() {
        compose.setContent {
            WithUi { GroveTheme(appearance) { ListeningPage(SPOKEN, 0.6f, true, {}, {}, {}) } }
        }
        shoot("voice-listening")
    }

    @Test
    fun voiceReview() {
        // What the app makes of the sentence, not what we would like it to.
        val drafts = androidx.compose.runtime.mutableStateListOf<Draft>()
        drafts += parseAll(SPOKEN, java.time.Instant.now(), java.time.ZoneId.systemDefault()).map { heard(it.draft()) }
        compose.setContent { WithUi { GroveTheme(appearance) { ReviewPage(drafts, {}, {}, {}) } } }
        shoot("voice-review")
    }

    private fun tap(label: String) {
        compose.onNodeWithText(label, substring = true).performClick()
        compose.waitForIdle()
    }

    private fun view(name: String, vararg taps: String) {
        show(Routes.TODAY)
        taps.forEach(::tap)
        shoot(name)
    }

    @Test fun tasksAll() = view("tasks-all", "All  ")
    @Test fun tasksWeek() = view("tasks-week", "Next week")
    @Test fun calendar() = view("calendar", "Calendar")
    @Test fun mine() = view("mine", "Mine")

    @Test
    fun tasksCompleted() {
        show(Routes.TODAY)
        compose.onNodeWithText("Completed").performScrollTo()
        tap("Completed")
        shoot("tasks-completed")
    }

    @Test
    fun calendarLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        view("large-text-calendar", "Calendar")
    }

    @Test
    fun mineLargeText() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        view("large-text-mine", "Mine")
    }

    /** The recogniser breaks off: the words go to review, and the microphone is off. */
    @Test
    fun speechThatBreaksOffIsKept() {
        shadowOf(app).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        org.robolectric.shadows.ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        show(Routes.VOICE)
        compose.waitForIdle()
        fun recogniser() = shadowOf(org.robolectric.shadows.ShadowSpeechRecognizer.getLatestSpeechRecognizer())
        val words = android.os.Bundle().apply { putStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION, arrayListOf("call the dentist tomorrow")) }
        compose.runOnUiThread { recogniser().triggerOnPartialResults(words) }
        compose.waitForIdle()
        compose.runOnUiThread { recogniser().triggerOnError(android.speech.SpeechRecognizer.ERROR_NETWORK) }
        compose.waitForIdle()
        compose.onNodeWithText("Call the dentist").assertExists()
        compose.onNodeWithText("Add 1 task").assertExists()
        assertTrue(recogniser().isDestroyed)
    }

    @Test
    fun leavingTheVoiceScreenTurnsTheMicrophoneOff() {
        shadowOf(app).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        org.robolectric.shadows.ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        show(Routes.VOICE)
        compose.waitForIdle()
        val recogniser = shadowOf(org.robolectric.shadows.ShadowSpeechRecognizer.getLatestSpeechRecognizer())
        assertFalse(recogniser.isDestroyed)
        compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
        assertTrue(recogniser.isDestroyed)
    }

    /** Finished in the first hour of the year in London, which was still the old year in New York. */
    @Test
    fun anotherTimeZoneCountsTheYearAnew() {
        val before = java.util.TimeZone.getDefault()
        try {
            java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("Europe/London"))
            val year = LocalDate.now().year
            kotlinx.coroutines.runBlocking { app.repo.apply(listOf(Edit("new-year", TASK, mapOf("title" to json("Fireworks"), "done" to json("$year-01-01T00:30:00Z"))))) }
            view("mine", "Mine")
            fun total() = compose.onNodeWithText("\u00A0done", substring = true).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.Text].first().text.substringBefore('\u00A0').toInt()
            fun expected() = app.repo.snapshot.value!!.completed(java.time.ZoneId.systemDefault()).count { it.day.year == year }
            val here = expected()
            assertEquals(here, total())
            java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("America/New_York"))
            compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
            compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
            compose.waitForIdle()
            assertEquals(here - 1, expected())
            assertEquals(expected(), total())
        } finally {
            java.util.TimeZone.setDefault(before)
        }
    }

    private val rows get() = app.repo.snapshot.value!!.deadlines().map { it.id }

    /** The row is held, carried over the others, and let go. */
    @Test
    fun dragging() {
        show(Routes.TODAY)
        tap("All  ")
        val before = rows
        val (from, to) = before.indexOf("fee") to 0
        fun middle(title: String) = compose.onNodeWithText(title, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.center
        val start = middle("Pay the hostel fee")
        val up = middle("Return the library books").y - start.y - 20
        compose.onRoot().performTouchInput { down(start) }
        compose.mainClock.advanceTimeBy(700)
        repeat(20) { compose.onRoot().performTouchInput { moveBy(androidx.compose.ui.geometry.Offset(0f, up / 20)) }; compose.waitForIdle() }
        shoot("tasks-dragging")
        compose.onRoot().performTouchInput { up() }
        compose.waitUntil(5_000) { rows != before }
        assertEquals(listOf("fee") + before.filter { it != "fee" }, rows)
        assertTrue(from > to)
        // Letting go is not a tap: the list is still there. And it can be undone.
        tap("Undo")
        compose.waitUntil(5_000) { rows == before }
    }

    @Test
    fun colourAndDayOfANewTask() {
        view("calendar", "Calendar")
        val day = LocalDate.now().plusDays(2)
        compose.onNodeWithContentDescription(longDate(day), substring = true).performClick()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("Add on", substring = true).performTextInput("Call the bank 6pm")
        compose.onNodeWithContentDescription("Red, urgent").performClick()
        shoot("calendar-adding")
        compose.onNodeWithContentDescription("Add task").performClick()
        fun made() = app.repo.snapshot.value!!.open.firstOrNull { it.title == "Call the bank" }
        compose.waitUntil(5_000) { made() != null }
        assertEquals("${day}T18:00", made()!!.due)
        assertEquals(TaskColor.Red, made()!!.color)
    }

    @Test
    fun wordsDecideTheDay() {
        val c = Capture()
        val today = LocalDate.now()
        c.day = today.plusDays(5)
        fun due(text: String): String? { c.clear(); c.type(text); return c.draft.run { deadline ?: start } }
        assertEquals("${today.plusDays(5)}", due("Buy paint"))
        assertEquals("${today.plusDays(5)}T18:00", due("Buy paint 6pm"))
        assertEquals("${today.plusDays(1)}", due("Buy paint tomorrow"))
        assertEquals("${today.plusDays(1)}T18:00", due("Buy paint tomorrow 6pm"))
        assertEquals("$today", due("Buy paint today"))
        // Both dates move together.
        due("Report 2pm due 6pm")
        assertEquals("${today.plusDays(5)}T14:00" to "${today.plusDays(5)}T18:00", c.draft.start to c.draft.deadline)
        // A repeat keeps its weekday whatever day is looked at.
        for (n in 0L..8L) {
            c.day = today.plusDays(n)
            val first = LocalDate.parse(due("Team call every monday")!!)
            assertEquals(java.time.DayOfWeek.MONDAY, first.dayOfWeek)
            assertTrue("$first", first >= c.day!! && first < c.day!!.plusDays(7))
        }
    }

    private fun leave() = compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)

    @Test
    fun typedTextSurvivesLeaving() {
        show(Routes.LISTS)
        compose.onNodeWithContentDescription("New list").performTextInput("Travel")
        leave()
        compose.waitUntil(5_000) { app.repo.snapshot.value!!.lists.any { it.name == "Travel" } }
    }

    @Test
    fun typedStepSurvivesLeaving() {
        show(Routes.task("report"))
        compose.onNodeWithContentDescription("Add a step").performTextInput("Send it")
        leave()
        compose.waitUntil(5_000) { app.repo.snapshot.value!!.steps("report").any { it.title == "Send it" } }
    }

    @Test
    fun typedTaskSurvivesLeaving() {
        show(Routes.TODAY)
        compose.onNodeWithContentDescription("Add a task").performTextInput("Call the bank")
        leave()
        assertEquals("Call the bank", Settings(compose.activity).now.typed)
    }

    /** The microphone of the widget is tapped while tasks still wait to be confirmed. */
    @Test
    fun waitingDraftsComeFirst() {
        app.review += parseAll(SPOKEN, java.time.Instant.now(), java.time.ZoneId.systemDefault()).map { it.draft() }
        show(Routes.VOICE)
        compose.onNodeWithText("Add 3 tasks").assertExists()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.waitForIdle()
        assertEquals(3, app.review.size)
    }

    @Test
    fun repeatingEdit() {
        show(Routes.task("gym"))
        compose.onNodeWithContentDescription("Title").performTextInput("Evening ")
        compose.mainClock.advanceTimeBy(800)
        val offer = "Apply to future ones too"
        compose.waitUntil(5_000) { compose.onAllNodesWithText(offer).fetchSemanticsNodes().isNotEmpty() }
        shoot("details-repeating-changed")
        fun gym() = app.repo.snapshot.value!!.task("gym")!!
        assertTrue(gym().title.contains("Evening"))
        assertTrue("Evening" !in gym().template.toString())
        compose.onNodeWithText(offer).performClick()
        compose.waitUntil(5_000) { "Evening" in gym().template.toString() }
    }

    // Widgets, on a wallpaper that is hard on them: light sky above, dark ground below.

    @Test
    fun widgets() = widgets("widgets", solid = false)

    @Test
    fun widgetsSolid() = widgets("widgets-solid", solid = true)

    private fun widgets(name: String, solid: Boolean) {
        val night = if (look == "dark") "night" else "notnight"
        org.robolectric.RuntimeEnvironment.setQualifiers("+$night")
        val ctx = app
        val snap = runBlocking { app.repo.load() }
        val view = snap.widgetList(LocalDateTime.now(), 7, false)
        val state = Widgets.State(view.heading, view.rows, view.more, setOf(view.rows[1].id), false, solid)
        val density = ctx.resources.displayMetrics.density
        fun px(dp: Int) = (dp * density).toInt()
        val root = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            background = BitmapDrawable(resources, wallpaper(px(384), px(660)))
            setPadding(px(16), px(24), px(16), px(24))
        }
        for ((kind, h) in listOf(WidgetKind.Large to 400, WidgetKind.Compact to 180)) {
            val s = if (kind.ticks) state else state.copy(done = emptySet())
            val frame = FrameLayout(ctx)
            frame.addView(app.widgets.build(kind, h.toFloat(), s).apply(ctx, frame), FrameLayout.LayoutParams(-1, -1))
            root.addView(frame, LinearLayout.LayoutParams(-1, px(h)).apply { bottomMargin = px(20) })
        }
        root.measure(View.MeasureSpec.makeMeasureSpec(px(384), View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(px(660), View.MeasureSpec.EXACTLY))
        root.layout(0, 0, px(384), px(660))
        val out = Bitmap.createBitmap(px(384), px(660), Bitmap.Config.ARGB_8888)
        root.draw(Canvas(out))
        out.captureRoboImage("../shots/$name-$look.png")
    }

    private fun wallpaper(w: Int, h: Int): Bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { b ->
        val c = Canvas(b)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), intArrayOf(0xFFF7D9A8.toInt(), 0xFF7BA7BC.toInt(), 0xFF1E3A44.toInt(), 0xFF0A1418.toInt()), null, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, w.toFloat(), h.toFloat(), p)
        p.shader = null
        p.color = 0xFFE86F3A.toInt()
        c.drawCircle(w * 0.72f, h * 0.22f, w * 0.16f, p)
        p.color = 0xFF14282E.toInt()
        c.drawCircle(w * 0.2f, h * 0.75f, w * 0.45f, p)
    }

    companion object {
        const val SPOKEN = "Submit the DL assignment at six, call Mum at eight tonight, and book a badminton court"

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun looks() = listOf("light", "dark")
    }
}
