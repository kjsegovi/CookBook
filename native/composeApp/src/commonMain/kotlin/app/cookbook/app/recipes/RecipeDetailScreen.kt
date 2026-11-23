package app.cookbook.app.recipes

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.photos.RecipePhoto
import app.cookbook.app.platform.LocalPlatformActions
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_left
import app.cookbook.app.resources.ic_arrow_right
import app.cookbook.app.resources.ic_arrow_up_right
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.resources.ic_calendar_days
import app.cookbook.app.resources.ic_check
import app.cookbook.app.resources.ic_chef_hat
import app.cookbook.app.resources.ic_clock
import app.cookbook.app.resources.ic_heart
import app.cookbook.app.resources.ic_heart_filled
import app.cookbook.app.resources.ic_leaf
import app.cookbook.app.resources.ic_pencil
import app.cookbook.app.resources.ic_printer
import app.cookbook.app.resources.ic_utensils
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.app.ui.BannerText
import app.cookbook.app.ui.Chip
import app.cookbook.app.ui.ChipRow
import app.cookbook.app.ui.ConfirmDialog
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.NumberField
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.SecondaryButton
import app.cookbook.app.ui.SectionHead
import app.cookbook.app.ui.Stars
import app.cookbook.app.ui.shortDate
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.availability
import app.cookbook.core.domain.inventoryIndex
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.jetbrains.compose.resources.DrawableResource
import org.jetbrains.compose.resources.painterResource

/**
 * A recipe (the website's `RecipeDetail`): rating, categories, photos, ingredients scaled to the servings chosen,
 * pantry status, steps to cross off, nutrition, related recipes and cooking history, with the cooking view (which
 * keeps the screen awake), printing, the cook and plan forms, and delete.
 */
@Composable
fun RecipeDetailScreen(
    cookbook: Cookbook,
    recipeId: String,
    onBack: () -> Unit,
    onEdit: () -> Unit,
    onDeleted: () -> Unit,
    onCategory: (String) -> Unit,
    onOpenRecipe: (String) -> Unit,
) {
    val vm = viewModel(key = "recipe-$recipeId") { RecipeDetailViewModel(cookbook, recipeId) }
    val state by vm.state.collectAsStateWithLifecycle()
    val recipe by vm.recipe.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    val dialog by vm.dialog.collectAsStateWithLifecycle()
    val saving by vm.saving.collectAsStateWithLifecycle()
    val s = state ?: return
    val r = recipe ?: return MissingRecipe(onBack)

    RecipeDetailContent(r, s, error.takeIf { dialog == null }, vm, onBack, onEdit, onDeleted, onCategory, onOpenRecipe)

    val frozen = vm.dialogState
    when (dialog) {
        RecipeDialog.Cook -> if (frozen != null) CookDialog(r, null, frozen, error, onSubmit = { vm.submit("cook", it) }, onDismiss = vm::closeDialog, saving = saving)
        RecipeDialog.Plan -> if (frozen != null) PlanEntryDialog(PlanInitial(recipeId = r.id), frozen, error, onSubmit = { vm.submit("plan.save", it) }, onDismiss = vm::closeDialog, saving = saving)
        null -> {}
    }
}

