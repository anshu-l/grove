package app.grove.ui

import android.app.Activity
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import app.grove.core.TaskColor
import app.grove.core.title
import app.grove.data.Appearance
import app.grove.sync.line

/** The tokens of SPEC section 2. Accent is the one main action; attention is overdue, high priority and delete. */
@Immutable
data class Tokens(
    val background: Color,
    val surface: Color,
    val ink: Color,
    val muted: Color,
    val line: Color,
    val accent: Color,
    val onAccent: Color,
    val accentSoft: Color,
    val attention: Color,
    val red: Color,
    val orange: Color,
    val blue: Color,
    val green: Color,
) {
    /** The colour a person gave a task. Drawn as shapes, not as text. */
    fun of(c: TaskColor?): Color? = when (c) {
        null -> null
        TaskColor.Red -> red
        TaskColor.Orange -> orange
        TaskColor.Blue -> blue
        TaskColor.Green -> green
    }
}

val Light = Tokens(
    Color(0xFFF6F5F0), Color(0xFFFFFFFF), Color(0xFF17211C), Color(0xFF4F5E56), Color(0xFFDDE3DE),
    Color(0xFF1A6650), Color(0xFFFFFFFF), Color(0xFFDFF0E8), Color(0xFFA03F0E),
    Color(0xFFC9412F), Color(0xFFD98A1F), Color(0xFF3A73C2), Color(0xFF3E9A5F),
)
val Dark = Tokens(
    Color(0xFF111714), Color(0xFF1C2521), Color(0xFFEEF4F0), Color(0xFFA6B5AC), Color(0xFF2E3A34),
    Color(0xFF6FC3A0), Color(0xFF0E1A15), Color(0xFF1F3B30), Color(0xFFF2A67E),
    Color(0xFFF0796A), Color(0xFFF0B45E), Color(0xFF82B1F2), Color(0xFF86D39B),
)

private val LocalTokens = staticCompositionLocalOf { Light }
val tokens: Tokens @Composable get() = LocalTokens.current

val ControlShape = RoundedCornerShape(10.dp)
val CardShape = RoundedCornerShape(16.dp)
val SheetShape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)

object Type {
    val title = TextStyle(fontSize = 30.sp, lineHeight = 36.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.4).sp)
    val screen = TextStyle(fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold)
    val lead = TextStyle(fontSize = 19.sp, lineHeight = 25.sp, fontWeight = FontWeight.SemiBold)
    val body = TextStyle(fontSize = 16.sp, lineHeight = 22.sp)
    val strong = body.copy(fontWeight = FontWeight.Medium)
    val small = TextStyle(fontSize = 13.sp, lineHeight = 18.sp)
    val label = small.copy(fontWeight = FontWeight.Medium)
    val tiny = TextStyle(fontSize = 11.sp, lineHeight = 14.sp, fontFeatureSettings = "tnum")
    val time = TextStyle(fontSize = 14.sp, lineHeight = 22.sp, fontFeatureSettings = "tnum")
    val clock = TextStyle(fontSize = 60.sp, lineHeight = 68.sp, fontWeight = FontWeight.Light, fontFeatureSettings = "tnum")
}

@Composable
fun GroveTheme(appearance: Appearance = Appearance.System, content: @Composable () -> Unit) {
    val dark = when (appearance) {
        Appearance.System -> isSystemInDarkTheme()
        Appearance.Light -> false
        Appearance.Dark -> true
    }
    val t = if (dark) Dark else Light
    val view = LocalView.current
    val activity = view.context as? Activity
    if (activity != null) SideEffect {
        WindowCompat.getInsetsController(activity.window, view).run {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }
    }
    CompositionLocalProvider(LocalTokens provides t) {
        MaterialTheme(colorScheme = scheme(t, dark), typography = typography, shapes = shapes, content = content)
    }
}

/** Material parts (sheets, pickers, switches) take their colours from the same tokens. */
private fun scheme(t: Tokens, dark: Boolean) = (if (dark) darkColorScheme() else lightColorScheme()).copy(
    primary = t.accent, onPrimary = t.onAccent, primaryContainer = t.accentSoft, onPrimaryContainer = t.ink,
    secondary = t.accent, onSecondary = t.onAccent, secondaryContainer = t.accentSoft, onSecondaryContainer = t.ink,
    tertiary = t.accent, onTertiary = t.onAccent, tertiaryContainer = t.accentSoft, onTertiaryContainer = t.ink,
    background = t.background, onBackground = t.ink, surface = t.background, onSurface = t.ink,
    surfaceVariant = t.surface, onSurfaceVariant = t.muted, surfaceTint = t.background,
    surfaceContainerLowest = t.surface, surfaceContainerLow = t.surface, surfaceContainer = t.surface,
    surfaceContainerHigh = t.surface, surfaceContainerHighest = t.background,
    outline = t.muted, outlineVariant = t.line, error = t.attention, onError = t.surface,
    inverseSurface = if (dark) Color(0xFF2A3630) else t.ink, inverseOnSurface = Dark.ink, inversePrimary = Dark.accent,
)

private val typography = Typography().run {
    copy(bodyLarge = Type.body, bodyMedium = Type.body, bodySmall = Type.small, labelLarge = Type.strong, titleLarge = Type.screen)
}
private val shapes = Shapes(
    extraSmall = ControlShape, small = ControlShape, medium = CardShape, large = CardShape, extraLarge = RoundedCornerShape(24.dp),
)
