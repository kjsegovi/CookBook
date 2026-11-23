package app.cookbook.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import app.cookbook.app.recipes.LibraryScreen
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The library laid out at a fixed width. */
class LibraryLayoutTest {
    @get:Rule val rule = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob())

    @After fun tearDown() = scope.cancel()

    @Test fun twoCardsShareARowOnA360dpPhone() {
        val recipes = listOf("r1", "r2", "r3").map { blankRecipe(it, "2026-01-0${it.last()}T00:00:00.000Z").copy(title = "Recipe ${it.last()}", createdAt = "2026-01-0${it.last()}T00:00:00.000Z") }
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = recipes)))
        val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(true), store, api, scope, { true })
        runBlocking { cookbook.open() }
        rule.setContent { CookbookTheme { Box(Modifier.width(360.dp)) { LibraryScreen(cookbook) } } }
        // Newest first: r3, r2, r1.
        rule.waitUntil(5_000) { rule.onAllNodes(androidx.compose.ui.test.hasTestTag("recipe-r3")).fetchSemanticsNodes().isNotEmpty() }
        val first = rule.onNodeWithTag("recipe-r3").getUnclippedBoundsInRoot()
        val second = rule.onNodeWithTag("recipe-r2").getUnclippedBoundsInRoot()
        assertEquals("same row", first.top, second.top)
        assertTrue("side by side", second.left >= first.right)
        // The empty state never shows for a library that has recipes.
        assertEquals(0, rule.onAllNodes(androidx.compose.ui.test.hasTestTag("library-empty")).fetchSemanticsNodes().size)
        rule.onNodeWithTag("library-count").assertIsDisplayed()
    }
}
