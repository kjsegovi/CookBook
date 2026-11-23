package app.cookbook.app.recipes

import app.cookbook.core.domain.Availability
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.PantryItem
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.Requirement
import app.cookbook.core.domain.State
import app.cookbook.core.domain.canonical
import app.cookbook.core.domain.convert
import app.cookbook.core.domain.formatAmount
import app.cookbook.core.domain.inventoryIndex
import app.cookbook.core.domain.requirements
import app.cookbook.core.json.CookbookJson
import app.cookbook.core.json.jsNumberString
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlin.math.abs
import kotlin.math.roundToLong

// Pure parts of the website's RecipeDetail and CookForm (src/components/kitchen.tsx).

/** An ingredient's amount for [servings]: `i.amount === null ? '' : formatAmount(i.amount * servings / r.servings, i.unit)`. */
fun scaledAmount(line: IngredientLine, servings: Double, recipeServings: Double): String =
    line.amount?.let { formatAmount(it * servings / recipeServings, line.unit) } ?: ""

/** The line under "Ingredients": the original amounts, or the factor as `(servings / r.servings).toFixed(2)`. */
fun scaleNote(servings: Double, recipeServings: Double): String =
    if (servings == recipeServings) "Original recipe amounts." else toFixed2(servings / recipeServings) + "× the original recipe."

/** JavaScript's `toFixed(2)` for the sizes shown here. */
internal fun toFixed2(x: Double): String {
    val cents = (abs(x) * 100).roundToLong()
    return (if (x < 0 && cents != 0L) "-" else "") + (cents / 100) + "." + (cents % 100).toString().padStart(2, '0')
}

/** JavaScript's text for a number: 2 for 2.0, 1.5 for 1.5. */
fun number(x: Double): String = jsNumberString(x)

/** The "In your pantry" sentence for the ingredients' [status]. */
fun pantrySummary(status: List<Availability>): String =
    if (status.all { it.status == "ready" }) "You have the ingredients for these servings."
    else status.filter { it.status != "ready" }.joinToString(", ") { it.name + if (it.status == "check") " (check amount)" else "" } + " need a look."

/** The nutrition labels of the website's `NUTRIENT_LABELS`, with their units. */
val NUTRIENT_LABELS = listOf(
    "calories" to "Calories", "protein" to "Protein", "carbs" to "Carbohydrates", "fat" to "Fat",
    "fiber" to "Fiber", "sugar" to "Sugar", "sodium" to "Sodium",
)

fun nutrientUnit(key: String): String = when (key) { "calories" -> ""; "sodium" -> " mg"; else -> " g" }

/** One pantry deduction to review: how much of [pantryId] to take away ([amount] null leaves it unchanged). */
data class UsageRow(val pantryId: String, val amount: Double?, val unit: String, val name: String, val expected: String)

/**
 * What cooking [cooked] servings of [recipe] needs, and the pantry deductions proposed for it: each matching pantry
 * item covers what it can, in order. Each row carries the item as it was (`expected`), so the server refuses a review
 * made against stock that has changed since. Port of CookForm's `needs` and its usage effect.
 */
fun usageRows(state: State, recipe: Recipe, cooked: Double): Pair<List<Requirement>, List<UsageRow>> {
    val needs = requirements(state, listOf(recipe to cooked), inventoryIndex(state))
    val rows = mutableListOf<UsageRow>()
    for (n in needs) {
        var left = n.amount
        val wanted = canonical(state, n.name)
        for (p in state.pantry.filter { canonical(state, it.name) == wanted }) {
            val required = left?.let { convert(it, n.unit, p.unit) }
            val actual = if (required == null || p.amount == null) null else minOf(required, p.amount!!)
            rows += UsageRow(p.id, actual, p.unit, p.name, CookbookJson.encodeToString(PantryItem.serializer(), p))
            // `required` came from converting the other way, so this converts too; if not, the need is left as it is.
            if (left != null && actual != null) convert(actual, p.unit, n.unit)?.let { left = maxOf(0.0, left!! - it) }
        }
    }
    return needs to rows
}

/** The website's `cook` payload; `planId` only when cooking a planned meal. */
fun cookPayload(recipe: Recipe, entry: PlanEntry?, cooked: Double, eaten: Double, usage: List<UsageRow>, location: String): JsonObject =
    buildJsonObject {
        put("recipeId", recipe.id)
        entry?.let { put("planId", it.id) }
        put("cookServings", cooked)
        put("eatServings", eaten)
        putJsonArray("usage") {
            for (u in usage) addJsonObject {
                put("pantryId", u.pantryId)
                put("amount", u.amount?.let(::JsonPrimitive) ?: JsonNull)
                put("unit", u.unit)
                put("name", u.name)
                put("expected", u.expected)
            }
        }
        put("location", location)
    }

