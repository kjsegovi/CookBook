package app.cookbook.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ActivityScenario
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.OutboxItem
import app.cookbook.core.store.Problem
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Shows [App] on the cookbook that [FrameTest] set up; a plain activity, so the test can recreate it as a rotation does. */
class FrameTestActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val cookbook = checkNotNull(FrameTest.cookbook)
        setContent { App(cookbook, emptyFlow()) }
    }
}

/** The app frame on fakes: no network, deterministic. */
class FrameTest {
    @get:Rule val rule = createEmptyComposeRule()

    private val scope = CoroutineScope(SupervisorJob())
    private val api = FakeApi(Snapshot("household", 1, initialState().let { it.copy(recipes = listOf(blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
        title = "Lemon soup", steps = listOf("Simmer."),
        ingredients = listOf(IngredientLine("i1", "lemon", 1.0, "", "", "", "1 lemon")),
    ))) }))
    private val store = MemoryStore().also {
        it.setLastAccount("user")
        it.writeSnapshot("user", api.snapshot)
    }
    private var scenario: ActivityScenario<FrameTestActivity>? = null

    private fun launch(signedIn: Boolean = true, online: Boolean = true) {
        api.offline = !online
        cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn), store, api, scope, { online })
        scenario = ActivityScenario.launch(FrameTestActivity::class.java)
        rule.waitUntil(10_000) { rule.onAllNodesWithTagCount("tab-home") > 0 }
    }

    private fun androidx.compose.ui.test.junit4.ComposeTestRule.onAllNodesWithTagCount(tag: String) =
        onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().size

    @After fun tearDown() {
        scenario?.close()
        scope.cancel()
        cookbook = null
    }

    @Test fun bottomBarNavigatesBetweenTabs() {
        launch()
        rule.onNodeWithTag("tab-home").assertIsSelected()
        rule.onNodeWithText("Your kitchen, all together.").assertIsDisplayed()
        for ((tab, title) in listOf(
            "tab-recipes" to "Your recipe library",
            "tab-plan" to "A good week starts here.",
            "tab-pantry" to "What’s in your kitchen",
            "tab-shop" to "A little less to think about.",
            "tab-home" to "Your kitchen, all together.",
        )) {
            rule.onNodeWithTag(tab).performClick()
            rule.onNodeWithTag(tab).assertIsSelected()
            rule.onNodeWithText(title).assertIsDisplayed()
        }
        // Menus and Settings are in the top bar.
        rule.onNodeWithTag("action-menus").performClick()
        rule.onNodeWithText("Menus worth making again.").assertIsDisplayed()
        rule.onNodeWithTag("action-settings").performClick()
        rule.onNodeWithText("Your kitchen settings").assertIsDisplayed()
    }

    @Test fun opensOfflineToSavedCookbook() {
        // Signed in earlier, now no session and no connection: the saved cookbook opens, not the sign-in screen.
        launch(signedIn = false, online = false)
        rule.onNodeWithTag("tab-home").assertIsSelected()
        rule.onNodeWithText("Your kitchen, all together.").assertIsDisplayed()
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("sync-banner") > 0 }
        rule.onNodeWithTag("sync-banner").assertTextContains("You’re offline.", substring = true)
        // The session is gone too, so the banner offers to sign in again.
        rule.onNodeWithText("Sign in").assertIsDisplayed()
        assertEquals(0, rule.onAllNodes(androidx.compose.ui.test.hasText("Welcome to your kitchen.")).fetchSemanticsNodes().size)
    }

    @Test fun stateSurvivesRecreation() {
        launch()
        rule.onNodeWithTag("tab-recipes").performClick()
        rule.onNodeWithTag("library-search").performTextInput("soup")
        rule.onNodeWithText("Lemon soup").assertIsDisplayed()
        rule.waitForIdle()
        val reads = api.reads

        // Rotation: the process stays in the foreground, so no foreground event and no refresh.
        scenario!!.recreate()
        rule.waitUntil(10_000) { rule.onAllNodesWithTagCount("tab-home") > 0 }

        rule.onNodeWithTag("tab-recipes").assertIsSelected()
        rule.onNodeWithTag("library-search").assertTextContains("soup")
        // Recreating is not coming back to the app: no second refresh.
        rule.waitForIdle()
        assertEquals(reads, api.reads)
    }

    @Test fun libraryFiltersFavoritesAndEmptyResults() {
        launch()
        rule.onNodeWithTag("tab-recipes").performClick()
        rule.onNodeWithText("Lemon soup").assertIsDisplayed()
        rule.onNodeWithTag("library-count").assertTextContains("1 recipe", substring = true)

        // The heart toggles the favorite and the card's label follows.
        rule.onNodeWithContentDescription("Add Lemon soup to favorites").performClick()
        rule.waitUntil(5_000) { rule.onAllNodes(hasContentDescription("Remove Lemon soup from favorites")).fetchSemanticsNodes().isNotEmpty() }

        // The filter sheet counts what it would show.
        rule.onNodeWithTag("library-filters").performClick()
        rule.onNodeWithText("Find your next meal").assertIsDisplayed()
        rule.onNodeWithTag("filter-show").assertTextContains("Show 1 recipe")
        rule.onNodeWithTag("filter-show").performClick()

        rule.onNodeWithTag("library-search").performTextInput("nothing like this")
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("library-empty") > 0 }
        rule.onNodeWithText("Nothing quite matches").assertIsDisplayed()
    }

    @Test fun signingInAgainKeepsTheTabAndTypedText() {
        // No session: the banner offers to sign in. Going there and back must not reset the frame.
        launch(signedIn = false, online = false)
        rule.onNodeWithTag("tab-recipes").performClick()
        rule.onNodeWithTag("library-search").performTextInput("soup")
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("sync-banner") > 0 }

        rule.onNodeWithText("Sign in").performClick()
        rule.onNodeWithText("Welcome to your kitchen.").assertIsDisplayed()
        rule.onNodeWithText("Back to my cookbook").performClick()

        rule.onNodeWithTag("tab-recipes").assertIsSelected()
        rule.onNodeWithTag("library-search").assertTextContains("soup")
    }

    @Test fun backClosesTheSignInOverlay() {
        launch(signedIn = false, online = false)
        rule.onNodeWithTag("tab-recipes").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("sync-banner") > 0 }
        rule.onNodeWithText("Sign in").performClick()
        rule.onNodeWithText("Welcome to your kitchen.").assertIsDisplayed()

        androidx.test.espresso.Espresso.pressBack()

        // The overlay is gone, the frame is on the same tab, and the app is still running.
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasText("Welcome to your kitchen.")).fetchSemanticsNodes().isEmpty() }
        rule.onNodeWithTag("tab-recipes").assertIsSelected()
        assertTrue(scenario!!.state.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED))
    }

    @Test fun problemCardKeepMineRetries() {
        store.replaceProblems("user", listOf(Problem(
            OutboxItem("p1", "recipe.update", buildJsonObject {
                put("recipeId", "r1")
                put("changes", buildJsonObject { put("title", "My soup") })
                put("expectedUpdatedAt", "2025-12-31T00:00:00.000Z")
            }, 1L),
            "This recipe changed on another device.", 409,
        )))
        launch()
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("problem-p1") > 0 }
        rule.onNodeWithText("Recipe edit not synced.", substring = true).assertIsDisplayed()
        for (button in listOf("Keep mine", "Save mine as a copy", "Keep theirs")) rule.onNodeWithText(button).assertIsDisplayed()

        rule.onNodeWithText("Keep mine").performClick()

        // The change is sent again, now checked against the latest version, and the card is gone.
        rule.waitUntil(10_000) { api.commands.isNotEmpty() && rule.onAllNodesWithTagCount("problem-p1") == 0 }
        val (type, payload) = api.commands.single()
        assertEquals("recipe.update", type)
        assertEquals(JsonPrimitive("2026-01-01T00:00:00.000Z"), (payload as JsonObject)["expectedUpdatedAt"])
        assertTrue(store.problems("user").isEmpty())
    }

    @Test fun otherProblemsOfferDiscard() {
        store.replaceProblems("user", listOf(Problem(
            OutboxItem("p2", "shopping.toggle", buildJsonObject { put("id", "s1") }, 1L),
            "Something went wrong.", 500,
        )))
        launch()
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("problem-p2") > 0 }
        rule.onNodeWithText("Discard").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTagCount("problem-p2") == 0 }
        assertEquals(0, api.commands.size)
    }

    companion object {
        /** Read by [FrameTestActivity], which the test recreates. */
        @Volatile var cookbook: Cookbook? = null
    }
}
