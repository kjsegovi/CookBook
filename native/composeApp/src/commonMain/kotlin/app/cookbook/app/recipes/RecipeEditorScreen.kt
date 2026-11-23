package app.cookbook.app.recipes

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.photos.RecipePhoto
import app.cookbook.app.photos.rememberPhotoPickers
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_left
import app.cookbook.app.resources.ic_camera
import app.cookbook.app.resources.ic_check
import app.cookbook.app.resources.ic_plus
import app.cookbook.app.resources.ic_upload
import app.cookbook.app.resources.ic_x
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.app.ui.BannerText
import app.cookbook.app.ui.ChipRow
import app.cookbook.app.ui.LabeledCheckbox
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.NumberField
import app.cookbook.app.ui.PageHead
import app.cookbook.app.ui.Picker
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.SecondaryButton
import app.cookbook.app.ui.SectionHead
import app.cookbook.app.ui.Stars
import app.cookbook.app.ui.TextInput
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.ImportDraft
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.NUTRIENTS
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import org.jetbrains.compose.resources.painterResource

/** Steps are separated by a blank line, as the website's `split(/\n\s*\n/)`. */
private val STEP_BREAK = Regex("\n\\s*\n")

/**
 * The recipe editor (the website's `RecipeEditor`): a new recipe ([recipeId] null), an existing one, or an import
 * draft's recipe ([draftId], the draft review). [onSaved] opens the saved recipe; [onBack] leaves without saving.
 */
