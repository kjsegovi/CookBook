package app.cookbook.app

import app.cookbook.core.Cookbook
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.OutboxItem
import app.cookbook.core.store.Problem
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class AppViewModelTest {
    private class World(scope: TestScope) {
        val recipe = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
            title = "Lemon soup", steps = listOf("Simmer."),
            ingredients = listOf(IngredientLine("i1", "lemon", 1.0, "", "", "", "1 lemon")),
        )
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(recipe))))
        val store = MemoryStore().also {
            it.setLastAccount("user")
            it.writeSnapshot("user", api.snapshot)
        }
        val foreground = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
        val cookbook = Cookbook(
            TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { true },
            dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher,
        )
        val vm by lazy { AppViewModel(cookbook, foreground) }
    }

    private fun TestScope.world(): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this)
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun aForegroundEventBeforeTheCookbookIsOpenDoesNotRefresh() = runTest {
        val w = world()
        w.vm; advanceUntilIdle()
        w.foreground.emit(Unit); advanceUntilIdle()
        assertEquals(0, w.api.reads)
    }

    @Test fun eachForegroundEventRefreshesOnce() = runTest {
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        val before = w.api.reads
        w.vm; advanceUntilIdle()
        w.foreground.emit(Unit); advanceUntilIdle()
        assertEquals(before + 1, w.api.reads)
        w.foreground.emit(Unit); advanceUntilIdle()
        assertEquals(before + 2, w.api.reads)
    }

    @Test fun nothingRefreshesWithoutAForegroundEvent() = runTest {
        // Rotation recreates the activity but the process never leaves the foreground: no event, no read.
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        val before = w.api.reads
        w.vm; advanceUntilIdle()
        assertEquals(before, w.api.reads)
    }

    @Test fun refreshingIsTrueWhileARefreshRuns() = runTest {
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        assertEquals(false, w.vm.refreshing.value)
        w.vm.refresh()
        assertEquals(true, w.vm.refreshing.value)
        advanceUntilIdle()
        assertEquals(false, w.vm.refreshing.value)
    }

    @Test fun saveAsCopySendsANewRecipeSave() = runTest {
        val w = world()
        val problem = Problem(
            OutboxItem("p1", "recipe.update", buildJsonObject {
                put("recipeId", "r1")
                putJsonObject("changes") { put("title", "My soup") }
                put("expectedUpdatedAt", "2025-12-31T00:00:00.000Z")
            }, 1L),
            "This recipe changed on another device.", 409,
        )
        w.store.replaceProblems("user", listOf(problem))
        w.cookbook.open(); advanceUntilIdle()
        w.vm.saveAsCopy(problem); advanceUntilIdle()
        val (type, payload) = w.api.commands.single()
        assertEquals("recipe.save", type)
        val sent = payload as JsonObject
        assertEquals("My soup (my version)", (sent["title"] as kotlinx.serialization.json.JsonPrimitive).content)
        assertTrue((sent["id"] as kotlinx.serialization.json.JsonPrimitive).content != "r1", "a new recipe, not the original")
        assertTrue(w.store.problems("user").isEmpty())
    }
}