@Composable
private fun RecipeDetailContent(
    r: Recipe,
    s: State,
    error: String?,
    vm: RecipeDetailViewModel,
    onBack: () -> Unit,
    onEdit: () -> Unit,
    onDeleted: () -> Unit,
    onCategory: (String) -> Unit,
    onOpenRecipe: (String) -> Unit,
) {
    val colors = CookbookTheme.colors
    val actions = LocalPlatformActions.current
    var servings by rememberSaveable(r.id) { mutableDoubleStateOf(r.servings) }
    var cooking by rememberSaveable { mutableStateOf(false) }
    var checks by rememberSaveable { mutableStateOf(listOf<String>()) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }
    val toggle = { id: String -> checks = if (id in checks) checks - id else checks + id }

    // The cooking view keeps the screen on, as long as it is open.
    DisposableEffect(cooking) {
        actions.keepScreenOn(cooking)
        onDispose { if (cooking) actions.keepScreenOn(false) }
    }

    Column(
        Modifier.fillMaxSize().background(colors.paper).verticalScroll(rememberScrollState()).padding(16.dp).testTag("recipe-detail"),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = onBack, modifier = Modifier.testTag("detail-back")) {
                Icon(painterResource(Res.drawable.ic_arrow_left), null, tint = colors.green, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text("Your recipes", color = colors.green)
            }
            Spacer(Modifier.weight(1f))
            ToolButton(Res.drawable.ic_printer, "Print recipe") { actions.printRecipe(r.title, recipePrintHtml(r, s, servings)) }
            ToolButton(Res.drawable.ic_pencil, "Edit recipe", onEdit)
            IconButton(
                onClick = vm::favorite,
                modifier = Modifier.semantics { stateDescription = if (r.favorite) "Favorite" else "Not a favorite" }.testTag("detail-favorite"),
            ) {
                Icon(
                    painterResource(if (r.favorite) Res.drawable.ic_heart_filled else Res.drawable.ic_heart),
                    if (r.favorite) "Remove from favorites" else "Add to favorites",
                    tint = if (r.favorite) colors.danger else colors.ink, modifier = Modifier.size(20.dp),
                )
            }
        }
        // While a form is open, its refusal shows on the form instead.
        if (error != null) Banner(BannerKind.Error, onDismiss = vm::dismissError) { BannerText(error) }

        Intro(r, cooking, onRate = vm::rate, onCategory = onCategory, onPlan = { vm.open(RecipeDialog.Plan) }, onCooking = { cooking = !cooking })
        Photos(r)
        Ingredients(r, s, servings, { servings = it }, checks, toggle, cooking)
        Steps(r, checks, toggle, cooking, onCook = { vm.open(RecipeDialog.Cook) })
        Extras(r, s, onOpenRecipe)

        TextButton(onClick = { confirmDelete = true }, modifier = Modifier.testTag("detail-delete")) {
            Text("Delete recipe", color = colors.danger)
        }
    }

    if (confirmDelete) ConfirmDialog(
        title = "Delete recipe",
        message = "Delete ${r.title}? This cannot be undone.",
        confirmLabel = "Delete",
        destructive = true,
        onConfirm = { confirmDelete = false; vm.delete(onDeleted) },
        onDismiss = { confirmDelete = false },
    )
}

@Composable
private fun ToolButton(icon: DrawableResource, label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(painterResource(icon), label, tint = CookbookTheme.colors.ink, modifier = Modifier.size(20.dp))
    }
}

/** Title, stars, categories, description, times, source, tags and the two main actions. */
@Composable
private fun Intro(r: Recipe, cooking: Boolean, onRate: (Int) -> Unit, onCategory: (String) -> Unit, onPlan: () -> Unit, onCooking: () -> Unit) {
    val colors = CookbookTheme.colors
    val actions = LocalPlatformActions.current
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(r.title, Modifier.semantics { heading() }.testTag("detail-title"), style = MaterialTheme.typography.headlineLarge, color = colors.ink)
        Stars(r.rating, size = 24.dp, onRate = onRate)
        Row(Modifier.horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (c in recipeCategories(r)) Chip(c, Modifier.testTag("category-$c")) { onCategory(c) }
            if (r.wantToTry) Text("· Want to try", style = MaterialTheme.typography.labelLarge, color = colors.amber)
        }
        if (r.description.isNotEmpty()) Text(r.description, style = MaterialTheme.typography.bodyLarge, color = colors.muted)
        ChipRow {
            Meta(Res.drawable.ic_clock, "Prep ${number(r.prepMinutes)} min")
            Meta(Res.drawable.ic_chef_hat, "Cook ${number(r.cookMinutes)} min")
            Meta(Res.drawable.ic_utensils, "${number(r.servings)} original servings")
        }
        if (r.sourceUrl.isNotEmpty()) TextButton(onClick = { actions.openUrl(r.sourceUrl) }, modifier = Modifier.testTag("detail-source")) {
            Text(if (r.author.isNotEmpty()) "Recipe from ${r.author}" else "Original recipe", color = colors.green)
            Spacer(Modifier.width(4.dp))
            Icon(painterResource(Res.drawable.ic_arrow_up_right), null, tint = colors.green, modifier = Modifier.size(16.dp))
        }
        if (r.tags.isNotEmpty()) ChipRow { for (t in r.tags) Chip(t) }
        ChipRow {
            PrimaryButton("Add to meal plan", onPlan, Modifier.testTag("detail-plan")) {
                Icon(painterResource(Res.drawable.ic_calendar_days), null, Modifier.size(17.dp).padding(end = 4.dp))
            }
            SecondaryButton(if (cooking) "Exit cooking view" else "Cooking view", onCooking, Modifier.testTag("detail-cooking")) {
                Icon(painterResource(Res.drawable.ic_book_open), null, Modifier.size(17.dp).padding(end = 4.dp), tint = colors.green)
            }
        }
    }
}

