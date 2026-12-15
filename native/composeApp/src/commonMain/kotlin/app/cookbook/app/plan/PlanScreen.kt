package app.cookbook.app.plan

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.recipes.CookDialog
import app.cookbook.app.recipes.PlanEntryDialog
import app.cookbook.app.recipes.number
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_left
import app.cookbook.app.resources.ic_arrow_right
import app.cookbook.app.resources.ic_check
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.app.ui.BannerText
import app.cookbook.app.ui.FormDialog
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.NumberField
import app.cookbook.app.ui.PageHead
import app.cookbook.app.ui.Picker
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.SecondaryButton
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.PreparedBatch
import app.cookbook.core.domain.State
import app.cookbook.core.domain.reserved
import org.jetbrains.compose.resources.DrawableResource
import org.jetbrains.compose.resources.painterResource

/**
 * The Plan tab (the website's plan section): the Week / Month toggle, the week grid or the month grid, and the forms
 * they open. A refused change shows here, or on its form while one is open.
 */
@Composable
fun PlanScreen(cookbook: Cookbook, onOpenRecipe: (String) -> Unit) {
    val vm = viewModel { PlanViewModel(cookbook, createSavedStateHandle()) }
    val state by vm.state.collectAsStateWithLifecycle()
    val mode by vm.mode.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    val dialog by vm.dialog.collectAsStateWithLifecycle()
    val saving by vm.saving.collectAsStateWithLifecycle()
    val colors = CookbookTheme.colors
    val s = state ?: return

    Column(
        Modifier.fillMaxSize().background(colors.paper).verticalScroll(rememberScrollState()).padding(16.dp).testTag("plan-screen"),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PageHead("A good week starts here.", "Plan a fresh meal, cook a bigger batch, save some for later.")
        if (error != null && dialog == null) Banner(BannerKind.Error, onDismiss = vm::dismissError) { BannerText(error!!) }
        ViewToggle(mode, vm::setMode)
        when (mode) {
            PlanMode.Week -> WeekScreen(vm, s, saving, onOpenRecipe)
            PlanMode.Month -> MonthScreen(vm, s, saving)
        }
    }

    // `dialog` is read before anything returns, so opening a form always recomposes this screen.
    val d = dialog ?: return
    val frozen = vm.dialogState ?: return
    val formError = error
    when (d) {
        is PlanDialog.Plan -> PlanEntryDialog(d.initial, frozen, formError, onSubmit = vm::savePlan, onDismiss = vm::closeDialog, saving = saving)
        is PlanDialog.Cook -> CookDialog(d.recipe, d.entry, frozen, formError, onSubmit = { vm.cook(d.entry, it) }, onDismiss = vm::closeDialog, saving = saving)
        is PlanDialog.Eat -> EatDialog(d.entry, d.batch, frozen, formError, saving, onEat = { amount -> if (d.entry != null) vm.eat(d.entry) else d.batch?.let { vm.eatFromBatch(it, amount) } }, onDismiss = vm::closeDialog)
        is PlanDialog.Batch -> BatchDialog(
            d.batch, frozen, formError, saving,
            onSave = { remaining, location -> vm.saveBatch(d.batch, remaining, location) },
            onEat = { vm.open(PlanDialog.Eat(null, d.batch)) },
            onDismiss = vm::closeDialog,
        )
    }
}

/** The website's `.view-toggle`: "Week" and "Month". */
@Composable
private fun ViewToggle(mode: PlanMode, onMode: (PlanMode) -> Unit) {
    val colors = CookbookTheme.colors
    val pill = RoundedCornerShape(999.dp)
    Row(Modifier.background(colors.surface, pill).border(1.dp, colors.line, pill).padding(3.dp)) {
        for ((m, label) in listOf(PlanMode.Week to "Week", PlanMode.Month to "Month")) {
            val active = m == mode
            Text(
                label,
                color = if (active) colors.surface else colors.muted,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier
                    .background(if (active) colors.green else colors.surface, pill)
                    .clickable(role = Role.Tab) { onMode(m) }
                    .semantics { selected = active }
                    .padding(horizontal = 16.dp, vertical = 7.dp)
                    .testTag("plan-mode-" + label.lowercase()),
            )
        }
    }
}

