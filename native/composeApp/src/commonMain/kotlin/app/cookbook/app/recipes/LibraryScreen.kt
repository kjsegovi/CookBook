package app.cookbook.app.recipes

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_right
import app.cookbook.app.resources.ic_check
import app.cookbook.app.resources.ic_chevron_down
import app.cookbook.app.resources.ic_clock
import app.cookbook.app.resources.ic_heart
import app.cookbook.app.resources.ic_heart_filled
import app.cookbook.app.resources.ic_image
import app.cookbook.app.resources.ic_search
import app.cookbook.app.resources.ic_sliders_horizontal
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.PageHead
import app.cookbook.app.ui.Stars
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.availability
import app.cookbook.core.domain.inventoryIndex
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.jetbrains.compose.resources.painterResource

/** Two columns on phones (under 600 dp), as many 160 dp cells as fit on tablets. */
internal val RecipeColumns = object : GridCells {
    override fun Density.calculateCrossAxisCellSizes(availableSize: Int, spacing: Int): List<Int> {
        val count = if (availableSize < 600.dp.roundToPx()) 2 else maxOf(2, (availableSize + spacing) / (160.dp.roundToPx() + spacing))
        val cell = (availableSize - spacing * (count - 1)) / count
        return List(count) { cell }
    }
}

/** The website shows its recipes 24 at a time. */
private const val PAGE = 24

/**
 * The recipe library (the website's `Library`): waiting drafts, search, filters, sort and the recipe grid.
 * [category] and [status] seed the filters from the route (`?category=`, `?status=`). [onImport] is null until the
 * import screen exists, and then hides the empty state's import button.
 */