@Composable
private fun Meta(icon: DrawableResource, text: String) {
    val colors = CookbookTheme.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(icon), null, tint = colors.green, modifier = Modifier.size(17.dp))
        Spacer(Modifier.width(5.dp))
        Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.ink)
    }
}

/** The main photo, and a strip to choose another when there are several. */
@Composable
private fun Photos(r: Recipe) {
    val colors = CookbookTheme.colors
    val images = r.photoList()
    var chosen by rememberSaveable(r.id) { mutableStateOf(r.image) }
    val photo = chosen.takeIf { it in images } ?: r.image
    RecipePhoto(photo, r.title, Modifier.fillMaxWidth().aspectRatio(4f / 3f).clip(CardShape), variant = "full")
    if (images.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()).semantics { contentDescription = "Recipe photos" }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        images.forEachIndexed { i, img ->
            Box(
                Modifier.size(72.dp).clip(CardShape)
                    .border(2.dp, if (img == photo) colors.green else colors.line, CardShape)
                    .selectable(selected = img == photo, role = Role.Button) { chosen = img }
                    .semantics { contentDescription = "Show photo ${i + 1}" },
            ) { RecipePhoto(img, "", Modifier.fillMaxSize()) }
        }
    }
}

/** The ingredients at the servings chosen, crossed off as they are used, and what the pantry has for them. */
@Composable
private fun Ingredients(r: Recipe, s: State, servings: Double, onServings: (Double) -> Unit, checks: List<String>, toggle: (String) -> Unit, cooking: Boolean) {
    val colors = CookbookTheme.colors
    val status by produceState<String?>(null, r, s.pantry, s.ingredients, servings) {
        value = withContext(Dispatchers.Default) { pantrySummary(availability(s, r, servings, inventoryIndex(s))) }
    }
    Panel {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Ingredients", Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
            NumberField(servings, { if (it != null && it > 0) onServings(it) }, "Servings", Modifier.width(120.dp).testTag("detail-servings"))
        }
        Muted(scaleNote(servings, r.servings))
        r.ingredients.forEachIndexed { index, i ->
            if (i.group.isNotEmpty() && i.group != r.ingredients.getOrNull(index - 1)?.group) {
                Text(i.group, Modifier.padding(top = 6.dp), style = MaterialTheme.typography.titleSmall, color = colors.ink)
            }
            val crossed = i.id in checks
            CheckLine(crossed, { toggle(i.id) }, Modifier.testTag("ingredient-${i.id}")) {
                val amount = scaledAmount(i, servings, r.servings)
                Text(
                    buildAnnotatedString {
                        if (amount.isNotEmpty()) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("$amount ") }
                        append(i.name)
                    },
                    style = MaterialTheme.typography.bodyLarge.copy(fontSize = if (cooking) 16.sp else 15.sp),
                    color = if (crossed) colors.muted else colors.ink,
                    textDecoration = if (crossed) TextDecoration.LineThrough else null,
                )
                if (i.note.isNotEmpty()) Muted(i.note)
                if (i.amount == null) Muted("Amount to review · ${i.raw.ifEmpty { "as needed" }}")
            }
        }
        Column(Modifier.fillMaxWidth().background(colors.surface, CardShape).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(Res.drawable.ic_leaf), null, tint = colors.green, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text("In your pantry", style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
            Text(status ?: "", style = MaterialTheme.typography.bodyMedium, color = colors.muted, modifier = Modifier.testTag("pantry-summary"))
        }
    }
}

