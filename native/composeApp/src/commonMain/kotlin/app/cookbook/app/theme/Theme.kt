package app.cookbook.app.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

/** The website's palette (src/styles.css), plus a dark palette derived from the same hues. */
@Immutable
data class CookbookColors(
    val green: Color,
    val greenDark: Color,
    val ink: Color,
    val muted: Color,
    val paper: Color,
    val surface: Color,
    val wash: Color,
    val line: Color,
    val danger: Color,
    val amber: Color,
)

val LightCookbookColors = CookbookColors(
    green = Color(0xFF35664B),
    greenDark = Color(0xFF284E3A),
    ink = Color(0xFF24362D),
    muted = Color(0xFF627067),
    paper = Color(0xFFFAF9F5),
    surface = Color(0xFFFFFFFF),
    wash = Color(0xFFE9EFE6),
    line = Color(0xFFE1E4DC),
    danger = Color(0xFFA43831),
    amber = Color(0xFF815816),
)

// Same hues, lightened for text and accents and darkened for backgrounds.
val DarkCookbookColors = CookbookColors(
    green = Color(0xFF7FB394),
    greenDark = Color(0xFF9CC9AD),
    ink = Color(0xFFE4EBE6),
    muted = Color(0xFFA3AFA8),
    paper = Color(0xFF141A16),
    surface = Color(0xFF1C2420),
    wash = Color(0xFF26332B),
    line = Color(0xFF34403A),
    danger = Color(0xFFE58A82),
    amber = Color(0xFFD9AE62),
)

val LocalCookbookColors = staticCompositionLocalOf { LightCookbookColors }

/** Corner radius of cards. */
val CardShape = RoundedCornerShape(14.dp)

@Composable
fun CookbookTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val c = if (dark) DarkCookbookColors else LightCookbookColors
    val scheme = if (dark) {
        darkColorScheme(
            primary = c.green, onPrimary = c.paper, primaryContainer = c.wash, onPrimaryContainer = c.ink,
            secondary = c.greenDark, background = c.paper, onBackground = c.ink, surface = c.surface, onSurface = c.ink,
            surfaceVariant = c.wash, onSurfaceVariant = c.muted, outline = c.line, outlineVariant = c.line,
            error = c.danger, onError = c.paper,
        )
    } else {
        lightColorScheme(
            primary = c.green, onPrimary = c.surface, primaryContainer = c.wash, onPrimaryContainer = c.ink,
            secondary = c.greenDark, background = c.paper, onBackground = c.ink, surface = c.surface, onSurface = c.ink,
            surfaceVariant = c.wash, onSurfaceVariant = c.muted, outline = c.line, outlineVariant = c.line,
            error = c.danger, onError = c.surface,
        )
    }
    val shapes = Shapes(
        small = RoundedCornerShape(10.dp),
        medium = CardShape,
        large = CardShape,
    )
    CompositionLocalProvider(LocalCookbookColors provides c) {
        MaterialTheme(colorScheme = scheme, typography = cookbookTypography(), shapes = shapes, content = content)
    }
}

object CookbookTheme {
    val colors: CookbookColors @Composable get() = LocalCookbookColors.current
}
