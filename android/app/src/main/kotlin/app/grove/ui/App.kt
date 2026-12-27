package app.grove.ui

import androidx.compose.ui.Alignment
import kotlinx.serialization.json.JsonElement
import app.grove.core.done
import app.grove.core.repeat
import app.grove.core.editTask
import app.grove.core.forLater
import android.net.Uri
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.AccessibilityManager
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.platform.LocalContext
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import app.grove.GroveApp
import app.grove.core.Edit
import app.grove.core.Snapshot
import app.grove.grove
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

object Routes {
    const val WELCOME = "welcome"
    const val TODAY = "today"
    const val MORE = "more"
    const val VOICE = "voice"
    const val SEARCH = "search"
    const val UPCOMING = "upcoming"
    const val ALL = "all"
    const val DONE = "done"
    const val REORDER = "reorder"
    const val LISTS = "lists"
    const val SETTINGS = "settings"
    const val SYNC = "sync"
    const val REMINDERS = "reminders"

    // Ids and links can hold characters that mean something in a route.
    fun task(id: String) = "task/" + Uri.encode(id)
    fun focus(id: String) = "focus/" + Uri.encode(id)
    fun pair(link: String = "") = "pair?link=" + Uri.encode(link)
}

/** What every screen needs: the app, the way around, and one place that saves with Undo. */
class Ui(val app: GroveApp, val nav: NavHostController, val scope: CoroutineScope, private val access: AccessibilityManager?) {
    val snack = SnackbarHostState()

    fun go(route: String) = nav.navigate(route) { launchSingleTop = true }

    /** Two quick taps on back must not leave an empty window. */
    fun back() {
        if (nav.previousBackStackEntry != null) nav.popBackStack()
    }

    fun save(edits: List<Edit>) {
        if (edits.isNotEmpty()) app.scope.launch { app.repo.apply(edits) }
    }

    /** Saves and offers Undo. */
    fun act(message: String, make: Snapshot.() -> List<Edit>) {
        app.scope.launch {
            val undo = app.repo.change(make)
            if (undo.isNotEmpty()) scope.launch { offer(message, "Undo") { app.repo.apply(undo) } }
        }
    }

    /** Changes to one occurrence of a repeating task that could count for the later ones too. */
    private var forLater: Pair<String, Map<String, JsonElement>>? = null

    /**
     * Saves fields of a task at once. For a repeating one that means only this occurrence, and a message offers to
     * make it count for the future as well. Quick changes in a row are offered together.
     */
    fun edit(id: String, fields: Map<String, JsonElement>, also: List<Edit> = emptyList()) {
        app.scope.launch {
            var repeats = false
            app.repo.change {
                val t = task(id) ?: return@change emptyList()
                repeats = t.repeat != null && t.done == null
                also + editTask(t, fields, onlyThis = true)
            }
            if (repeats) scope.launch {
                val now = app.repo.snapshot.value?.task(id) ?: return@launch
                val all = forLater(now, (forLater?.takeIf { it.first == id }?.second.orEmpty()) + fields)
                if (all.isEmpty()) return@launch tell("Changed only this one")
                forLater = id to all
                offer("Changed only this one", "Apply to future ones too", end = { if (forLater?.second === all) forLater = null }) {
                    app.repo.change { task(id)?.let { listOf(editTask(it, forLater(it, all), onlyThis = false)) }.orEmpty() }
                }
            }
        }
    }

    /** One message with one action, for six seconds, or longer when an accessibility service asks for it. */
    private suspend fun offer(message: String, action: String, end: () -> Unit = {}, act: suspend () -> Unit) {
        snack.currentSnackbarData?.dismiss()
        val time = access?.calculateRecommendedTimeoutMillis(UNDO_MS, containsText = true, containsControls = true) ?: UNDO_MS
        val result = withTimeoutOrNull(time) { snack.showSnackbar(message, action, duration = SnackbarDuration.Indefinite) }
        if (result == SnackbarResult.ActionPerformed) app.scope.launch { act() }
        end()
    }

    fun tell(message: String) {
        scope.launch { snack.showSnackbar(message) }
    }

