package app.cookbook.app.plan

import androidx.lifecycle.SavedStateHandle
import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryStore
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.PreparedBatch
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.datetime.YearMonth
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

@OptIn(ExperimentalCoroutinesApi::class)
class PlanViewModelTest {
    @AfterTest fun tearDown() = Dispatchers.resetMain()

    private val soup = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Soup", steps = listOf("Simmer."))
    private val cook = PlanEntry("p1", "2026-11-24", "Dinner", "cook", "r1", "", 4.0, 2.0, false, "")
    private val leftover = PlanEntry("p2", "2026-11-25", "Lunch", "leftover", "r1", "p1", 0.0, 2.0, false, "")
    private val batch = PreparedBatch("b1", "r1", "Soup", 3.0, 4.0, "2026-11-20T00:00:00.000Z", "Fridge", "")
    private val eat = PlanEntry("p3", "2026-11-26", "Lunch", "leftover", "r1", "b1", 0.0, 1.5, false, "")

    private lateinit var store: MemoryStore

    private suspend fun TestScope.model(handle: SavedStateHandle = SavedStateHandle()): Pair<Cookbook, PlanViewModel> {
        val dispatcher = coroutineContext[ContinuationInterceptor] as CoroutineDispatcher
        Dispatchers.setMain(dispatcher)
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(soup), plan = listOf(cook, leftover, eat), batches = listOf(batch))))
        store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn = true), store, api, backgroundScope, { false }, dispatcher = dispatcher)
        cookbook.open()
        return cookbook to PlanViewModel(cookbook, handle, today = { "2026-11-23" }, compute = dispatcher)
    }

    private fun queued(type: String) = store.outbox("user").filter { it.type == type }.map { it.payload as JsonObject }

    @Test fun movingSavesPlanMoveOnceAndClearsTheSelection() = runTest {
        val (cookbook, vm) = model()
        vm.select("p1")
        assertEquals("p1", vm.selected.value)
        vm.move("p1", "2026-11-23")
        vm.move("p1", "2026-11-22") // a second tap while the first is saving
        advanceUntilIdle()
        assertEquals(listOf(JsonObject(mapOf("id" to JsonPrimitive("p1"), "date" to JsonPrimitive("2026-11-23")))), queued("plan.move"))
        assertEquals("2026-11-23", cookbook.view.value!!.state.plan.single { it.id == "p1" }.date)
        assertNull(vm.selected.value)
        // Dropping a meal on its own day saves nothing.
        vm.move("p1", "2026-11-23")
        advanceUntilIdle()
        assertEquals(1, queued("plan.move").size)
    }

    @Test fun aLeftoverMovedBeforeItsCookingDayShowsTheRefusal() = runTest {
        val (_, vm) = model()
        vm.move("p2", "2026-11-23")
        advanceUntilIdle()
        assertEquals("Leftovers have to come on or after the day the batch is cooked.", vm.error.value)
        assertEquals(0, queued("plan.move").size)
    }

    @Test fun deleteAndEatSaveOnceEach() = runTest {
        val (_, vm) = model()
        vm.delete("p3")
        vm.delete("p3")
        advanceUntilIdle()
        assertEquals(1, queued("plan.delete").size)

        val (second, vm2) = model()
        vm2.open(PlanDialog.Eat(eat, batch))
        vm2.eat(eat)
        vm2.eat(eat)
        advanceUntilIdle()
        assertEquals(
            listOf(JsonObject(mapOf("batchId" to JsonPrimitive("b1"), "planId" to JsonPrimitive("p3"), "amount" to JsonPrimitive(1.5)))),
            queued("leftover.eat"),
        )
        assertNull(vm2.dialog.value, "the form closed once saved")
        assertEquals(1.5, second.view.value!!.state.batches.single().remaining, "3 portions less the 1.5 eaten")
    }

    @Test fun theViewModeAndPlaceAreSaved() = runTest {
        val handle = SavedStateHandle()
        val (_, vm) = model(handle)
        assertEquals(PlanMode.Week, vm.mode.value)
        assertEquals("2026-11-23", vm.week.value)
        vm.setMode(PlanMode.Month)
        vm.shiftMonth(1)
        val (_, again) = model(handle)
        assertEquals(PlanMode.Month, again.mode.value)
        assertEquals(YearMonth(2026, 12), again.month.value)
    }

    @Test fun theWeekFollowsTheKitchensFirstDay() = runTest {
        val (cookbook, vm) = model()
        advanceUntilIdle()
        assertEquals("2026-11-23", vm.weekLayout.value?.week)
        assertEquals(listOf("Soup"), vm.weekLayout.value?.cards("2026-11-24", "Dinner")?.map { it.title })
        vm.shiftWeek(1)
        advanceUntilIdle()
        assertEquals("2026-11-30", vm.weekLayout.value?.week)
        // Starting the week on Sunday moves the week shown to its Sunday, as the website's effect does.
        cookbook.save("settings.save", JsonObject(mapOf("servings" to JsonPrimitive(2), "weekStartsOn" to JsonPrimitive(0), "categories" to JsonPrimitive("Dinner"))))
        advanceUntilIdle()
        assertEquals("2026-11-29", vm.weekLayout.value?.week)
    }
}
