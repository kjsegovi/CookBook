package app.cookbook.app.recipes

import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.PantryItem
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.json.CookbookJson
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class RecipeDetailLogicTest {
    private fun line(amount: Double?, unit: String = "cups") = IngredientLine("i", "flour", amount, unit, "", "", "a cup of flour")

    @Test fun scaledAmountMatchesTheWebsite() {
        // formatAmount(i.amount * servings / r.servings, i.unit): rounded to two decimals, JavaScript number text.
        assertEquals("0.33 cups", scaledAmount(line(1.0), servings = 1.0, recipeServings = 3.0))
        assertEquals("5 cups", scaledAmount(line(2.0), servings = 10.0, recipeServings = 4.0))
        assertEquals("1.25", scaledAmount(line(0.5, ""), servings = 10.0, recipeServings = 4.0))
        // No amount: nothing in bold; the line shows "Amount to review" instead.
        assertEquals("", scaledAmount(line(null), servings = 10.0, recipeServings = 4.0))
    }

    @Test fun scaleNoteMatchesTheWebsite() {
        assertEquals("Original recipe amounts.", scaleNote(4.0, 4.0))
        assertEquals("2.50× the original recipe.", scaleNote(10.0, 4.0))
        assertEquals("0.33× the original recipe.", scaleNote(1.0, 3.0))
    }

    @Test fun cookPayloadCarriesTheExpectedPantryRecordOfEachUsageLine() {
        val recipe = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
            title = "Rice", servings = 2.0,
            ingredients = listOf(IngredientLine("i1", "Rice", 300.0, "g", "", "", "300 g rice")),
        )
        val bag = PantryItem("p1", "rice", 0.25, "kg", "Pantry", "")
        val jar = PantryItem("p2", "Rice", 100.0, "g", "Pantry", "", extra = JsonObject(mapOf("brand" to JsonPrimitive("Any"))))
        val state = initialState().copy(recipes = listOf(recipe), pantry = listOf(bag, jar))

        val (needs, usage) = usageRows(state, recipe, cooked = 2.0)
        assertEquals(listOf(300.0), needs.map { it.amount })
        // The first matching item covers what it can (0.25 kg of 0.3 kg), the next one the rest (50 g).
        assertEquals(listOf("p1", "p2"), usage.map { it.pantryId })
        assertEquals(0.25, usage[0].amount!!, 1e-9)
        assertEquals(50.0, usage[1].amount!!, 1e-9)

        val payload = cookPayload(recipe, null, cooked = 2.0, eaten = 1.0, usage = usage, location = "Freezer")
        assertEquals(JsonPrimitive("r1"), payload["recipeId"])
        assertFalse("planId" in payload, "no plan entry: the website leaves planId undefined")
        assertEquals(JsonPrimitive(2.0), payload["cookServings"])
        assertEquals(JsonPrimitive(1.0), payload["eatServings"])
        assertEquals(JsonPrimitive("Freezer"), payload["location"])
        val rows = payload["usage"] as JsonArray
        assertEquals(2, rows.size)
        val second = rows[1] as JsonObject
        assertEquals(setOf("pantryId", "amount", "unit", "name", "expected"), second.keys)
        assertEquals(JsonPrimitive("g"), second["unit"])
        // `expected` is the pantry item as JSON, extra keys included, so the server can refuse a stale review.
        assertEquals(
            CookbookJson.encodeToJsonElement(PantryItem.serializer(), jar),
            CookbookJson.parseToJsonElement(second["expected"]!!.jsonPrimitive.content),
        )
    }

    @Test fun cookPayloadNamesThePlanEntryAndKeepsBlankAmountsAsNull() {
        val recipe = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Rice")
        val entry = PlanEntry("e1", "2026-11-23", "Dinner", "cook", "r1", "", 4.0, 2.0, false, "")
        val usage = listOf(UsageRow("p1", null, "g", "rice", "{}"))
        val payload = cookPayload(recipe, entry, cooked = 4.0, eaten = 2.0, usage = usage, location = "Fridge")
        assertEquals(JsonPrimitive("e1"), payload["planId"])
        assertEquals(JsonNull, ((payload["usage"] as JsonArray)[0] as JsonObject)["amount"])
    }

    @Test fun planPayloadForANewMealHasNoExpectedEntry() {
        val payload = planPayload(PlanInitial(recipeId = "r1"), "cook", "r1", "2026-11-23", "Dinner", "", 4.0, 2.0, "")
        assertEquals(setOf("kind", "recipeId", "date", "slot", "batchId", "cookServings", "eatServings", "note"), payload.keys)
        assertEquals(JsonPrimitive("r1"), payload["recipeId"])
    }

    @Test fun planPayloadForAnEditedMealSpreadsItAndGuardsIt() {
        val entry = PlanEntry("e1", "2026-11-23", "Dinner", "cook", "r1", "", 4.0, 2.0, false, "", auto = true)
        val payload = planPayload(PlanInitial(entry), "cook", "r1", "2026-11-24", "Lunch", "", 4.0, 2.0, "Guests")
        // `{ ...initial, ...fields }`: the id and other fields of the entry travel with the form's.
        assertEquals(JsonPrimitive("e1"), payload["id"])
        assertEquals(JsonPrimitive(true), payload["auto"])
        assertEquals(JsonPrimitive("2026-11-24"), payload["date"])
        assertEquals(JsonPrimitive("Guests"), payload["note"])
        assertEquals(
            CookbookJson.encodeToJsonElement(PlanEntry.serializer(), entry),
            CookbookJson.parseToJsonElement(payload["__expected"]!!.jsonPrimitive.content),
        )
    }
    @Test fun thePrintedPageEscapesTheRecipe() {
        val recipe = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
            title = "<script>alert(\"x\")</script> & co", steps = listOf("Mix <b>well</b> & \"serve\""),
            ingredients = listOf(IngredientLine("i1", "salt & <pepper>", 1.0, "", "", "", "")),
        )
        val html = recipePrintHtml(recipe, initialState(), 2.0)
        assertFalse("<script>" in html)
        assertFalse("<b>well" in html)
        assertTrue("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; co" in html)
        assertTrue("Mix &lt;b&gt;well&lt;/b&gt; &amp; &quot;serve&quot;" in html)
        assertTrue("salt &amp; &lt;pepper&gt;" in html)
    }
}