@Composable
fun LibraryScreen(
    cookbook: Cookbook,
    category: String? = null,
    status: String? = null,
    onOpenRecipe: (String) -> Unit = {},
    onOpenDraft: (String) -> Unit = {},
    onImport: (() -> Unit)? = null,
) {
    val vm = viewModel { LibraryViewModel(cookbook, createSavedStateHandle(), category = category, status = status) }
    val filters by vm.filters.collectAsStateWithLifecycle()
    val results by vm.results.collectAsStateWithLifecycle()
    val view by cookbook.view.collectAsStateWithLifecycle()
    val state = view?.state ?: return
    LibraryContent(state, filters, results, vm::update, vm::favorite, onOpenRecipe, onOpenDraft, onImport)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LibraryContent(
    state: State,
    filters: LibraryFilters,
    results: List<Recipe>?,
    update: ((LibraryFilters) -> LibraryFilters) -> Unit,
    onFavorite: (Recipe) -> Unit,
    onOpenRecipe: (String) -> Unit,
    onOpenDraft: (String) -> Unit,
    onImport: (() -> Unit)?,
) {
    val colors = CookbookTheme.colors
    // The field keeps its own text, so typing never waits for the saved filters to come back.
    var query by rememberSaveable { mutableStateOf(filters.query) }
    var sheet by rememberSaveable { mutableStateOf(false) }
    var visible by rememberSaveable(filters) { mutableIntStateOf(PAGE) }
    // Null while the first search runs: show neither a count nor the empty state.
    val shown = results.orEmpty().take(visible)
    val ready by produceState(emptySet<String>(), shown, state.pantry, state.ingredients, state.settings.servings) {
        // Pantry availability for the cards on screen, off the main thread.
        value = withContext(Dispatchers.Default) {
            val inventory = inventoryIndex(state)
            shown.filter { r -> availability(state, r, state.settings.servings, inventory).all { it.status == "ready" } }.mapTo(HashSet()) { it.id }
        }
    }

    LazyVerticalGrid(
        columns = RecipeColumns,
        modifier = Modifier.fillMaxSize().background(colors.paper).testTag("library"),
        contentPadding = PaddingValues(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        fullWidth("header") {
            PageHead("Your recipe library", "${state.recipes.size} recipes, ready for whatever sounds good.")
        }
        if (state.drafts.isNotEmpty()) fullWidth("drafts") {
            DraftsList(state.drafts.map { it.id to it.recipe.title.ifEmpty { "Untitled recipe draft" } }, onOpenDraft)
        }
        fullWidth("toolbar") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it; update { f -> f.copy(query = it) } },
                    placeholder = { Text("Find a recipe, ingredient, or tag…") },
                    leadingIcon = { Icon(painterResource(Res.drawable.ic_search), null, tint = colors.muted, modifier = Modifier.size(20.dp)) },
                    singleLine = true,
                    shape = CardShape,
                    modifier = Modifier.fillMaxWidth().semantics { contentDescription = "Search recipes" }.testTag("library-search"),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedButton(onClick = { sheet = true }, border = BorderStroke(1.dp, colors.line), modifier = Modifier.testTag("library-filters")) {
                        Icon(painterResource(Res.drawable.ic_sliders_horizontal), null, tint = colors.green, modifier = Modifier.size(17.dp))
                        Spacer(Modifier.size(6.dp))
                        Text("Filters", color = colors.greenDark)
                    }
                    SortMenu(filters.sort) { sort -> update { it.copy(sort = sort) } }
                }
                if (results != null) Text(
                    "${results.size} ${if (results.size == 1) "recipe" else "recipes"}${if (filters.tags.isNotEmpty()) " · all listed tags must match" else ""}",
                    style = MaterialTheme.typography.bodySmall, color = colors.muted,
                    modifier = Modifier.testTag("library-count"),
                )
            }
        }
        if (results != null && results.isEmpty()) fullWidth("empty") {
            EmptyState(
                if (state.recipes.isEmpty()) "Your collection starts here" else "Nothing quite matches",
                if (state.recipes.isEmpty()) "Save a recipe link, or add one of your own." else "Try another search or clear a filter.",
                onImport,
            )
        }
        items(shown, key = { it.id }) { recipe ->
            RecipeCard(recipe, recipe.id in ready, onOpen = { onOpenRecipe(recipe.id) }, onFavorite = { onFavorite(recipe) })
        }
        if (results != null && results.size > visible) fullWidth("more") {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                OutlinedButton(onClick = { visible += PAGE }, border = BorderStroke(1.dp, colors.line)) {
                    Text("Show ${minOf(PAGE, results.size - visible)} more recipes", color = colors.greenDark)
                }
            }
        }
    }

    if (sheet) FiltersSheet(state, filters, results?.size ?: 0, update, onDismiss = { sheet = false })
}

private fun LazyGridScope.fullWidth(key: String, content: @Composable () -> Unit) =
    item(key = key, span = { GridItemSpan(maxLineSpan) }) { content() }

@Composable
private fun DraftsList(drafts: List<Pair<String, String>>, onOpen: (String) -> Unit) {
    val colors = CookbookTheme.colors
    Column(Modifier.fillMaxWidth().testTag("drafts-list"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Waiting for review", style = MaterialTheme.typography.titleLarge, color = colors.ink)
            Text(
                drafts.size.toString(), style = MaterialTheme.typography.labelLarge, color = colors.greenDark,
                modifier = Modifier.background(colors.wash, CardShape).padding(horizontal = 8.dp, vertical = 2.dp),
            )
        }
        for ((id, title) in drafts) {
            Row(
                Modifier.fillMaxWidth().clip(CardShape).background(colors.surface).border(1.dp, colors.line, CardShape)
                    .clickable { onOpen(id) }.padding(horizontal = 14.dp, vertical = 12.dp).testTag("draft-$id"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(Res.drawable.ic_arrow_right), null, tint = colors.green, modifier = Modifier.size(16.dp))
            }
        }
    }
}

