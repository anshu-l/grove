package app.grove.ui

import android.text.format.DateFormat
import androidx.annotation.DrawableRes
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.grove.R
import app.grove.core.TaskColor
import app.grove.core.color
import app.grove.core.done
import app.grove.core.name
import app.grove.core.title
import app.grove.sync.line
import java.time.LocalDateTime
import kotlinx.coroutines.delay

/** The wall clock, renewed at each minute. */
@Composable
fun rememberNow(): State<LocalDateTime> = LocalLifecycleOwner.current.lifecycle.let { screen ->
    produceState(LocalDateTime.now(), screen) {
        // At once when Grove is opened again: the day, or the time zone, may be another one.
        screen.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                value = LocalDateTime.now()
                delay(60_000L - System.currentTimeMillis() % 60_000 + 20)
            }
        }
    }
}

@Composable
fun h24(): Boolean {
    val ctx = LocalContext.current
    return remember(ctx) { DateFormat.is24HourFormat(ctx) }
}

/** Reads well on a tablet or a phone on its side too. */
fun Modifier.page(): Modifier = fillMaxWidth().widthIn(max = 640.dp)

/** Every screen but Today: back, a title and a scrolling page. */
@Composable
fun Screen(
    title: String,
    onBack: () -> Unit,
    actions: @Composable RowScope.() -> Unit = {},
    bottom: @Composable () -> Unit = {},
    content: @Composable (PaddingValues) -> Unit,
) {
    Scaffold(
        topBar = {
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().heightIn(min = 56.dp).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconAction(R.drawable.ic_back, "Back", onBack)
                Text(title, Modifier.weight(1f).padding(start = 4.dp).semantics { heading() }, tokens.ink, style = Type.screen, maxLines = 1, overflow = TextOverflow.Ellipsis)
                actions()
            }
        },
        bottomBar = bottom,
        snackbarHost = { UndoHost() },
        contentWindowInsets = WindowInsets.safeDrawing,
        containerColor = tokens.background,
        content = content,
    )
}

/** A [Screen] whose content is short enough not to need a lazy list. */
@Composable
fun Page(
    title: String,
    onBack: () -> Unit,
    actions: @Composable RowScope.() -> Unit = {},
    bottom: @Composable () -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) = Screen(title, onBack, actions, bottom) { padding ->
    Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(padding), Alignment.TopCenter) {
        Column(Modifier.page().padding(horizontal = 20.dp).padding(bottom = 24.dp), content = content)
    }
}

@Composable
fun UndoHost() = SnackbarHost(ui.snack) {
    Snackbar(it, shape = CardShape)
}

/** An icon beside text grows with it, up to one and a half times. */
@Composable
fun icon(size: Int): Dp = size.dp * LocalDensity.current.fontScale.coerceIn(1f, 1.5f)

@Composable
fun IconAction(@DrawableRes icon: Int, label: String, onClick: () -> Unit, tint: Color = tokens.ink, enabled: Boolean = true) {
    IconButton(onClick, enabled = enabled) {
        Icon(painterResource(icon), label, Modifier.size(icon(22)), if (enabled) tint else tokens.line)
    }
}

/** The one main action of a screen. */
@Composable
fun MainButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) = Button(
    onClick, modifier.defaultMinSize(minHeight = 48.dp), enabled, ControlShape,
    ButtonDefaults.buttonColors(tokens.accent, tokens.onAccent, tokens.line, tokens.muted),
    contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp),
) { Text(text, style = Type.strong) }

@Composable
fun QuietButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, color: Color = tokens.accent) = TextButton(
    onClick, modifier.defaultMinSize(minHeight = 48.dp), shape = ControlShape,
    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
) { Text(text, color = color, style = Type.strong) }

@Composable
fun Section(text: String, modifier: Modifier = Modifier) = Text(
    text, modifier.fillMaxWidth().padding(top = 24.dp, bottom = 4.dp).semantics { heading() }, tokens.muted, style = Type.label,
)

@Composable
fun Line(inset: Dp = 0.dp) = HorizontalDivider(Modifier.padding(start = inset), 1.dp, tokens.line)

/** A choice or an understood word. A suggestion has an outline only. */
@Composable
fun Chip(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, on: Boolean = true, @DrawableRes icon: Int? = null, label: String? = null) {
    // The visible chip is 36 dp; the finger gets 48.
    Box(
        modifier.clip(ControlShape).clickable(role = Role.Button, onClick = onClick).heightIn(min = 48.dp)
            .semantics(mergeDescendants = true) { if (label != null) contentDescription = label },
        Alignment.Center,
    ) {
        Row(
            Modifier.heightIn(min = 36.dp).background(if (on) tokens.accentSoft else Color.Transparent, ControlShape)
                .border(1.dp, if (on) Color.Transparent else tokens.line, ControlShape).padding(horizontal = 12.dp, vertical = 6.dp),
            Arrangement.spacedBy(6.dp), Alignment.CenterVertically,
        ) {
            if (icon != null) Icon(painterResource(icon), null, Modifier.size(icon(16)), tokens.muted)
            Text(text, color = tokens.ink, style = Type.label)
        }
    }
}

/** One line of settings or details: a name, its value, and what a tap does. */
@Composable
fun ValueRow(name: String, value: String?, onClick: (() -> Unit)?, color: Color = tokens.ink, about: String? = null) {
    Row(
        Modifier.fillMaxWidth().clip(ControlShape).then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
            .heightIn(min = 52.dp).padding(vertical = 8.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(name, color = color, style = Type.body)
            if (about != null) Text(about, Modifier.padding(top = 2.dp), color = tokens.muted, style = Type.small)
        }
        if (value != null) Text(value, Modifier.widthIn(max = 200.dp), tokens.muted, style = Type.body)
        if (onClick != null) Icon(painterResource(R.drawable.ic_chevron), null, Modifier.size(icon(16)), tokens.muted)
    }
}

