package app.cookbook.app

import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.espresso.Espresso
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** Recipe detail and editor in the app frame, on fakes. Offline, so changes stay queued where the test can read them. */
class RecipeFlowTest {
    @get:Rule val rule = createComposeRule()

    private val scope = CoroutineScope(SupervisorJob())
    private val soup = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
        title = "Lemon soup", steps = listOf("Simmer."), categories = listOf("Sides", "Soups"), category = "Sides",
        ingredients = listOf(IngredientLine("i1", "lemon", 1.0, "", "", "", "1 lemon")),
        createdAt = "2026-01-02T00:00:00.000Z",
    )
    private val stew = blankRecipe("r2", "2026-01-01T00:00:00.000Z").copy(
        title = "Bean stew", steps = listOf("Stew."), categories = listOf("Soups"), category = "Soups",
        ingredients = listOf(IngredientLine("i2", "beans", 1.0, "", "", "", "1 beans")),
    )
    private val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(soup, stew)))).also { it.offline = true }
    private val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
    private val cookbook = Cookbook(TEST_CONFIG, FakeSession(true), store, api, scope, { false })

    @After fun tearDown() = scope.cancel()

    private fun launch() {
        runBlocking { cookbook.open() }
        rule.setContent { App(cookbook, emptyFlow()) }
        rule.waitUntil(10_000) { count(hasTestTag("tab-recipes")) > 0 }
    }

    private fun count(matcher: androidx.compose.ui.test.SemanticsMatcher) = rule.onAllNodes(matcher).fetchSemanticsNodes().size

    private fun openSoup() {
        rule.onNodeWithTag("tab-recipes").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("recipe-r1")) > 0 }
        rule.onNodeWithTag("recipe-r1").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("detail-title")) > 0 }
    }

    private fun SemanticsNodeInteraction.tap() = performScrollTo().performClick()

    @Test fun rateEditAndSeeTheNewTitle() {
        launch()
        openSoup()
        rule.onNodeWithTag("detail-title").assertTextEquals("Lemon soup")

        rule.onNodeWithContentDescription("4 stars").performClick()
        rule.waitUntil(5_000) { store.outbox("user").any { it.type == "recipe.rate" } }
        val rate = store.outbox("user").single { it.type == "recipe.rate" }.payload as JsonObject
        assertEquals(JsonPrimitive("r1"), rate["id"])
        assertEquals(JsonPrimitive(4), rate["rating"])
        rule.onNodeWithContentDescription("4 stars").assertIsSelected()

        rule.onNodeWithContentDescription("Edit recipe").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("editor-title")) > 0 }
        rule.onNodeWithText("Edit your recipe").assertExists()
        rule.onNodeWithTag("editor-title").performTextClearance()
        rule.onNodeWithTag("editor-title").performTextInput("Lemon soup deluxe")
        rule.onNodeWithTag("editor-save").tap()

        rule.waitUntil(5_000) { count(hasTestTag("detail-title")) > 0 }
        rule.onNodeWithTag("detail-title").assertTextEquals("Lemon soup deluxe")
        val save = store.outbox("user").last { it.type == "recipe.save" }.payload as JsonObject
        assertEquals(JsonPrimitive("Lemon soup deluxe"), save["title"])
        assertEquals(JsonPrimitive(soup.updatedAt), save["expectedUpdatedAt"])
    }

    @Test fun categoryChipsOpenTheLibraryForThatCategoryEveryTime() {
        launch()
        openSoup()
        // A library entry with no filters is already on the back stack; each category link still shows its category.
        rule.onNodeWithTag("category-Sides").tap()
        rule.waitUntil(5_000) { count(hasTestTag("library-count") and hasText("1 recipe")) > 0 }
        assertEquals(0, count(hasTestTag("recipe-r2")))

        Espresso.pressBack()
        rule.waitUntil(5_000) { count(hasTestTag("detail-title")) > 0 }
        rule.onNodeWithTag("category-Soups").tap()
        rule.waitUntil(5_000) { count(hasTestTag("library-count") and hasText("2 recipes")) > 0 }
        rule.waitUntil(5_000) { count(hasTestTag("recipe-r2")) > 0 }
    }
}