@Composable
private fun SortMenu(sort: String, onSort: (String) -> Unit) {
    val colors = CookbookTheme.colors
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(
            onClick = { open = true }, border = BorderStroke(1.dp, colors.line),
            modifier = Modifier.semantics { contentDescription = "Sort recipes: ${SORTS.first { it.first == sort }.second}" }.testTag("library-sort"),
        ) {
            Text(SORTS.first { it.first == sort }.second, color = colors.greenDark)
            Spacer(Modifier.size(4.dp))
            Icon(painterResource(Res.drawable.ic_chevron_down), null, tint = colors.green, modifier = Modifier.size(16.dp))
        }
        DropdownMenu(open, onDismissRequest = { open = false }) {
            for ((value, label) in SORTS) DropdownMenuItem(text = { Text(label) }, onClick = { onSort(value); open = false })
        }
    }
}

private val SORTS = listOf("recent" to "Recently added", "title" to "A to Z", "rating" to "Highest rated", "time" to "Cooking time")

@OptIn(ExperimentalLayoutApi::class)
/** A card: photo, heart, title, category, time and servings, stars when rated, and the pantry and try labels. */
@Composable
private fun RecipeCard(recipe: Recipe, ready: Boolean, onOpen: () -> Unit, onFavorite: () -> Unit) {
    val colors = CookbookTheme.colors
    Column(
        Modifier.fillMaxWidth().clip(CardShape).background(colors.surface, CardShape).border(1.dp, colors.line, CardShape)
            .clickable(onClickLabel = "Open ${recipe.title}", onClick = onOpen).testTag("recipe-${recipe.id}"),
    ) {
        Box {
            PhotoSlot(recipe)
            IconButton(
                onClick = onFavorite,
                modifier = Modifier.align(Alignment.TopEnd).padding(4.dp).background(colors.surface, CircleShape)
                    .semantics {
                        contentDescription = (if (recipe.favorite) "Remove " else "Add ") + recipe.title + (if (recipe.favorite) " from favorites" else " to favorites")
                        stateDescription = if (recipe.favorite) "Favorite" else "Not a favorite"
                    }.testTag("favorite-${recipe.id}"),
            ) {
                Icon(
                    painterResource(if (recipe.favorite) Res.drawable.ic_heart_filled else Res.drawable.ic_heart), null,
                    tint = if (recipe.favorite) colors.danger else colors.ink, modifier = Modifier.size(18.dp),
                )
            }
        }
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(recipe.title, style = MaterialTheme.typography.titleMedium, color = colors.ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(recipe.category, style = MaterialTheme.typography.labelMedium, color = colors.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (recipe.rating > 0) Stars(recipe.rating, size = 14.dp)
            val minutes = recipe.prepMinutes + recipe.cookMinutes
            FlowRow(verticalArrangement = Arrangement.spacedBy(2.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(painterResource(Res.drawable.ic_clock), null, tint = colors.muted, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.size(4.dp))
                    Text(if (minutes > 0) "${number(minutes)} min" else "Time not set", style = MaterialTheme.typography.bodySmall, color = colors.muted)
                }
                Text("${number(recipe.servings)} servings", style = MaterialTheme.typography.bodySmall, color = colors.muted, maxLines = 1)
            }
            if (ready) Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(Res.drawable.ic_check), null, tint = colors.green, modifier = Modifier.size(13.dp))
                Spacer(Modifier.size(4.dp))
                Text("Pantry ready", style = MaterialTheme.typography.labelMedium, color = colors.green)
            }
            if (recipe.wantToTry) Text("Want to try", style = MaterialTheme.typography.labelMedium, color = colors.amber)
        }
    }
}

/** Where the photo goes; Task 4 puts the image here. */
@Composable
private fun PhotoSlot(@Suppress("UNUSED_PARAMETER") recipe: Recipe) {
    val colors = CookbookTheme.colors
    Box(Modifier.fillMaxWidth().aspectRatio(4f / 3f).background(colors.wash), contentAlignment = Alignment.Center) {
        Icon(painterResource(Res.drawable.ic_image), null, tint = colors.muted, modifier = Modifier.size(28.dp))
    }
}

/** JavaScript prints 2.0 as `2` and 1.5 as `1.5`. */
private fun number(x: Double): String = if (x == x.toLong().toDouble()) x.toLong().toString() else x.toString()