/** A line with a checkbox that crosses it off. */
@Composable
private fun CheckLine(checked: Boolean, onToggle: () -> Unit, modifier: Modifier = Modifier, lead: (@Composable () -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val colors = CookbookTheme.colors
    Row(modifier.fillMaxWidth().toggleable(checked, role = Role.Checkbox) { onToggle() }.padding(vertical = 4.dp), verticalAlignment = Alignment.Top) {
        Checkbox(checked, onCheckedChange = null, colors = CheckboxDefaults.colors(checkedColor = colors.green))
        Spacer(Modifier.width(10.dp))
        lead?.invoke()
        Column(Modifier.weight(1f), content = content)
    }
}

/** "Let’s make it": numbered steps to cross off, then "Mark as cooked". */
@Composable
private fun Steps(r: Recipe, checks: List<String>, toggle: (String) -> Unit, cooking: Boolean, onCook: () -> Unit) {
    val colors = CookbookTheme.colors
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Let’s make it", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        r.steps.forEachIndexed { i, step ->
            val crossed = "step$i" in checks
            CheckLine(crossed, { toggle("step$i") }, Modifier.testTag("step-$i"), lead = {
                Box(
                    Modifier.padding(end = 10.dp).size(26.dp).background(if (crossed) colors.green else colors.wash, CircleShape),
                    contentAlignment = Alignment.Center,
                ) { Text("${i + 1}", style = MaterialTheme.typography.labelLarge, color = if (crossed) colors.surface else colors.greenDark) }
            }) {
                Text(
                    step,
                    style = MaterialTheme.typography.bodyLarge.copy(fontSize = if (cooking) 20.sp else 16.sp, lineHeight = if (cooking) 36.sp else 24.sp),
                    color = if (crossed) colors.muted else colors.ink,
                    textDecoration = if (crossed) TextDecoration.LineThrough else null,
                )
            }
        }
        Panel {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(Res.drawable.ic_chef_hat), null, tint = colors.green, modifier = Modifier.size(27.dp))
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text("Made something good?", style = MaterialTheme.typography.titleMedium, color = colors.ink)
                    Muted("Record what you used and save any portions for another day.")
                }
            }
            PrimaryButton("Mark as cooked", onCook, Modifier.testTag("detail-cook")) {
                Icon(painterResource(Res.drawable.ic_check), null, Modifier.size(17.dp).padding(end = 4.dp))
            }
        }
    }
}

/** Notes, nutrition, related recipes and cooking history. */
@Composable
private fun Extras(r: Recipe, s: State, onOpenRecipe: (String) -> Unit) {
    val colors = CookbookTheme.colors
    if (r.notes.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("Your kitchen notes", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        Text(r.notes, style = MaterialTheme.typography.bodyLarge, color = colors.ink)
    }
    r.nutrition?.let { n ->
        Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.testTag("detail-nutrition")) {
            Text(
                buildAnnotatedString {
                    append("Nutrition ")
                    withStyle(SpanStyle(color = colors.muted, fontSize = 15.sp)) { append("per serving" + (n.servingSize?.let { " ($it)" } ?: "")) }
                },
                Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink,
            )
            for ((label, value) in nutrientValues(n)) Row(Modifier.fillMaxWidth()) {
                Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = colors.muted)
                Text(value, style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
            n.text?.let { Muted(it) }
            if (n.estimated == true) Muted("Estimated, not from the original recipe.")
        }
    }
    val related = r.related.mapNotNull { id -> s.recipes.firstOrNull { it.id == id } }
    if (related.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Goes well with", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
        for (x in related) Row(
            Modifier.fillMaxWidth().clip(CardShape).clickable { onOpenRecipe(x.id) }.padding(vertical = 10.dp).testTag("related-${x.id}"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(x.title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = colors.ink)
            Icon(painterResource(Res.drawable.ic_arrow_right), null, tint = colors.green, modifier = Modifier.size(16.dp))
        }
    }
    val history = s.batches.filter { it.recipeId == r.id }.sortedByDescending { it.preparedAt }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.testTag("cook-history")) {
        SectionHead("Cooking history")
        if (history.isEmpty()) Muted("Your first cook is still to come.")
        for (b in history) Text(
            "${shortDate(b.preparedAt.take(10))} · Cooked ${number(b.cookedServings)} servings · ${number(b.remaining)} remaining",
            style = MaterialTheme.typography.bodyMedium, color = colors.ink,
        )
    }
}

/** The website's `.ingredients-panel` box. */
@Composable
private fun Panel(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxWidth().background(CookbookTheme.colors.wash, CardShape).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), content = content,
    )
}

/** "This recipe isn’t here": opened from a link to a recipe someone has since removed. */
@Composable
internal fun MissingRecipe(onBack: () -> Unit) {
    val colors = CookbookTheme.colors
    Column(
        Modifier.fillMaxSize().background(colors.paper).padding(24.dp).testTag("recipe-missing"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
    ) {
        Icon(painterResource(Res.drawable.ic_book_open), null, tint = colors.green, modifier = Modifier.size(32.dp))
        Text("This recipe isn’t here", style = MaterialTheme.typography.titleLarge, color = colors.ink)
        Text("It may have been removed by someone in your household.", style = MaterialTheme.typography.bodyMedium, color = colors.muted)
        PrimaryButton("Back to recipes", onBack)
    }
}
