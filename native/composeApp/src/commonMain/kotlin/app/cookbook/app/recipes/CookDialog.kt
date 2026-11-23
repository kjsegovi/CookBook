package app.cookbook.app.recipes

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_check
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.FormDialog
import app.cookbook.app.ui.LabeledCheckbox
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.NumberField
import app.cookbook.app.ui.Picker
import app.cookbook.app.ui.PortionStrip
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.shortDate
import app.cookbook.app.ui.today
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.Requirement
import app.cookbook.core.domain.State
import app.cookbook.core.domain.autoLeftovers
import app.cookbook.core.domain.formatAmount
import app.cookbook.core.domain.reserved
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import org.jetbrains.compose.resources.painterResource
import kotlin.math.roundToLong

/**
 * "Cook & save some for later" (the website's `CookForm`): servings cooked and eaten, where the rest is kept, and the
 * pantry deductions to review. [state] is the cookbook as it was when the form opened, so the review is checked
 * against what it showed. [onSubmit] receives the `cook` payload; the caller saves it and closes the form, or shows
 * the refusal as [error]; while it is [saving] the button is off. [entry] is the planned meal being cooked, if any.
 */
@Composable
fun CookDialog(
    recipe: Recipe,
    entry: PlanEntry?,
    state: State,
    error: String?,
    onSubmit: (JsonObject) -> Unit,
    onDismiss: () -> Unit,
    saving: Boolean = false,
) {
    val colors = CookbookTheme.colors
    var cooked by rememberSaveable { mutableDoubleStateOf(entry?.cookServings ?: recipe.servings) }
    var eaten by rememberSaveable { mutableDoubleStateOf(entry?.eatServings ?: state.settings.servings) }
    var location by rememberSaveable { mutableStateOf("Fridge") }
    var reviewed by rememberSaveable { mutableStateOf(false) }
    // The proposed deductions follow the servings cooked, as on the website (an edit is replaced when they change).
    val proposal by produceState<Pair<List<Requirement>, List<UsageRow>>?>(null, cooked) {
        value = withContext(Dispatchers.Default) { usageRows(state, recipe, cooked) }
    }
    // The cook's own amounts, by row, for the current servings cooked: "" leaves the stock unchanged.
    var edits by rememberSaveable(cooked) { mutableStateOf(mapOf<Int, String>()) }
    val needs = proposal?.first.orEmpty()
    val usage = proposal?.second.orEmpty().mapIndexed { i, row ->
        edits[i]?.let { text -> row.copy(amount = text.trim().replace(',', '.').toDoubleOrNull()) } ?: row
    }

    FormDialog("Cook & save some for later", onDismiss, error, tag = "cook-dialog") {
        Text(
            buildAnnotatedString {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = colors.ink)) { append(recipe.title) }
                append("\nReview what you actually used before updating your pantry.")
            },
            style = MaterialTheme.typography.bodyMedium, color = colors.muted,
        )
        NumberField(cooked, { cooked = it ?: 0.0 }, "Servings cooked", Modifier.fillMaxWidth().testTag("cook-servings"), blank = 0.0)
        NumberField(eaten, { eaten = it ?: 0.0 }, "Servings eaten now", Modifier.fillMaxWidth().testTag("cook-eaten"), blank = 0.0)
        PortionStrip(cooked, eaten)
        AutoLeftoverNote(state, entry, maxOf(0.0, cooked - eaten))
        Picker("Keep remaining portions in", location, listOf("Fridge" to "Fridge", "Freezer" to "Freezer"), "cook-location") { location = it }

        Column(
            Modifier.fillMaxWidth().background(colors.wash, CardShape).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text("Pantry deductions", style = MaterialTheme.typography.titleMedium, color = colors.ink)
            Muted("Only the measured amounts below will be deducted. Blank amounts leave stock unchanged.")
            for (n in needs) Row(Modifier.fillMaxWidth()) {
                Text(n.name, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = colors.ink)
                Text(
                    if (n.amount == null) "Amount to review" else formatAmount(n.amount, n.unit) + " needed",
                    style = MaterialTheme.typography.labelLarge, color = colors.ink,
                )
            }
            usage.forEachIndexed { i, u ->
                val stock = state.pantry.firstOrNull { it.id == u.pantryId }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(u.name, style = MaterialTheme.typography.bodyMedium, color = colors.ink)
                        Muted("${stock?.location} · ${formatAmount(stock?.amount, u.unit)} on hand")
                    }
                    androidx.compose.material3.OutlinedTextField(
                        value = edits[i] ?: u.amount?.let(::number).orEmpty(),
                        onValueChange = { text -> edits = edits + (i to text) },
                        placeholder = { Text("Unchanged") },
                        singleLine = true,
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal),
                        modifier = Modifier.width(120.dp).semantics { contentDescription = "Deduct ${u.name}" }.testTag("deduct-$i"),
                    )
                    Text(u.unit, style = MaterialTheme.typography.bodySmall, color = colors.muted)
                }
            }
            if (needs.any { !it.present || it.uncertain || (it.missing ?: 0.0) > 0 }) {
                Text(
                    "Some ingredients are missing or unmeasured. Confirm your actual usage below; ingredients without measured stock will stay unchanged.",
                    style = MaterialTheme.typography.bodySmall, color = colors.amber,
                )
            }
        }
        LabeledCheckbox("I reviewed these pantry deductions and remaining portions.", reviewed, { reviewed = it }, Modifier.testTag("cook-reviewed"))
        PrimaryButton(
            if (saving) "Saving…" else "Confirm cooked meal",
            onClick = { onSubmit(cookPayload(recipe, entry, cooked, eaten, usage, location)) },
            // The website's form requires the review to be ticked.
            enabled = reviewed && proposal != null && !saving,
            modifier = Modifier.fillMaxWidth().testTag("cook-confirm"),
        ) { Icon(painterResource(Res.drawable.ic_check), null, Modifier.size(17.dp).padding(end = 4.dp)) }
    }
}

/** The website's `AutoLeftoverNote`: the leftover meals cooking this would plan, or why there are none. */
@Composable
private fun AutoLeftoverNote(state: State, entry: PlanEntry?, remaining: Double) {
    val colors = CookbookTheme.colors
    val batchId = entry?.id ?: ""
    val meals = autoLeftovers(state, batchId, remaining, entry?.date ?: today())
    if (meals.isEmpty()) {
        Muted(if (remaining > 0) "Auto leftovers are off in Kitchen settings, or these portions are already planned." else "Nothing left over from this meal.")
        return
    }
    val assigned = meals.sumOf { it.second }
    val unplanned = maxOf(0.0, ((remaining - reserved(state, batchId) - assigned) * 100).roundToLong() / 100.0)
    val slot = entry?.slot ?: "Dinner"
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for ((date, portions) in meals) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(shortDate(date, weekday = true), style = MaterialTheme.typography.labelMedium, color = colors.muted)
                Text(number(portions), style = MaterialTheme.typography.labelLarge, color = colors.ink)
            }
        }
        Text(
            "Planned as $slot leftovers: ${meals.size} ${if (meals.size == 1) "meal" else "meals"}" +
                (if (unplanned != 0.0) ", ${number(unplanned)} more ${if (unplanned == 1.0) "portion" else "portions"} left unplanned" else "") + ".",
            style = MaterialTheme.typography.bodySmall, color = colors.ink,
        )
    }
}
