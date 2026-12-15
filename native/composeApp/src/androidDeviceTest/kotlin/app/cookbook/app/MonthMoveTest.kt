package app.cookbook.app

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import app.cookbook.app.ui.today
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.domain.shiftDate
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

/** The month view in the app frame, on fakes. Offline, so moves stay queued where the test can read them. */
class MonthMoveTest {
    @get:Rule val rule = createComposeRule()

    private val scope = CoroutineScope(SupervisorJob())
    private val day = today()
    private fun day(n: Int) = shiftDate(day, n)
    // Every day from today to today + 3 is in today's month grid: it always shows at least five days of the next month.
    private val stew = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Bean stew", steps = listOf("Stew."))
    private val soup = blankRecipe("r2", "2026-01-01T00:00:00.000Z").copy(title = "Lemon soup", steps = listOf("Simmer."))
    private val plan = listOf(
        PlanEntry("p1", day(0), "Dinner", "cook", "r1", "", 2.0, 2.0, false, ""),
        PlanEntry("p2", day(1), "Dinner", "cook", "r2", "", 4.0, 2.0, false, ""),
        PlanEntry("p3", day(2), "Lunch", "leftover", "r2", "p2", 0.0, 2.0, false, ""),
    )
    private val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(stew, soup), plan = plan))).also { it.offline = true }
    private val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
    private val cookbook = Cookbook(TEST_CONFIG, FakeSession(true), store, api, scope, { false })

    @After fun tearDown() = scope.cancel()

    private fun count(matcher: androidx.compose.ui.test.SemanticsMatcher) = rule.onAllNodes(matcher).fetchSemanticsNodes().size

    private fun openMonth() {
        runBlocking { cookbook.open() }
        rule.setContent { App(cookbook, emptyFlow()) }
        rule.waitUntil(10_000) { count(hasTestTag("tab-plan")) > 0 }
        rule.onNodeWithTag("tab-plan").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("plan-mode-month")) > 0 }
        rule.onNodeWithTag("plan-mode-month").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("month-meal-p1")) > 0 }
    }

    /** Taps a day where no meal is: the foot of its cell. */
    private fun tapDay(date: String) = rule.onNodeWithTag("month-day-$date").performTouchInput { click(Offset(width / 2f, height - 4f)) }

    private fun moves() = store.outbox("user").filter { it.type == "plan.move" }.map { it.payload as JsonObject }

    @Test fun tapAMealThenADayMovesIt() {
        openMonth()
        rule.onNodeWithTag("month-meal-p1").performClick()
        rule.waitUntil(5_000) { count(hasText("Moving Bean stew: choose a day, or tap it again to cancel.")) > 0 }
        tapDay(day(3))
        rule.waitUntil(5_000) { moves().isNotEmpty() }
        assertEquals(listOf(JsonObject(mapOf("id" to JsonPrimitive("p1"), "date" to JsonPrimitive(day(3))))), moves())
        rule.waitUntil(5_000) { count(hasText("Drag a meal to another day, or tap a meal and then a day.")) > 0 }
        assertEquals(day(3), cookbook.view.value!!.state.plan.single { it.id == "p1" }.date)
    }

    @Test fun aLeftoverBeforeItsCookingDayShowsWhy() {
        openMonth()
        rule.onNodeWithTag("month-meal-p3").performClick()
        tapDay(day(0))
        rule.waitUntil(5_000) { count(hasText("Leftovers have to come on or after the day the batch is cooked.")) > 0 }
        assertEquals(emptyList<JsonObject>(), moves())
        assertEquals(day(2), cookbook.view.value!!.state.plan.single { it.id == "p3" }.date)
    }

    @Test fun dragAMealToAnotherDay() {
        openMonth()
        val from = rule.onNodeWithTag("month-meal-p1").fetchSemanticsNode().boundsInRoot
        val to = rule.onNodeWithTag("month-day-${day(3)}").fetchSemanticsNode().boundsInRoot
        val delta = Offset(to.center.x - from.center.x, to.bottom - 6f - from.center.y)
        rule.onNodeWithTag("month-meal-p1").performTouchInput {
            down(center)
            advanceEventTime(viewConfiguration.longPressTimeoutMillis + 200)
            repeat(10) { moveBy(delta / 10f) }
            up()
        }
        rule.waitUntil(5_000) { moves().isNotEmpty() }
        assertEquals(listOf(JsonObject(mapOf("id" to JsonPrimitive("p1"), "date" to JsonPrimitive(day(3))))), moves())
    }
}
