package app.cookbook.app

import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import app.cookbook.app.ui.shortDate
import app.cookbook.app.ui.today
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.PlanEntry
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

/** The week view's forms in the app frame, on fakes. Offline, so changes stay queued where the test can read them. */
class WeekPlanTest {
    @get:Rule val rule = createComposeRule()

    private val scope = CoroutineScope(SupervisorJob())
    private val day = today()
    private val stew = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Bean stew", steps = listOf("Stew."))
    private val planned = PlanEntry("p1", day, "Lunch", "cook", "r1", "", 2.0, 2.0, false, "")
    private val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = listOf(stew), plan = listOf(planned)))).also { it.offline = true }
    private val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
    private val cookbook = Cookbook(TEST_CONFIG, FakeSession(true), store, api, scope, { false })

    @After fun tearDown() = scope.cancel()

    private fun count(matcher: androidx.compose.ui.test.SemanticsMatcher) = rule.onAllNodes(matcher).fetchSemanticsNodes().size

    private fun openWeek() {
        runBlocking { cookbook.open() }
        rule.setContent { App(cookbook, emptyFlow()) }
        rule.waitUntil(10_000) { count(hasTestTag("tab-plan")) > 0 }
        rule.onNodeWithTag("tab-plan").performClick()
        rule.waitUntil(5_000) { count(hasTestTag("plan-card-p1")) > 0 }
    }

    private fun queued(type: String) = store.outbox("user").filter { it.type == type }.map { it.payload as JsonObject }

    @Test fun addDinnerPlansItForThatDay() {
        openWeek()
        rule.onNodeWithContentDescription("Add dinner for " + shortDate(day)).performScrollTo().performClick()
        rule.waitUntil(5_000) { count(hasTestTag("plan-dialog")) > 0 }
        rule.onNodeWithTag("plan-save").performScrollTo().performClick()
        rule.waitUntil(5_000) { queued("plan.save").isNotEmpty() }
        val save = queued("plan.save").single()
        assertEquals(JsonPrimitive(day), save["date"])
        assertEquals(JsonPrimitive("Dinner"), save["slot"])
        assertEquals(JsonPrimitive("r1"), save["recipeId"])
        rule.waitUntil(5_000) { count(hasTestTag("plan-dialog")) == 0 }
    }

    @Test fun removeTakesTheMealOffThePlan() {
        openWeek()
        rule.onNodeWithContentDescription("Remove Bean stew from plan").performScrollTo().performClick()
        rule.waitUntil(5_000) { count(hasTestTag("plan-card-p1")) == 0 }
        assertEquals(listOf(JsonObject(mapOf("id" to JsonPrimitive("p1")))), queued("plan.delete"))
    }
}