@Composable
fun RecipeEditorScreen(cookbook: Cookbook, recipeId: String?, draftId: String?, onSaved: (String) -> Unit, onBack: () -> Unit) {
    val vm = viewModel { EditorViewModel(cookbook, recipeId, draftId, createSavedStateHandle()) }
    val recipe by vm.recipe.collectAsStateWithLifecycle()
    val state by vm.state.collectAsStateWithLifecycle()
    val draft by vm.draft.collectAsStateWithLifecycle()
    val newer by vm.newerVersionAvailable.collectAsStateWithLifecycle()
    val dirty by vm.dirty.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    val uploading by vm.uploading.collectAsStateWithLifecycle()
    val sourceText by vm.sourceText.collectAsStateWithLifecycle()
    val saved by vm.saved.collectAsStateWithLifecycle()
    val saving by vm.saving.collectAsStateWithLifecycle()
    LaunchedEffect(saved) { saved?.let(onSaved) }
    val s = state ?: return
    if (vm.missing) return MissingRecipe(onBack)

    val colors = CookbookTheme.colors
    Column(
        Modifier.fillMaxSize().background(colors.paper).verticalScroll(rememberScrollState()).padding(16.dp).testTag("recipe-editor"),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        TextButton(onClick = onBack) {
            Icon(painterResource(Res.drawable.ic_arrow_left), null, tint = colors.green, modifier = Modifier.size(17.dp))
            Spacer(Modifier.width(6.dp))
            Text("Back to recipes", color = colors.green)
        }
        PageHead(
            if (draftId != null) "Make this recipe yours" else if (vm.existing) "Edit your recipe" else "A new recipe to keep",
            if (draftId != null) "Review the imported details before adding it to your library." else "A few good details make it easy to cook again.",
        )
        // Reloading on purpose replaces the form, so a newer version never overwrites typed text by itself.
        if (newer) Banner(BannerKind.Warning, Modifier.testTag("editor-newer"), actions = {
            TextButton(onClick = vm::loadLatest, modifier = Modifier.testTag("editor-load-latest")) { Text("Load latest version", color = colors.green) }
        }) {
            BannerText("A newer version is available. Reload it before saving${if (dirty) " (your unsaved changes will be replaced)" else ""}.")
        }
        error?.let { Banner(BannerKind.Error, Modifier.testTag("editor-error"), onDismiss = vm::dismissError) { BannerText(it) } }
        draft?.let { ImportReview(it, sourceText, vm, blocked = newer || saving) }

        Details(recipe, vm)
        PhotoEditor(recipe, vm, uploading)
        Organisation(recipe, s, vm)
        IngredientsEditor(recipe, vm)
        Section("Instructions") {
            SyncedText(
                recipe.steps, { it.joinToString("\n\n") }, { it.split(STEP_BREAK) }, { steps -> vm.update { it.copy(steps = steps) } },
                "Separate each step with a blank line", "Start with the first step.\n\nThen add the next step.", Modifier.testTag("editor-steps"), minLines = 6,
            )
        }
        NutritionEditor(recipe, vm)
        RelatedEditor(recipe, s, vm)
        Section("Your kitchen notes") {
            TextInput(
                recipe.notes, { text -> vm.update { it.copy(notes = text) } }, "What would you tell yourself next time?",
                placeholder = "A little more lemon, a smaller pan, a variation worth keeping…", singleLine = false, minLines = 3,
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            SecondaryButton("Cancel", onBack)
            val ready = !uploading && !newer && !saving
            if (draftId != null) SecondaryButton("Keep as draft", vm::saveDraft, enabled = ready)
            PrimaryButton(
                if (saving) "Saving…" else if (draftId != null) "Save to recipe library" else "Save recipe",
                vm::save, Modifier.testTag("editor-save"), enabled = ready,
            ) {
                Icon(painterResource(Res.drawable.ic_check), null, Modifier.size(17.dp).padding(end = 4.dp))
            }
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = CookbookTheme.colors.ink)
        content()
    }
}

/**
 * A text field over a value stored in another shape (steps, tags): it keeps what is typed, and shows the value again
 * when it is changed elsewhere (a reload).
 */
@Composable
private fun <T> SyncedText(
    value: T, show: (T) -> String, parse: (String) -> T, onValue: (T) -> Unit,
    label: String, placeholder: String, modifier: Modifier = Modifier, minLines: Int = 1,
) {
    // Not saved state of its own: the form is (EditorViewModel), and the steps can be long.
    var text by remember { mutableStateOf(show(value)) }
    LaunchedEffect(value) { if (parse(text) != value) text = show(value) }
    TextInput(text, { text = it; onValue(parse(it)) }, label, modifier, placeholder = placeholder, singleLine = minLines == 1, minLines = minLines)
}

/** The draft review: the import's warnings and its source text, saved with the draft. */
@Composable
private fun ImportReview(draft: ImportDraft, sourceText: String, vm: EditorViewModel, blocked: Boolean) {
    val colors = CookbookTheme.colors
    // The plain-text clipboard; its suspend replacement has no common way yet to build a text entry.
    @Suppress("DEPRECATION") val clipboard = LocalClipboardManager.current
    Column(
        Modifier.fillMaxWidth().background(colors.wash, CardShape).padding(14.dp).testTag("import-review"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text("Import review", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        for (w in draft.warnings) Text(w, style = MaterialTheme.typography.bodyMedium, color = colors.muted)
        TextInput(sourceText, vm::setSourceText, "Recipe text or transcript", placeholder = "Paste the source recipe or video transcript here…", singleLine = false, minLines = 4)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            SecondaryButton("Save draft & source text", vm::saveDraft, enabled = !blocked)
            TextButton(onClick = {
                clipboard.setText(AnnotatedString(
                    "Use CookBook to read import draft ${draft.id}. Turn its source text into a recipe draft. Preserve the source, photo, and stated quantities; flag missing details. Save a review-only draft.",
                ))
            }) { Text("Copy request for assistant", color = colors.green) }
        }
        Muted("After your assistant finishes, refresh this page and load the latest version. Your draft stays private.")
    }
}

/** Name, description, servings and times. */
@Composable
private fun Details(r: Recipe, vm: EditorViewModel) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        TextInput(r.title, { text -> vm.update { it.copy(title = text) } }, "Recipe name", Modifier.testTag("editor-title"), placeholder = "What are we making?")
        TextInput(r.description, { text -> vm.update { it.copy(description = text) } }, "A little about it", placeholder = "The version you like, when to make it…", singleLine = false, minLines = 2)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            // A blank number is the website's Number(''), 0, which the save then refuses with its own message.
            NumberField(r.servings, { v -> vm.update { it.copy(servings = v ?: 0.0) } }, "Original servings", Modifier.weight(1f), blank = 0.0)
            NumberField(r.prepMinutes, { v -> vm.update { it.copy(prepMinutes = v ?: 0.0) } }, "Prep minutes", Modifier.weight(1f), blank = 0.0)
            NumberField(r.cookMinutes, { v -> vm.update { it.copy(cookMinutes = v ?: 0.0) } }, "Cook minutes", Modifier.weight(1f), blank = 0.0)
        }
    }
}