/** A recipe as a page to print, laid out like the website's print stylesheet: no photo, buttons or pantry notes. */
fun recipePrintHtml(recipe: Recipe, state: State, servings: Double): String {
    fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
    val out = StringBuilder()
    out.append("<!doctype html><html><head><meta charset=\"utf-8\"><title>").append(esc(recipe.title)).append("</title><style>")
    out.append("body{font-family:Georgia,serif;color:#24362d;margin:24px}h1{font-size:30px;margin:0 0 6px}h2{font-size:20px;margin:18px 0 8px}")
    out.append("p,li{font-family:-apple-system,Roboto,sans-serif;font-size:14px;line-height:1.55}.muted{color:#627067}")
    out.append(".content{display:grid;grid-template-columns:30% 1fr;gap:25px}li{break-inside:avoid}h3{font-size:15px;margin:10px 0 4px}</style></head><body>")
    out.append("<h1>").append(esc(recipe.title)).append("</h1>")
    out.append("<p class=\"muted\">").append(esc(recipeCategories(recipe).joinToString(" · ") + if (recipe.wantToTry) " · Want to try" else "")).append("</p>")
    if (recipe.description.isNotEmpty()) out.append("<p>").append(esc(recipe.description)).append("</p>")
    out.append("<p>Prep ").append(number(recipe.prepMinutes)).append(" min · Cook ").append(number(recipe.cookMinutes))
        .append(" min · ").append(number(recipe.servings)).append(" original servings</p>")
    if (recipe.sourceUrl.isNotEmpty()) out.append("<p>").append(esc(if (recipe.author.isNotEmpty()) "Recipe from " + recipe.author else "Original recipe"))
        .append(": ").append(esc(recipe.sourceUrl)).append("</p>")
    out.append("<div class=\"content\"><section><h2>Ingredients</h2><p class=\"muted\">Servings ").append(number(servings)).append(" · ")
        .append(esc(scaleNote(servings, recipe.servings))).append("</p><ul>")
    recipe.ingredients.forEachIndexed { index, i ->
        if (i.group.isNotEmpty() && i.group != recipe.ingredients.getOrNull(index - 1)?.group) out.append("</ul><h3>").append(esc(i.group)).append("</h3><ul>")
        val amount = scaledAmount(i, servings, recipe.servings)
        out.append("<li>")
        if (amount.isNotEmpty()) out.append("<strong>").append(esc(amount)).append("</strong> ")
        out.append(esc(i.name))
        if (i.note.isNotEmpty()) out.append(" <span class=\"muted\">").append(esc(i.note)).append("</span>")
        if (i.amount == null) out.append(" <span class=\"muted\">Amount to review · ").append(esc(i.raw.ifEmpty { "as needed" })).append("</span>")
        out.append("</li>")
    }
    out.append("</ul></section><section><h2>Let’s make it</h2><ol>")
    for (step in recipe.steps) out.append("<li>").append(esc(step)).append("</li>")
    out.append("</ol>")
    if (recipe.notes.isNotEmpty()) out.append("<h2>Your kitchen notes</h2><p>").append(esc(recipe.notes)).append("</p>")
    recipe.nutrition?.let { n ->
        out.append("<h2>Nutrition <span class=\"muted\">per serving").append(n.servingSize?.let { " (" + esc(it) + ")" } ?: "").append("</span></h2><p>")
        out.append(nutrientValues(n).joinToString(" · ") { (label, value) -> esc("$label $value") })
        out.append("</p>")
        n.text?.let { out.append("<p class=\"muted\">").append(esc(it)).append("</p>") }
        if (n.estimated == true) out.append("<p class=\"muted\">Estimated, not from the original recipe.</p>")
    }
    val related = recipe.related.mapNotNull { id -> state.recipes.firstOrNull { it.id == id } }
    if (related.isNotEmpty()) out.append("<h2>Goes well with</h2><p>").append(esc(related.joinToString(", ") { it.title })).append("</p>")
    out.append("</section></div></body></html>")
    return out.toString()
}

/** The nutrition values that are set, as (label, "value unit"). */
fun nutrientValues(n: app.cookbook.core.domain.Nutrition): List<Pair<String, String>> {
    val values = mapOf("calories" to n.calories, "protein" to n.protein, "carbs" to n.carbs, "fat" to n.fat, "fiber" to n.fiber, "sugar" to n.sugar, "sodium" to n.sodium)
    return NUTRIENT_LABELS.mapNotNull { (key, label) -> values[key]?.let { label to number(it) + nutrientUnit(key) } }
}
