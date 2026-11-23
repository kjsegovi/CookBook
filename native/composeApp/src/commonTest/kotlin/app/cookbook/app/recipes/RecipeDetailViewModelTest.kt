package app.cookbook.app.recipes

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
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

@OptIn(ExperimentalCoroutinesApi::class)
class RecipeDetailViewModelTest {
    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun aSecondTapOnSaveMealPlansOneMeal() = runTest {
        val dispatcher = coroutineContext[ContinuationInterceptor] as CoroutineDispatcher
        Dispatchers.setMain(dispatcher)
        val recipe = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Soup", steps = listOf("Simmer."))
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(recipe))))
        val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn = true), store, api, backgroundScope, { false }, dispatcher = dispatcher)
        cookbook.open()
        val vm = RecipeDetailViewModel(cookbook, "r1")
        vm.open(RecipeDialog.Plan)
        val payload = planPayload(PlanInitial(recipeId = "r1"), "cook", "r1", "2026-11-23", "Dinner", "", 2.0, 2.0, "")
        vm.submit("plan.save", payload)
        vm.submit("plan.save", payload)
        advanceUntilIdle()
        assertEquals(1, cookbook.view.value!!.state.plan.size)
        assertEquals(1, store.outbox("user").count { it.type == "plan.save" })
        assertNull(vm.dialog.value, "the form closed once saved")
        // A tap that arrives after the form has closed saves nothing.
        vm.submit("plan.save", payload)
        advanceUntilIdle()
        assertEquals(1, cookbook.view.value!!.state.plan.size)
    }
}