/** The photos, primary first: make another the main one, remove, add from the phone or from a link. */
@Composable
private fun PhotoEditor(r: Recipe, vm: EditorViewModel, uploading: Boolean) {
    val colors = CookbookTheme.colors
    val images = r.photoList()
    val pickers = rememberPhotoPickers(vm::addPhoto)
    var link by rememberSaveable { mutableStateOf("") }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        RecipePhoto(r.image, r.title, Modifier.fillMaxWidth().aspectRatio(4f / 3f).clip(CardShape), variant = "full")
        if (images.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            images.forEachIndexed { i, img ->
                Column(
                    Modifier.width(112.dp).border(2.dp, if (i == 0) colors.green else colors.line, CardShape).clip(CardShape).padding(4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    RecipePhoto(img, "", Modifier.fillMaxWidth().aspectRatio(1f).clip(CardShape))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (i > 0) TextButton(onClick = { vm.makeMainPhoto(img) }, modifier = Modifier.weight(1f)) { Text("Make main", color = colors.green) }
                        else Spacer(Modifier.weight(1f))
                        IconButton(onClick = { vm.removePhoto(img) }, modifier = Modifier.size(32.dp)) {
                            Icon(painterResource(Res.drawable.ic_x), "Remove photo ${i + 1}", tint = colors.ink, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            SecondaryButton(
                if (uploading) "Uploading…" else if (images.isNotEmpty()) "Add another photo" else "Upload a photo",
                pickers.chooseFromLibrary, enabled = !uploading && images.size < 12,
            ) { Icon(painterResource(Res.drawable.ic_upload), null, Modifier.size(16.dp).padding(end = 4.dp), tint = colors.green) }
            pickers.takePhoto?.let { take ->
                IconButton(onClick = take, enabled = !uploading && images.size < 12) {
                    Icon(painterResource(Res.drawable.ic_camera), "Take a photo", tint = colors.green, modifier = Modifier.size(20.dp))
                }
            }
            if (images.size == 1) TextButton(onClick = vm::removeAllPhotos) { Text("Remove photo", color = colors.green) }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextInput(link, { link = it }, "Add a photo link", Modifier.weight(1f), placeholder = "https://…", keyboardType = KeyboardType.Uri)
            SecondaryButton("Add", { if (vm.addPhotoLink(link)) link = "" }, enabled = link.isNotBlank())
        }
    }
}

/** Categories (the first is the main one), tags, source, author, rating and the two flags. */
@Composable
private fun Organisation(r: Recipe, s: State, vm: EditorViewModel) {
    val colors = CookbookTheme.colors
    val categories = recipeCategories(r)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row {
            Text("Categories ", style = MaterialTheme.typography.labelLarge, color = colors.ink)
            Text("(the first is the main one)", style = MaterialTheme.typography.labelLarge, color = colors.muted)
        }
        for (c in (s.settings.categories + categories).distinct()) {
            LabeledCheckbox(c, c in categories, { vm.toggleCategory(c, it) }, Modifier.testTag("editor-category-$c"))
        }
        SyncedText(
            r.tags, { it.joinToString(", ") }, { text -> text.split(',').map { it.trimStart() } }, { tags -> vm.update { it.copy(tags = tags) } },
            "Tags, separated by commas", "quick, freezer friendly",
        )
        TextInput(r.sourceUrl, { text -> vm.update { it.copy(sourceUrl = text) } }, "Original recipe or video link", placeholder = "https://…", keyboardType = KeyboardType.Uri)
        TextInput(r.author, { text -> vm.update { it.copy(author = text) } }, "Recipe author or creator")
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Rating ", style = MaterialTheme.typography.labelLarge, color = colors.ink)
            Stars(r.rating, size = 24.dp) { n -> vm.update { it.copy(rating = n) } }
        }
        LabeledCheckbox("Want to try", r.wantToTry, { v -> vm.update { it.copy(wantToTry = v) } })
        LabeledCheckbox("Favorite", r.favorite, { v -> vm.update { it.copy(favorite = v) } })
    }
}

/** The ingredient lines, one card each, and the paste box. */
@Composable
private fun IngredientsEditor(r: Recipe, vm: EditorViewModel) {
    val colors = CookbookTheme.colors
    var pasting by rememberSaveable { mutableStateOf(false) }
    var pasted by rememberSaveable { mutableStateOf("") }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SectionHead("Ingredients")
        Muted("Use the original recipe quantities. Leave an amount blank when it’s not specified.")
        // Keyed, so each card's typed amount stays with its ingredient when another is removed.
        for (i in r.ingredients) key(i.id) { IngredientCard(i, vm) }
        SecondaryButton("Add ingredient", vm::addIngredient) {
            Icon(painterResource(Res.drawable.ic_plus), null, Modifier.size(16.dp).padding(end = 4.dp), tint = colors.green)
        }
        TextButton(onClick = { pasting = !pasting }, modifier = Modifier.testTag("editor-paste-toggle")) { Text("Paste an ingredient list", color = colors.green) }
        if (pasting) {
            TextInput(pasted, { pasted = it }, "One ingredient per line", Modifier.testTag("editor-paste"), placeholder = "2 cups basmati rice\n1/2 tsp salt\n3 eggs", singleLine = false, minLines = 3)
            SecondaryButton("Add these ingredients", { vm.pasteIngredients(pasted); pasted = "" })
        }
    }
}

@Composable
private fun IngredientCard(i: IngredientLine, vm: EditorViewModel) {
    val colors = CookbookTheme.colors
    val change = { f: (IngredientLine) -> IngredientLine -> vm.changeIngredient(i.id, f) }
    Column(
        Modifier.fillMaxWidth().background(colors.surface, CardShape).border(1.dp, colors.line, CardShape).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextInput(i.name, { v -> change { it.copy(name = v) } }, "Ingredient name", Modifier.weight(1f).testTag("editor-ingredient-${i.id}"), placeholder = "e.g. basmati rice")
            IconButton(onClick = { vm.removeIngredient(i.id) }) {
                Icon(painterResource(Res.drawable.ic_x), "Remove ${i.name.ifEmpty { "ingredient" }}", tint = colors.ink, modifier = Modifier.size(17.dp))
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            NumberField(i.amount, { v -> change { it.copy(amount = v) } }, "Amount", Modifier.weight(1f), placeholder = "As needed")
            TextInput(i.unit, { v -> change { it.copy(unit = v) } }, "Unit", Modifier.weight(1f), placeholder = "g, cups…")
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextInput(i.group, { v -> change { it.copy(group = v) } }, "Ingredient group", Modifier.weight(1f), placeholder = "Group, e.g. sauce")
            TextInput(i.note, { v -> change { it.copy(note = v) } }, "Preparation note", Modifier.weight(1f), placeholder = "Preparation note")
        }
        if (i.raw.isNotEmpty() && i.amount == null) Muted("Original: ${i.raw}")
    }
}

/** "Nutrition per serving": each value optional; editing marks estimated values as the cook's own. */
@Composable
private fun NutritionEditor(r: Recipe, vm: EditorViewModel) {
    val n = r.nutrition
    val values = mapOf("calories" to n?.calories, "protein" to n?.protein, "carbs" to n?.carbs, "fat" to n?.fat, "fiber" to n?.fiber, "sugar" to n?.sugar, "sodium" to n?.sodium)
    Section("Nutrition per serving") {
        Muted("Optional. Leave blank what you don’t know.")
        for (row in NUTRIENTS.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (k in row) NumberField(
                values[k], { v -> vm.setNutrient(k, v) },
                k.replaceFirstChar { it.uppercase() } + when (k) { "calories" -> ""; "sodium" -> " (mg)"; else -> " (g)" },
                Modifier.weight(1f),
            )
            if (row.size == 1) Box(Modifier.weight(1f))
        }
        TextInput(n?.servingSize ?: "", vm::setServingSize, "Serving size", placeholder = "1 bowl")
        if (n?.estimated == true) Muted("These values were estimated. Editing them marks them as yours.")
    }
}

/** "Goes well with": linked recipes, and a picker for another. */
@Composable
private fun RelatedEditor(r: Recipe, s: State, vm: EditorViewModel) {
    val colors = CookbookTheme.colors
    Section("Goes well with") {
        Muted("Link sides, sauces or recipes you make together.")
        if (r.related.isNotEmpty()) ChipRow {
            for (id in r.related) Row(
                Modifier.background(colors.wash, CardShape).padding(start = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(s.recipes.firstOrNull { it.id == id }?.title ?: "Removed recipe", style = MaterialTheme.typography.labelLarge, color = colors.ink)
                IconButton(onClick = { vm.removeRelated(id) }, modifier = Modifier.size(32.dp)) {
                    Icon(painterResource(Res.drawable.ic_x), "Remove link", tint = colors.ink, modifier = Modifier.size(13.dp))
                }
            }
        }
        val choices = s.recipes.filter { it.id != r.id && it.id !in r.related }.sortedBy { it.title.lowercase() }
        Picker("Add a recipe", "", listOf("" to "Choose a recipe…") + choices.map { it.id to it.title }, "editor-related") { id ->
            if (id.isNotEmpty()) vm.addRelated(id)
        }
    }
}