@Composable
private fun EmptyState(title: String, message: String, onImport: (() -> Unit)?) {
    val colors = CookbookTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(vertical = 24.dp).testTag("library-empty"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(title, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        Text(message, style = MaterialTheme.typography.bodyMedium, color = colors.muted)
        if (onImport != null) OutlinedButton(onClick = onImport, border = BorderStroke(1.dp, colors.line)) { Text("Import a recipe", color = colors.greenDark) }
    }
}

/** The website's filter drawer: "Find your next meal". */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FiltersSheet(
    state: State,
    filters: LibraryFilters,
    count: Int,
    update: ((LibraryFilters) -> LibraryFilters) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = CookbookTheme.colors
    var tags by remember { mutableStateOf(filters.tags) }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.surface) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Find your next meal", style = MaterialTheme.typography.headlineSmall, color = colors.ink)
            Picker("Category", filters.category, listOf("" to "All categories") + allCategories(state).map { it to categoryLabel(it) }, "filter-category") { v ->
                update { it.copy(category = v) }
            }
            Picker(
                "Rating", filters.minRating.toString(),
                listOf("0" to "Any rating") + (5 downTo 1).map { n -> n.toString() to "★".repeat(n) + if (n < 5) " or more" else "" }, "filter-rating",
            ) { v -> update { it.copy(minRating = v.toInt()) } }
            Picker(
                "Collection", filters.collection,
                listOf("" to "All recipes", "try" to "Want to try", "favorites" to "Favorites", "cooked" to "Tried & cooked"), "filter-collection",
            ) { v -> update { it.copy(collection = v) } }
            OutlinedTextField(
                value = tags,
                onValueChange = { tags = it; update { f -> f.copy(tags = it) } },
                label = { Text("Tags") },
                placeholder = { Text("quick, vegetarian") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().testTag("filter-tags"),
            )
            Picker(
                "Time", filters.maxTime?.toString().orEmpty(),
                listOf("" to "Any cooking time", "15" to "Up to 15 minutes", "30" to "Up to 30 minutes", "60" to "Up to 1 hour"), "filter-time",
            ) { v -> update { it.copy(maxTime = v.toIntOrNull()) } }
            Picker(
                "Pantry", if (filters.pantryReady) "ready" else "",
                listOf("" to "Any availability", "ready" to "Ready for ${number(state.settings.servings)} servings"), "filter-pantry",
            ) { v -> update { it.copy(pantryReady = v == "ready") } }
            TextButton(onClick = { tags = ""; update { it.copy(category = "", tags = "", collection = "", maxTime = null, pantryReady = false) } }) {
                Text("Clear filters", color = colors.green)
            }
            Button(onClick = onDismiss, colors = ButtonDefaults.buttonColors(containerColor = colors.green), modifier = Modifier.fillMaxWidth().testTag("filter-show")) {
                Text("Show $count ${if (count == 1) "recipe" else "recipes"}")
            }
        }
    }
}

/** A labelled single-choice field. */
@Composable
private fun Picker(label: String, value: String, options: List<Pair<String, String>>, tag: String, onSelect: (String) -> Unit) {
    val colors = CookbookTheme.colors
    var open by remember { mutableStateOf(false) }
    val current = options.firstOrNull { it.first == value }?.second ?: options.first().second
    Column {
        Text(label, style = MaterialTheme.typography.labelLarge, color = colors.muted)
        Box {
            OutlinedButton(
                onClick = { open = true }, border = BorderStroke(1.dp, colors.line), shape = CardShape,
                modifier = Modifier.fillMaxWidth().semantics { contentDescription = "$label: ${current.trim()}" }.testTag(tag),
            ) {
                Text(current, Modifier.weight(1f), color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(Res.drawable.ic_chevron_down), null, tint = colors.muted, modifier = Modifier.size(16.dp))
            }
            DropdownMenu(open, onDismissRequest = { open = false }) {
                for ((v, text) in options) DropdownMenuItem(text = { Text(text) }, onClick = { onSelect(v); open = false })
            }
        }
    }
}
