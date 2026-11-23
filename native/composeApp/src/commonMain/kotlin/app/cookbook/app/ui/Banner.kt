package app.cookbook.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_circle_check
import app.cookbook.app.resources.ic_x
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import org.jetbrains.compose.resources.painterResource

enum class BannerKind { Notice, Warning, Error }

/**
 * The website's `.notice`, `.alert.warning` and `.alert.error` boxes. [onDismiss] adds the "Dismiss error" button;
 * [actions] go below the message.
 */
@Composable
fun Banner(
    kind: BannerKind,
    modifier: Modifier = Modifier,
    onDismiss: (() -> Unit)? = null,
    actions: (@Composable RowScope.() -> Unit)? = null,
    message: @Composable () -> Unit,
) {
    val colors = CookbookTheme.colors
    val accent: Color = when (kind) {
        BannerKind.Notice -> colors.green
        BannerKind.Warning -> colors.amber
        BannerKind.Error -> colors.danger
    }
    Column(
        modifier.fillMaxWidth()
            .background(accent.copy(alpha = 0.1f), CardShape)
            .border(1.dp, accent.copy(alpha = 0.35f), CardShape)
            .padding(horizontal = 14.dp, vertical = 10.dp)
            // Messages are announced as they appear, like the website's aria-live area.
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (kind == BannerKind.Notice) {
                Icon(painterResource(Res.drawable.ic_circle_check), null, tint = accent, modifier = Modifier.size(16.dp))
            }
            Column(Modifier.weight(1f)) { message() }
            if (onDismiss != null) {
                IconButton(onClick = onDismiss, modifier = Modifier.size(32.dp)) {
                    Icon(painterResource(Res.drawable.ic_x), "Dismiss error", tint = accent, modifier = Modifier.size(17.dp))
                }
            }
        }
        if (actions != null) Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically, content = actions)
    }
}

@Composable
fun BannerText(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodyMedium, color = CookbookTheme.colors.ink)
}
