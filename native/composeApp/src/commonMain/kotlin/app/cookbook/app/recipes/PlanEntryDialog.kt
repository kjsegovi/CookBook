package app.cookbook.app.recipes

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_chef_hat
import app.cookbook.app.resources.ic_refrigerator
import app.cookbook.app.ui.Chip
import app.cookbook.app.ui.DateField
import app.cookbook.app.ui.FormDialog
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.NumberField
import app.cookbook.app.ui.Picker
import app.cookbook.app.ui.PortionStrip
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.TextInput
import app.cookbook.app.ui.shortDate
import app.cookbook.app.ui.today
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.State
import app.cookbook.core.domain.reserved
import app.cookbook.core.json.CookbookJson
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.jetbrains.compose.resources.painterResource

/** The meal slots, in the website's order. */
val SLOTS = listOf("Breakfast", "Lunch", "Dinner", "Snack")

/**
 * Where the plan form starts (the website's `initial`): an [entry] to edit, or the fields the button that opened it
 * fills in (a recipe, a date and slot, or a batch of leftovers).
 */
data class PlanInitial(
    val entry: PlanEntry? = null,
    val date: String? = entry?.date,
    val slot: String? = entry?.slot,
    val kind: String? = entry?.kind,
    val recipeId: String? = entry?.recipeId,
    val batchId: String? = entry?.batchId,
    val cookServings: Double? = entry?.cookServings,
    val eatServings: Double? = entry?.eatServings,
    val note: String? = entry?.note,
)

/** A batch that leftovers can come from: one already cooked, or a larger cooking planned. */
data class BatchOption(val id: String, val title: String, val available: Double, val location: String)

/** The website's PlanForm `options`: cooked batches with portions left, then planned cooking with portions to spare. */
fun batchOptions(state: State, editingId: String?): List<BatchOption> {
    val except = editingId ?: ""
    return state.batches.filter { it.remaining > 0 }.map { BatchOption(it.id, it.title, it.remaining - reserved(state, it.id, except), it.location) } +
        state.plan.filter { it.kind == "cook" && !it.done && it.id != editingId && it.cookServings > it.eatServings }.map { p ->
            BatchOption(
                p.id, state.recipes.firstOrNull { it.id == p.recipeId }?.title ?: "Planned batch",
                p.cookServings - p.eatServings - reserved(state, p.id, except), "Planned " + shortDate(p.date),
            )
        }
}

/**
 * The website's `plan.save` payload: the entry being edited (if any) with the form's fields over it, and the entry as
 * it was opened (`__expected`) so a change made elsewhere meanwhile is refused instead of overwritten.
 */
fun planPayload(
    initial: PlanInitial, kind: String, recipeId: String, date: String, slot: String, batchId: String,
    cookServings: Double, eatServings: Double, note: String,
): JsonObject {
    val entry = initial.entry
    val base = entry?.let { CookbookJson.encodeToJsonElement(PlanEntry.serializer(), it).jsonObject } ?: emptyMap()
    val fields = linkedMapOf(
        "kind" to JsonPrimitive(kind), "recipeId" to JsonPrimitive(recipeId), "date" to JsonPrimitive(date), "slot" to JsonPrimitive(slot),
        "batchId" to JsonPrimitive(batchId), "cookServings" to JsonPrimitive(cookServings), "eatServings" to JsonPrimitive(eatServings),
        "note" to JsonPrimitive(note),
    )
    if (entry != null) fields["__expected"] = JsonPrimitive(CookbookJson.encodeToString(PlanEntry.serializer(), entry))
    return JsonObject(base + fields)
}

/**
 * "Plan a meal" (the website's `PlanForm`): cook a recipe, or eat leftovers from a batch. [onSubmit] receives the
 * `plan.save` payload; the caller saves it and closes the form, or shows the refusal as [error]; while it is [saving]
 * the button is off.
 */
@Composable
fun PlanEntryDialog(
    initial: PlanInitial,
    state: State,
    error: String?,
    onSubmit: (JsonObject) -> Unit,
    onDismiss: () -> Unit,
    saving: Boolean = false,
) {
    var kind by rememberSaveable { mutableStateOf(initial.kind ?: "cook") }
    var recipeId by rememberSaveable { mutableStateOf(initial.recipeId ?: state.recipes.firstOrNull()?.id ?: "") }
    var cooked by rememberSaveable { mutableDoubleStateOf(initial.cookServings ?: state.settings.servings) }
    var eaten by rememberSaveable { mutableDoubleStateOf(initial.eatServings ?: state.settings.servings) }
    var date by rememberSaveable { mutableStateOf(initial.date ?: today()) }
    var slot by rememberSaveable { mutableStateOf(initial.slot ?: "Dinner") }
    var batchId by rememberSaveable { mutableStateOf(initial.batchId ?: "") }
    var note by rememberSaveable { mutableStateOf(initial.note ?: "") }
    val options = batchOptions(state, initial.entry?.id)

    FormDialog("Plan a meal", onDismiss, error, tag = "plan-dialog") {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Chip("Cook a recipe", Modifier.testTag("plan-kind-cook"), selected = kind == "cook", leading = { Icon(painterResource(Res.drawable.ic_chef_hat), null, Modifier.size(16.dp)) }) { kind = "cook" }
            Chip("Eat leftovers", Modifier.testTag("plan-kind-leftover"), selected = kind == "leftover", leading = { Icon(painterResource(Res.drawable.ic_refrigerator), null, Modifier.size(16.dp)) }) { kind = "leftover" }
        }
        DateField("Date", date, { date = it }, tag = "plan-date", modifier = Modifier.fillMaxWidth())
        Picker("Meal", slot, SLOTS.map { it to it }, "plan-slot") { slot = it }
        if (kind == "cook") {
            Picker("Recipe", recipeId, listOf("" to "Choose a recipe") + state.recipes.map { it.id to it.title }, "plan-recipe") { recipeId = it }
            NumberField(cooked, { cooked = it ?: 0.0 }, "Servings to cook", Modifier.fillMaxWidth().testTag("plan-cook-servings"), blank = 0.0)
            NumberField(eaten, { eaten = it ?: 0.0 }, "Servings to eat now", Modifier.fillMaxWidth().testTag("plan-eat-servings"), blank = 0.0)
            PortionStrip(cooked, eaten)
        } else {
            Picker(
                "Prepared or planned batch", batchId,
                listOf("" to "Choose a batch") + options.map { it.id to "${it.title} · ${number(it.available)} unassigned · ${it.location}" }, "plan-batch",
            ) { batchId = it }
            NumberField(eaten, { eaten = it ?: 0.0 }, "Portions for this meal", Modifier.fillMaxWidth().testTag("plan-portions"), blank = 0.0)
            if (options.isEmpty()) Muted("Plan a larger cooking batch or cook a recipe first. Its saved portions will appear here.")
        }
        TextInput(note, { note = it }, "Meal note", placeholder = "Anything to remember")
        // The website's form requires a recipe, or a batch, before it can be sent.
        val ready = if (kind == "cook") recipeId.isNotEmpty() else batchId.isNotEmpty()
        PrimaryButton(
            if (saving) "Saving…" else "Save meal",
            onClick = { onSubmit(planPayload(initial, kind, recipeId, date, slot, if (kind == "cook") "" else batchId, cooked, eaten, note)) },
            enabled = ready && date.isNotEmpty() && !saving,
            modifier = Modifier.fillMaxWidth().testTag("plan-save"),
        )
    }
}