/** The website's `.week-picker`: previous, the period's title, next, and back to now. */
@Composable
internal fun PeriodPicker(title: String, previous: String, next: String, now: String, onShift: (Int) -> Unit, onNow: () -> Unit) {
    val colors = CookbookTheme.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        ArrowButton(Res.drawable.ic_arrow_left, previous) { onShift(-1) }
        Text(title, style = MaterialTheme.typography.headlineSmall, color = colors.ink, modifier = Modifier.testTag("plan-period"))
        ArrowButton(Res.drawable.ic_arrow_right, next) { onShift(1) }
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = onNow) { Text(now, color = colors.green, style = MaterialTheme.typography.labelLarge) }
        }
    }
}

@Composable
private fun ArrowButton(icon: DrawableResource, label: String, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = Modifier.size(36.dp)) {
        Icon(painterResource(icon), label, tint = CookbookTheme.colors.ink, modifier = Modifier.size(18.dp))
    }
}

/**
 * "Eat leftovers" (the website's `EatForm`): a planned leftover meal ([entry], its portions fixed), or portions eaten
 * straight from a [batch].
 */
@Composable
private fun EatDialog(
    entry: PlanEntry?, batch: PreparedBatch?, state: State, error: String?, saving: Boolean,
    onEat: (Double) -> Unit, onDismiss: () -> Unit,
) {
    var amount by rememberSaveable { mutableDoubleStateOf(entry?.eatServings ?: minOf(state.settings.servings, batch?.remaining ?: 0.0)) }
    FormDialog("Eat leftovers", onDismiss, error, tag = "eat-dialog") {
        Text(batch?.title ?: "Planned leftovers", style = MaterialTheme.typography.titleMedium, color = CookbookTheme.colors.ink)
        Text(
            if (batch != null) "${number(batch.remaining)} portions remain; ${number(batch.remaining - reserved(state, batch.id, entry?.id ?: ""))} are available for this meal."
            else "Cook the original batch first.",
            style = MaterialTheme.typography.bodyMedium, color = CookbookTheme.colors.ink,
        )
        if (entry != null) {
            // The website's field is read-only for a planned meal: it eats the portions planned.
            Muted("Portions eaten")
            Text(number(amount), style = MaterialTheme.typography.titleMedium, color = CookbookTheme.colors.ink, modifier = Modifier.testTag("eat-amount"))
        } else {
            NumberField(amount, { amount = it ?: 0.0 }, "Portions eaten", Modifier.fillMaxWidth().testTag("eat-amount"), blank = 0.0)
        }
        Muted("This reduces prepared portions only. Pantry ingredients are unchanged.")
        PrimaryButton(
            "Confirm meal eaten", onClick = { onEat(amount) },
            // The website's field needs at least a quarter portion.
            enabled = batch != null && amount >= 0.25 && !saving,
            modifier = Modifier.fillMaxWidth().testTag("eat-confirm"),
        ) { Icon(painterResource(Res.drawable.ic_check), null, Modifier.size(17.dp).padding(end = 4.dp)) }
    }
}

/** "Manage saved portions" (the website's `BatchForm`). */
@Composable
private fun BatchDialog(
    batch: PreparedBatch, state: State, error: String?, saving: Boolean,
    onSave: (Double, String) -> Unit, onEat: () -> Unit, onDismiss: () -> Unit,
) {
    val assigned = reserved(state, batch.id)
    var remaining by rememberSaveable { mutableDoubleStateOf(batch.remaining) }
    var location by rememberSaveable { mutableStateOf(batch.location) }
    FormDialog("Manage saved portions", onDismiss, error, tag = "batch-dialog") {
        Text(
            buildAnnotatedString {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(batch.title) }
                append("\n${number(assigned)} portions are assigned to upcoming meals.")
            },
            style = MaterialTheme.typography.bodyMedium, color = CookbookTheme.colors.ink,
        )
        NumberField(remaining, { remaining = it ?: 0.0 }, "Portions remaining", Modifier.fillMaxWidth().testTag("batch-remaining"), blank = 0.0)
        Picker("Location", location, listOf("Fridge" to "Fridge", "Freezer" to "Freezer"), "batch-location") { location = it }
        Muted("Adjust portions after a spill, a smaller yield, or discarding leftovers. Raw ingredients won’t change.")
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            SecondaryButton("Eat some now", onClick = onEat, modifier = Modifier.weight(1f))
            PrimaryButton(
                "Save portions", onClick = { onSave(remaining, location) },
                // The website's field cannot go below the portions already assigned.
                enabled = remaining >= assigned && !saving,
                modifier = Modifier.weight(1f).testTag("batch-save"),
            )
        }
    }
}
