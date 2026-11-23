package app.cookbook.app.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.cookbook.app.theme.CookbookTheme

/** The website's `.page-head`: the page's headline and its one-line description. */
@Composable
fun PageHead(title: String, subtitle: String, modifier: Modifier = Modifier) {
    val colors = CookbookTheme.colors
    Column(modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, color = colors.ink)
        if (subtitle.isNotEmpty()) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = colors.muted)
    }
}
