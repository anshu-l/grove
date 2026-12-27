package app.grove.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Paint
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import app.grove.MainActivity
import app.grove.R
import app.grove.alerts.ActionReceiver
import app.grove.async
import app.grove.core.Snapshot
import app.grove.core.TaskColor
import app.grove.core.WidgetRow
import app.grove.core.complete
import app.grove.core.reopen
import app.grove.core.widgetList
import app.grove.data.Repo
import app.grove.data.Settings
import app.grove.grove
import java.time.Instant
import java.time.LocalDateTime
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** [rowDp] and [headDp] are heights at normal text size; [rowSp] is the part that grows with the text. */
enum class WidgetKind(val layout: Int, val limit: Int, val rowDp: Float, val rowSp: Float, val headDp: Float, val ticks: Boolean) {
    Compact(R.layout.widget_row_compact, 5, 3f, 19f, 56f, false),
    Large(R.layout.widget_row, 7, 48f, 22f, 60f, true);

    fun rowsIn(heightDp: Float, fontScale: Float): Int {
        val row = if (ticks) maxOf(rowDp, rowSp * fontScale + 8) else rowDp + rowSp * fontScale
        return ((heightDp - headDp) / row).toInt().coerceIn(1, limit)
    }
}

/**
 * RemoteViews rather than Glance: Glance redraws from a background session, which shows as a delay and
 * a flash after a tick; here the tapped row changes in place, with no extra library.
 */
class Widgets(private val ctx: Context, private val repo: Repo, private val settings: Settings) {
    private val manager: AppWidgetManager? = AppWidgetManager.getInstance(ctx)
    private val mutex = Mutex()
    private val shown = HashMap<Int, String>()

    /** Ticked a moment ago: still listed, crossed out, with Undo in place of the time. */
    private val justDone = ConcurrentHashMap.newKeySet<String>()

    suspend fun refresh(force: Boolean = false) = mutex.withLock {
        if (manager == null) return@withLock
        val snap = repo.load()
        for ((kind, provider) in listOf(WidgetKind.Compact to CompactWidget::class.java, WidgetKind.Large to LargeWidget::class.java)) {
            for (id in manager.getAppWidgetIds(ComponentName(ctx, provider))) update(id, kind, snap, force)
        }
    }

    suspend fun tick(id: String) {
        justDone += id
        repo.change { complete(id, LocalDateTime.now(), Instant.now()) }
        refresh()
    }

    suspend fun settle(id: String) {
        if (justDone.remove(id)) refresh()
    }

    suspend fun undo(id: String) {
        justDone -= id
        repo.change { reopen(id) }
        refresh()
    }

    private fun update(id: Int, kind: WidgetKind, snap: Snapshot, force: Boolean) {
        val sizes = sizes(manager!!.getAppWidgetOptions(id), kind)
        val state = state(snap)
        val key = "$sizes $state ${ctx.resources.configuration.fontScale}"
        if (!force && shown[id] == key) return
        val views = when {
            Build.VERSION.SDK_INT >= 31 && sizes.size > 1 -> RemoteViews(sizes.associate { (w, h) -> SizeF(w, h) to build(kind, h, state) })
            sizes.size == 2 -> RemoteViews(build(kind, sizes[1].second, state), build(kind, sizes[0].second, state))
            else -> build(kind, sizes[0].second, state)
        }
        manager.updateAppWidget(id, views)
        shown[id] = key
    }

