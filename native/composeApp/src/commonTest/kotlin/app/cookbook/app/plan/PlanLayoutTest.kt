package app.cookbook.app.plan

import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.PreparedBatch
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import kotlinx.datetime.YearMonth
import kotlin.test.Test
import kotlin.test.assertEquals

class PlanLayoutTest {
    private fun entry(id: String, date: String, slot: String, recipeId: String = "r1", kind: String = "cook", batchId: String = "") =
        PlanEntry(id, date, slot, kind, recipeId, batchId, 2.0, 2.0, false, "")

    @Test fun monthDaysFollowTheWebsitesStart() {
        // November 1, 2026 is a Sunday. The website: offset = (getUTCDay(first) - weekStartsOn + 7) % 7.
        val monday = monthDays(YearMonth(2026, 11), 1)
        assertEquals(42, monday.size)
        assertEquals("2026-10-26", monday.first())
        assertEquals("2026-11-01", monday[6])
        assertEquals("2026-12-06", monday.last())

        val sunday = monthDays(YearMonth(2026, 11), 0)
        assertEquals("2026-11-01", sunday.first())
        assertEquals("2026-12-12", sunday.last())
        // Consecutive days, across the month and year ends.
        assertEquals(listOf("2026-01-26", "2026-01-27"), monthDays(YearMonth(2026, 2), 1).take(2))
        assertEquals("2027-01-03", monthDays(YearMonth(2026, 12), 1).let { it[it.indexOf("2026-12-31") + 3] })
    }

    @Test fun startWeekIsTheWeeksFirstDay() {
        assertEquals("2026-11-23", startWeek("2026-11-23", 1)) // a Monday
        assertEquals("2026-11-22", startWeek("2026-11-23", 0))
        assertEquals("2026-11-16", startWeek("2026-11-22", 1)) // a Sunday
        assertEquals("2026-11-22", startWeek("2026-11-22", 0))
        assertEquals("2026-12-28", startWeek("2027-01-02", 1))
    }

    @Test fun monthTitlesAndShifts() {
        assertEquals("November 2026", monthTitle(YearMonth(2026, 11)))
        assertEquals(YearMonth(2027, 1), shiftMonth(YearMonth(2026, 12), 1))
        assertEquals(YearMonth(2025, 12), shiftMonth(YearMonth(2026, 1), -1))
    }

    @Test fun monthMealsAreInSlotOrderWithTheirTitles() {
        val state = initialState().copy(
            recipes = listOf(blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Soup")),
            plan = listOf(entry("a", "2026-11-03", "Dinner"), entry("b", "2026-11-03", "Breakfast", recipeId = "gone"), entry("c", "2027-02-01", "Lunch")),
        )
        val layout = monthLayout(state, YearMonth(2026, 11), 1)
        assertEquals(listOf("b", "a"), layout.meals.getValue("2026-11-03").map { it.entry.id })
        assertEquals(listOf("Removed recipe", "Soup"), layout.meals.getValue("2026-11-03").map { it.title })
        assertEquals(null, layout.meals["2027-02-01"], "only the days shown")
    }

    @Test fun weekCardsAreBySlotWithTheWebsitesTitles() {
        val state = initialState().copy(
            recipes = listOf(blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Soup")),
            batches = listOf(PreparedBatch("bt", "gone", "Chili", 3.0, 4.0, "2026-11-20T00:00:00.000Z", "Fridge", "")),
            plan = listOf(
                entry("a", "2026-11-24", "Dinner"),
                entry("b", "2026-11-24", "Lunch", recipeId = "gone", kind = "leftover", batchId = "bt"),
                entry("c", "2026-11-25", "Lunch", recipeId = "gone"),
                entry("d", "2026-11-30", "Lunch"),
            ),
        )
        val layout = weekLayout(state, "2026-11-23")
        assertEquals((23..29).map { "2026-11-$it" }, layout.days)
        assertEquals(listOf("Soup"), layout.cards("2026-11-24", "Dinner").map { it.title })
        assertEquals(listOf("Chili"), layout.cards("2026-11-24", "Lunch").map { it.title })
        assertEquals(true, layout.cards("2026-11-24", "Lunch").single().hasBatch)
        assertEquals(listOf("Saved meal"), layout.cards("2026-11-25", "Lunch").map { it.title })
        assertEquals(emptyList(), layout.cards("2026-11-30", "Lunch"), "the next week is not shown")
    }
}
