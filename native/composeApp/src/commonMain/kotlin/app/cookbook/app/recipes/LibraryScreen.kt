package app.cookbook.app.recipes

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_image
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.core.Cookbook
import org.jetbrains.compose.resources.painterResource

/** A read-only list of recipe titles (Task 1); Task 3 replaces it with the full library. */
@Composable
fun LibraryScreen(cookbook: Cookbook) {
    val colors = CookbookTheme.colors
    val view by cookbook.view.collectAsStateWithLifecycle()
    val recipes = view?.state?.recipes.orEmpty()
    val insets = WindowInsets.safeDrawing.asPaddingValues()
    LazyColumn(
        Modifier.fillMaxSize().background(colors.paper),
        contentPadding = PaddingValues(
            start = 16.dp, end = 16.dp,
            top = insets.calculateTopPadding() + 20.dp, bottom = insets.calculateBottomPadding() + 20.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item(key = "header") {
            Column(Modifier.padding(bottom = 8.dp)) {
                Text("Recipes", style = MaterialTheme.typography.headlineLarge, color = colors.ink)
                Text(
                    if (recipes.size == 1) "1 recipe" else "${recipes.size} recipes",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.muted,
                )
            }
        }
        items(recipes, key = { it.id }) { recipe ->
            Row(
                Modifier.fillMaxWidth().background(colors.surface, CardShape).border(1.dp, colors.line, CardShape)
                    .padding(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // Photo placeholder; photos arrive in Task 4.
                Box(
                    Modifier.size(56.dp).background(colors.wash, CardShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(painterResource(Res.drawable.ic_image), null, tint = colors.muted, modifier = Modifier.size(22.dp))
                }
                Spacer(Modifier.size(14.dp))
                Text(
                    recipe.title,
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