    /** Width and height in dp: every size the launcher may use, or portrait then landscape before Android 12. */
    private fun sizes(options: Bundle, kind: WidgetKind): List<Pair<Float, Float>> {
        if (Build.VERSION.SDK_INT >= 31) {
            @Suppress("DEPRECATION") // The typed getter needs API 33 and misbehaved on its first release.
            val list = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!list.isNullOrEmpty()) return list.distinct().take(8).map { it.width to it.height }
        }
        fun dp(name: String) = options.getInt(name).toFloat()
        val portrait = dp(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) to dp(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        val landscape = dp(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH) to dp(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        if (portrait.second <= 0f) return listOf(250f to if (kind == WidgetKind.Large) 250f else 110f)
        return if (Build.VERSION.SDK_INT >= 31) listOf(portrait) else listOf(portrait, landscape)
    }

    data class State(
        val heading: String,
        val rows: List<WidgetRow>,
        val more: Int,
        val done: Set<String>,
        val offline: Boolean,
        val solid: Boolean,
    )

    private fun state(snap: Snapshot): State {
        val done = justDone.toSet()
        val listed = if (done.isEmpty()) snap else
            Snapshot(snap.records.mapValues { (id, r) -> if (id in done) r.copy(f = r.f - "done") else r })
        val view = listed.widgetList(LocalDateTime.now(), WidgetKind.Large.limit, DateFormat.is24HourFormat(ctx))
        val p = settings.now
        // Being away from the Mac for some hours is normal and not worth a word.
        val offline = repo.pair.value != null && p.lastSync > 0 && System.currentTimeMillis() - p.lastSync > STALE_MS
        return State(view.heading, view.rows, view.more, done, offline, p.widgetSolid)
    }

    fun build(kind: WidgetKind, heightDp: Float, state: State): RemoteViews {
        val count = kind.rowsIn(heightDp, ctx.resources.configuration.fontScale)
        val rows = state.rows.take(count)
        val views = RemoteViews(ctx.packageName, R.layout.widget)
        views.setInt(android.R.id.background, "setBackgroundResource", if (state.solid) R.drawable.widget_solid else R.drawable.widget_glass)
        views.setTextViewText(R.id.heading, state.heading)
        views.setViewVisibility(R.id.offline, visible(state.offline))
        views.setViewVisibility(R.id.empty, visible(rows.isEmpty()))
        views.setOnClickPendingIntent(android.R.id.background, open(MainActivity.home(ctx)))
        views.setOnClickPendingIntent(R.id.heading, open(MainActivity.home(ctx)))
        views.setOnClickPendingIntent(R.id.mic, open(MainActivity.speak(ctx)))
        views.removeAllViews(R.id.rows)
        rows.forEachIndexed { i, row ->
            val child = row(kind, row, row.id in state.done)
            // With a stable id the launcher keeps the row it has and only changes the text.
            if (Build.VERSION.SDK_INT >= 31) views.addStableView(R.id.rows, child, i + 1) else views.addView(R.id.rows, child)
        }
        return views
    }

    private fun row(kind: WidgetKind, row: WidgetRow, done: Boolean) = RemoteViews(ctx.packageName, kind.layout).apply {
        val full = if (row.overdue) "Overdue ${row.time}" else row.time
        // At a very large text size the title needs the room: "Overdue", "Mon". The app tells the rest.
        val time = if (ctx.resources.configuration.fontScale >= 1.5f && full.firstOrNull()?.isLetter() == true) full.substringBefore(' ') else full
        setTextViewText(R.id.title, row.title)
        setContentDescription(R.id.title, row.color?.let { "${row.title}, ${it.label}" } ?: row.title)
        setInt(R.id.row, "setBackgroundResource", when (row.color) {
            null -> 0
            TaskColor.Red -> R.drawable.bar_red
            TaskColor.Orange -> R.drawable.bar_orange
            TaskColor.Blue -> R.drawable.bar_blue
            TaskColor.Green -> R.drawable.bar_green
        })
        for (id in listOf(R.id.time, R.id.time_late)) {
            setTextViewText(id, time)
            setContentDescription(id, full)
        }
        setViewVisibility(R.id.time, visible(!row.overdue && !done))
        setViewVisibility(R.id.time_late, visible(row.overdue && !done))
        if (!kind.ticks) return@apply
        setInt(R.id.title, "setPaintFlags", Paint.ANTI_ALIAS_FLAG or if (done) Paint.STRIKE_THRU_TEXT_FLAG else 0)
        setViewVisibility(R.id.undo, visible(done))
        setImageViewResource(R.id.tick, if (done) R.drawable.ic_circle_done else R.drawable.ic_circle)
        setContentDescription(R.id.tick, if (done) "${row.title}, done. Undo" else "Mark done: ${row.title}")
        val undo = ctx.grove.alerts.broadcast(ActionReceiver.UNDO, row.id)
        setOnClickPendingIntent(R.id.tick, if (done) undo else ctx.grove.alerts.broadcast(ActionReceiver.TICK, row.id))
        setOnClickPendingIntent(R.id.undo, undo)
        setOnClickPendingIntent(R.id.title, open(MainActivity.task(ctx, row.id)))
    }

    private fun visible(yes: Boolean) = if (yes) View.VISIBLE else View.GONE

    private fun open(intent: Intent): PendingIntent =
        PendingIntent.getActivity(ctx, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private companion object {
        const val STALE_MS = 24 * 3_600_000L
    }
}

abstract class DeadlinesWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, manager: AppWidgetManager, ids: IntArray) = async(ctx) { widgets.refresh(force = true) }

    override fun onAppWidgetOptionsChanged(ctx: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        async(ctx) { widgets.refresh() }
}

class CompactWidget : DeadlinesWidget()
class LargeWidget : DeadlinesWidget()