@Composable
fun SwitchRow(name: String, on: Boolean, about: String? = null, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = onChange).heightIn(min = 52.dp).padding(vertical = 8.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(name, color = tokens.ink, style = Type.body)
            if (about != null) Text(about, Modifier.padding(top = 2.dp), color = tokens.muted, style = Type.small)
        }
        Switch(
            on, null,
            colors = SwitchDefaults.colors(
                uncheckedThumbColor = tokens.muted, uncheckedTrackColor = tokens.background, uncheckedBorderColor = tokens.muted,
            ),
        )
    }
}

/** One of several, inside a sheet. */
@Composable
fun ChoiceRow(text: String, on: Boolean, about: String? = null, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().selectable(on, role = Role.RadioButton, onClick = onClick).heightIn(min = 48.dp).padding(vertical = 6.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(text, color = tokens.ink, style = if (on) Type.strong else Type.body)
            if (about != null) Text(about, Modifier.padding(top = 2.dp), color = tokens.muted, style = Type.small)
        }
        if (on) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(icon(20)), tokens.accent)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sheet(title: String?, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) = ModalBottomSheet(
    onClose, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)), shape = SheetShape, containerColor = tokens.surface, contentColor = tokens.ink, tonalElevation = 0.dp,
) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 16.dp)) {
        if (title != null) Text(title, Modifier.padding(bottom = 8.dp).semantics { heading() }, tokens.ink, style = Type.screen)
        content()
    }
}

/** A text field without a box: the words are the design. */
@Suppress("DEPRECATION") // The state-based form suits a field that edits its own text; here the text lives with the screen.
@Composable
fun Field(
    value: String,
    onChange: (String) -> Unit,
    hint: String,
    modifier: Modifier = Modifier,
    style: TextStyle = Type.body,
    singleLine: Boolean = false,
    options: KeyboardOptions = KeyboardOptions.Default,
    actions: KeyboardActions = KeyboardActions.Default,
) = BasicTextField(
    value, onChange, modifier.semantics { contentDescription = hint }, textStyle = style.copy(color = tokens.ink), singleLine = singleLine,
    keyboardOptions = options, keyboardActions = actions, cursorBrush = SolidColor(tokens.accent),
) { inner ->
    Box(Modifier.heightIn(min = 48.dp), Alignment.CenterStart) {
        if (value.isEmpty()) Text(hint, color = tokens.muted, style = style)
        inner()
    }
}

/** The circle that finishes a task or a step. The tap area is 48 dp. */
/** Reaches [by] into both margins, so that an icon, not its finger-sized surroundings, lines up with the text. */
fun Modifier.outdent(by: Dp = 12.dp) = layout { content, limits ->
    val d = by.roundToPx()
    val placed = content.measure(limits.copy(maxWidth = limits.maxWidth + 2 * d, minWidth = 0))
    layout((placed.width - 2 * d).coerceAtLeast(0), placed.height) { placed.placeRelative(-d, 0) }
}

@Composable
fun Tick(done: Boolean, what: String, onClick: () -> Unit) {
    Box(
        Modifier.size(48.dp).clip(CircleShape).toggleable(done, role = Role.Checkbox) { onClick() }.semantics { contentDescription = what },
        Alignment.Center,
    ) {
        Icon(painterResource(if (done) R.drawable.ic_circle_done else R.drawable.ic_circle), null, Modifier.size(icon(24)), if (done) tokens.accent else tokens.muted)
    }
}

@Composable
fun Empty(title: String, text: String? = null, modifier: Modifier = Modifier) = Column(
    modifier.fillMaxWidth().padding(vertical = 48.dp, horizontal = 20.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally,
) {
    Text(title, color = tokens.ink, style = Type.strong)
    if (text != null) Text(text, color = tokens.muted, style = Type.small, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
}

/** The four colours. Tapping the chosen one again takes it away; [none] offers that as a choice of its own. */
@Composable
fun Swatches(chosen: TaskColor?, modifier: Modifier = Modifier, none: Boolean = false, onPick: (TaskColor?) -> Unit) = Row(modifier.selectableGroup()) {
    if (none) Swatch(null, chosen == null) { onPick(null) }
    for (c in TaskColor.entries) Swatch(c, c == chosen) { onPick(if (c == chosen) null else c) }
}

@Composable
private fun Swatch(c: TaskColor?, on: Boolean, onClick: () -> Unit) {
    val fill = tokens.of(c)
    val line = tokens.muted
    val ring = tokens.ink
    Canvas(
        Modifier.size(48.dp).clip(CircleShape).selectable(on, role = Role.RadioButton, onClick = onClick)
            .semantics { contentDescription = c?.label ?: "No colour" },
    ) {
        val r = 10.dp.toPx()
        if (fill != null) drawCircle(fill, r)
        else {
            drawCircle(line, r - 1.dp.toPx(), style = Stroke(1.5.dp.toPx()))
            val d = r * 0.66f
            drawLine(line, center + Offset(-d, d), center + Offset(d, -d), 1.5.dp.toPx())
        }
        if (on) drawCircle(ring, r + 4.dp.toPx(), style = Stroke(2.dp.toPx()))
    }
}
