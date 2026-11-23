package app.cookbook.app.recipes

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.testTag
import app.cookbook.app.ui.PageHead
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

/** A read-only list of recipe titles with a title search (Task 1 and 2); Task 3 replaces it with the full library. */
@Composable
fun LibraryScreen(cookbook: Cookbook) {
    val colors = CookbookTheme.colors
    val view by cookbook.view.collectAsStateWithLifecycle()
    // Survives rotation, process death and switching tabs.
    var query by rememberSaveable { mutableStateOf("") }
    val all = view?.state?.recipes.orEmpty()
    val recipes = if (query.isBlank()) all else all.filter { it.title.contains(query.trim(), ignoreCase = true) }
    LazyColumn(
        Modifier.fillMaxSize().background(colors.paper),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item(key = "header") {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                PageHead("Your recipe library", "${all.size} recipes, ready for whatever sounds good.")
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    label = { Text("Search recipes") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("library-search"),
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