    private companion object {
        const val UNDO_MS = 6_000L
    }
}

private val LocalUi = staticCompositionLocalOf<Ui> { error("no Ui") }
val ui: Ui @Composable get() = LocalUi.current

@Composable
fun App(asked: Flow<String> = emptyFlow(), first: String? = null) {
    val app = LocalContext.current.grove
    val nav = rememberNavController()
    val scope = rememberCoroutineScope()
    val access = LocalAccessibilityManager.current
    val ui = remember(nav, access) { Ui(app, nav, scope, access) }
    val prefs by app.settings.prefs.collectAsState()
    val start = remember { first ?: if (prefs.welcomed) Routes.TODAY else Routes.WELCOME }

    CompositionLocalProvider(LocalUi provides ui) {
        GroveTheme(prefs.appearance) {
            val problem by app.problem.collectAsState()
            Box(Modifier.fillMaxSize().background(tokens.background)) {
                if (problem == GroveApp.Problem.Newer) Empty(
                    "Please update Grove", "Your tasks were saved by a newer version. They are safe, and nothing was changed.", Modifier.align(Alignment.Center),
                ) else Screens(nav, start)
            }
            LaunchedEffect(problem) {
                if (problem != GroveApp.Problem.Storage) return@LaunchedEffect
                ui.tell("The last change could not be saved. The phone's storage may be full.")
                app.problem.value = null
            }
        }
    }
    LaunchedEffect(asked) {
        asked.collect { route ->
            // Someone who came in through a widget has seen enough of Grove to skip the welcome.
            if (!app.settings.now.welcomed) app.settings.update { it.copy(welcomed = true) }
            // Already there: starting again would cut off what is being said.
            if (route == Routes.VOICE && nav.currentDestination?.route == Routes.VOICE) return@collect
            nav.navigate(Routes.TODAY) {
                popUpTo(nav.graph.id) { inclusive = true }
                launchSingleTop = true
            }
            if (route != Routes.TODAY) nav.navigate(route) { launchSingleTop = true }
        }
    }
}

@Composable
private fun Screens(nav: NavHostController, start: String) = NavHost(
    nav, start,
    enterTransition = { fadeIn(tween(200)) + slideInHorizontally(tween(200)) { it / 12 } },
    exitTransition = { fadeOut(tween(120)) },
    popEnterTransition = { fadeIn(tween(200)) },
    popExitTransition = { fadeOut(tween(160)) + slideOutHorizontally(tween(200)) { it / 8 } },
) {
    composable(Routes.WELCOME) { WelcomeScreen() }
    composable(Routes.TODAY) { HomeScreen() }
    composable(Routes.MORE) { MoreScreen() }
    composable(Routes.VOICE) { VoiceScreen() }
    composable(Routes.SEARCH) { SearchScreen() }
    composable(Routes.UPCOMING) { UpcomingScreen() }
    composable(Routes.ALL) { AllScreen() }
    composable(Routes.DONE) { DoneScreen() }
    composable(Routes.REORDER) { ReorderScreen() }
    composable(Routes.LISTS) { ListsScreen() }
    composable(Routes.SETTINGS) { SettingsScreen() }
    composable(Routes.SYNC) { SyncScreen() }
    composable(Routes.REMINDERS) { RemindersScreen() }
    composable("task/{id}") { DetailsScreen(it.arguments?.getString("id").orEmpty()) }
    composable("focus/{id}") { FocusScreen(it.arguments?.getString("id").orEmpty()) }
    composable("pair?link={link}", listOf(navArgument("link") { type = NavType.StringType; defaultValue = "" })) {
        PairScreen(it.arguments?.getString("link").orEmpty())
    }
}

/** One part on its own, for tests. */
@androidx.annotation.VisibleForTesting
@Composable
fun WithUi(content: @Composable () -> Unit) {
    val app = LocalContext.current.grove
    val nav = rememberNavController()
    val scope = rememberCoroutineScope()
    CompositionLocalProvider(LocalUi provides remember { Ui(app, nav, scope, null) }, content = content)
}
