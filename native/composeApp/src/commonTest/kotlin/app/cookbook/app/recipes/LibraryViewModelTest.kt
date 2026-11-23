package app.cookbook.app.recipes

import androidx.lifecycle.SavedStateHandle
import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryStore
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals

@OptIn(ExperimentalCoroutinesApi::class)
class LibraryViewModelTest {
    private class World(val scope: TestScope, val handle: SavedStateHandle = SavedStateHandle()) {
        private fun recipe(id: String, title: String) =
            blankRecipe(id, "2026-01-01T00:00:00.000Z").copy(title = title, createdAt = "2026-01-0${id.last()}T00:00:00.000Z", updatedAt = "u-$id")
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(recipe("r1", "Lemon soup"), recipe("r2", "Toast")))))
        val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { true }, dispatcher = dispatcher)
        fun vm() = LibraryViewModel(cookbook, handle, compute = dispatcher)
    }

    private suspend fun TestScope.world(handle: SavedStateHandle = SavedStateHandle()): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this, handle).also { it.cookbook.open() }
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    private fun titles(list: List<app.cookbook.core.domain.Recipe>?) = list!!.map { it.title }

    @Test fun resultsFollowTheFilters() = runTest {
        val w = world()
        val vm = w.vm()
        backgroundScope.launch { vm.results.collect {} }
        advanceUntilIdle()
        assertEquals(listOf("Toast", "Lemon soup"), titles(vm.results.value)) // newest first
        vm.update { it.copy(sort = "title") }
        advanceUntilIdle()
        assertEquals(listOf("Lemon soup", "Toast"), titles(vm.results.value))
    }

    @Test fun noResultIsPublishedUntilTheFirstSearchHasRun() = runTest {
        val w = world()
        val vm = w.vm()
        backgroundScope.launch { vm.results.collect {} }
        // Before anything is computed the result is "not known yet", never an empty list.
        assertEquals(null, vm.results.value)
        advanceUntilIdle()
        assertEquals(2, vm.results.value!!.size)
    }

    @Test fun theQueryIsDebouncedByTwoHundredMilliseconds() = runTest {
        val w = world()
        val vm = w.vm()
        backgroundScope.launch { vm.results.collect {} }
        advanceUntilIdle()
        vm.update { it.copy(query = "lemon") }
        advanceTimeBy(150); runCurrent()
        assertEquals(2, vm.results.value!!.size, "still the old results before the pause")
        advanceTimeBy(60); runCurrent()
        assertEquals(listOf("Lemon soup"), titles(vm.results.value))
        // Other filters apply at once.
        vm.update { it.copy(collection = "favorites") }
        runCurrent()
        assertEquals(emptyList(), titles(vm.results.value))
    }

    @Test fun filtersSurviveRecreationThroughTheSavedState() = runTest {
        val handle = SavedStateHandle()
        val first = world(handle).vm()
        first.update { it.copy(query = "soup", category = "Dinner", maxTime = 30, pantryReady = true, minRating = 4, sort = "time", tags = "quick") }
        val second = LibraryViewModel(world(handle).cookbook, handle, compute = Dispatchers.Default)
        assertEquals(first.filters.value, second.filters.value)
    }

    @Test fun theRouteSeedsTheCategoryAndCollectionOnlyTheFirstTime() = runTest {
        val handle = SavedStateHandle()
        val w = world(handle)
        val vm = LibraryViewModel(w.cookbook, handle, compute = w.dispatcher, category = "Dinner", status = "try")
        assertEquals("Dinner", vm.filters.value.category)
        assertEquals("try", vm.filters.value.collection)
        vm.update { it.copy(category = "") }
        val again = LibraryViewModel(w.cookbook, handle, compute = w.dispatcher, category = "Dinner", status = "try")
        assertEquals("", again.filters.value.category)
    }

    @Test fun favoriteSavesTheWebsitePayload() = runTest {
        val w = world()
        val vm = w.vm()
        val recipe = w.cookbook.view.value!!.state.recipes.first { it.id == "r1" }
        vm.favorite(recipe)
        advanceUntilIdle()
        // The change is queued for sending with the website's payload.
        val queued = w.store.outbox("user").single { it.type == "recipe.favorite" }
        val o = queued.payload as JsonObject
        assertEquals(JsonPrimitive("r1"), o["id"])
        assertEquals(JsonPrimitive(true), o["favorite"])
        assertEquals(JsonPrimitive("u-r1"), o["expectedUpdatedAt"])
    }
}
