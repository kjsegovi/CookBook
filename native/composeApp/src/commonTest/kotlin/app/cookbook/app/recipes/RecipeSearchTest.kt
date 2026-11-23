package app.cookbook.app.recipes

import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.PantryItem
import app.cookbook.core.domain.PreparedBatch
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.test.runTest
import kotlin.time.measureTime
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class RecipeSearchTest {
    private fun recipe(id: String, title: String, block: Recipe.() -> Recipe = { this }) =
        blankRecipe(id, "2026-01-01T00:00:00.000Z").copy(title = title, wantToTry = false, createdAt = "2026-01-0${id.last()}T00:00:00.000Z").block()

    private fun line(name: String, amount: Double? = 1.0, unit: String = "") = IngredientLine("i-$name", name, amount, unit, "", "", name)

    private fun stateOf(vararg recipes: Recipe, pantry: List<PantryItem> = emptyList(), batches: List<PreparedBatch> = emptyList()) =
        initialState().copy(recipes = recipes.toList(), pantry = pantry, batches = batches)

    private fun ids(state: State, f: LibraryFilters) = filterRecipes(state, f).map { it.id }

    @Test fun titlesDescriptionsIngredientsAndTagsAreSearchable() {
        val soup = recipe("r1", "Lemon soup") { copy(description = "Bright and light", ingredients = listOf(line("Orzo")), tags = listOf("Quick")) }
        val state = stateOf(soup, recipe("r2", "Toast"))
        for (q in listOf("lemon", "BRIGHT", "orzo", "quick")) assertEquals(listOf("r1"), ids(state, LibraryFilters(query = q)), q)
        assertEquals(listOf("r1", "r2").sorted(), ids(state, LibraryFilters()).sorted())
        assertTrue(recipeSearchText(soup).contains("orzo"))
    }

    @Test fun aParentCategoryIncludesItsChildren() {
        val pasta = recipe("r1", "Penne") { copy(category = "Dinner / Pasta", categories = listOf("Dinner / Pasta")) }
        val lunch = recipe("r2", "Salad") { copy(category = "Lunch", categories = listOf("Lunch")) }
        val both = recipe("r3", "Mixed") { copy(category = "Lunch", categories = listOf("Lunch", "Dinner / Soup")) }
        val state = stateOf(pasta, lunch, both)
        assertEquals(setOf("r1", "r3"), ids(state, LibraryFilters(category = "Dinner")).toSet())
        assertEquals(listOf("r1"), ids(state, LibraryFilters(category = "Dinner / Pasta")))
        // "Dinn" is not a parent of anything.
        assertEquals(emptyList(), ids(state, LibraryFilters(category = "Dinn")))
    }

    @Test fun categoryHelpersMatchTheWebsite() {
        val state = stateOf(recipe("r1", "Penne") { copy(category = "Dinner / Pasta", categories = listOf("Dinner / Pasta")) }).let {
            it.copy(settings = it.settings.copy(categories = listOf("Lunch")))
        }
        assertEquals(listOf("Dinner", "Dinner / Pasta", "Lunch"), allCategories(state))
        assertEquals("  Pasta", categoryLabel("Dinner / Pasta"))
        assertEquals("Dinner", categoryLabel("Dinner"))
    }

    @Test fun minRatingKeepsRecipesAtOrAboveIt() {
        val state = stateOf(recipe("r1", "A") { copy(rating = 5) }, recipe("r2", "B") { copy(rating = 3) }, recipe("r3", "C"))
        assertEquals(setOf("r1", "r2"), ids(state, LibraryFilters(minRating = 3)).toSet())
        assertEquals(listOf("r1"), ids(state, LibraryFilters(minRating = 4)))
    }

    @Test fun collectionsUseFlagsAndBatches() {
        val state = stateOf(
            recipe("r1", "A") { copy(wantToTry = true) }, recipe("r2", "B") { copy(favorite = true) }, recipe("r3", "C"),
            batches = listOf(PreparedBatch("b1", "r3", "C", 2.0, 4.0, "2026-01-02T00:00:00.000Z", "Fridge", "")),
        )
        assertEquals(listOf("r1"), ids(state, LibraryFilters(collection = "try")))
        assertEquals(listOf("r2"), ids(state, LibraryFilters(collection = "favorites")))
        assertEquals(listOf("r3"), ids(state, LibraryFilters(collection = "cooked")))
    }

    @Test fun everyListedTagMustMatchExactly() {
        val state = stateOf(
            recipe("r1", "A") { copy(tags = listOf("Quick", "Vegetarian")) }, recipe("r2", "B") { copy(tags = listOf("quick")) },
            recipe("r3", "C") { copy(tags = listOf("quicker")) },
        )
        assertEquals(setOf("r1", "r2"), ids(state, LibraryFilters(tags = "quick")).toSet())
        assertEquals(listOf("r1"), ids(state, LibraryFilters(tags = "Quick, vegetarian")))
    }

    @Test fun maxTimeNeedsATimeAndIsInclusive() {
        val state = stateOf(
            recipe("r1", "A") { copy(prepMinutes = 5.0, cookMinutes = 10.0) }, recipe("r2", "B") { copy(prepMinutes = 20.0, cookMinutes = 20.0) },
            recipe("r3", "C"),
        )
        assertEquals(listOf("r1"), ids(state, LibraryFilters(maxTime = 15)))
        assertEquals(setOf("r1", "r2"), ids(state, LibraryFilters(maxTime = 60)).toSet())
    }

    @Test fun pantryReadyUsesAvailabilityAtTheHouseholdServings() {
        val has = recipe("r1", "Has") { copy(servings = 2.0, ingredients = listOf(line("rice", 100.0, "g"))) }
        val lacks = recipe("r2", "Lacks") { copy(servings = 2.0, ingredients = listOf(line("rice", 100.0, "g"), line("saffron", 1.0, "g"))) }
        val base = stateOf(has, lacks, pantry = listOf(PantryItem("p1", "rice", 500.0, "g", "Pantry", "")))
        // The household cooks for 2 by default; asking for more makes "Has" short.
        val state = base.copy(settings = base.settings.copy(servings = 2.0))
        assertEquals(listOf("r1"), ids(state, LibraryFilters(pantryReady = true)))
        val big = base.copy(settings = base.settings.copy(servings = 20.0))
        assertEquals(emptyList(), ids(big, LibraryFilters(pantryReady = true)))
    }

    @Test fun sortOrdersMatchTheWebsite() {
        val state = stateOf(
            recipe("r1", "banana") { copy(rating = 3, prepMinutes = 30.0) },
            recipe("r2", "Apple") { copy(rating = 5, prepMinutes = 10.0) },
            recipe("r3", "cherry") { copy(rating = 5, prepMinutes = 20.0) },
        )
        assertEquals(listOf("r3", "r2", "r1"), ids(state, LibraryFilters(sort = "recent")))
        assertEquals(listOf("r2", "r1", "r3"), ids(state, LibraryFilters(sort = "title")))
        // Rating descending, ties by title.
        assertEquals(listOf("r2", "r3", "r1"), ids(state, LibraryFilters(sort = "rating")))
        assertEquals(listOf("r2", "r3", "r1"), ids(state, LibraryFilters(sort = "time")))
    }

    @Test fun searchOf2000RecipesStaysOffMainThread() = runTest {
        val recipes = (1..2000).map { n ->
            recipe("r1", "Recipe $n") { copy(id = "r$n", tags = listOf("tag${n % 7}"), ingredients = listOf(line("ingredient $n"), line("salt"))) }
        }
        val state = stateOf(*recipes.toTypedArray())
        var result = emptyList<Recipe>()
        val took = measureTime {
            result = withContext(Dispatchers.Default) {
                filterRecipes(state, LibraryFilters(query = "ingredient 19", tags = "tag3", sort = "title"))
            }
        }
        assertTrue(result.isNotEmpty() && result.all { "ingredient 19" in recipeSearchText(it) })
        assertTrue(took.inWholeMilliseconds < 200, "filtering 2000 recipes took $took")
    }
}
