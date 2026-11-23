package app.cookbook.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_right
import app.cookbook.app.theme.CookbookTheme
import org.jetbrains.compose.resources.painterResource

/** The website's `SectionHead`: a heading with an optional "View all" link. */
@Composable
fun SectionHead(title: String, modifier: Modifier = Modifier, onViewAll: (() -> Unit)? = null) {
    val colors = CookbookTheme.colors
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        if (onViewAll != null) {
            TextButton(onClick = onViewAll) {
                Text("View all", color = colors.green)
                Icon(painterResource(Res.drawable.ic_arrow_right), null, tint = colors.green, modifier = Modifier.size(16.dp))
            }
        }
    }
}
