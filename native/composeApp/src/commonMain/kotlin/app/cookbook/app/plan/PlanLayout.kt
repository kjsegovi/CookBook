package app.cookbook.app.plan

import app.cookbook.app.recipes.SLOTS
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.State
import app.cookbook.core.domain.shiftDate
import kotlinx.datetime.DateTimeUnit
import kotlinx.datetime.LocalDate
import kotlinx.datetime.YearMonth
import kotlinx.datetime.isoDayNumber
import kotlinx.datetime.plus

// Pure parts of the website's week grid (src/components/kitchen.tsx) and month grid (src/components/plan-month.tsx).

/** JavaScript's `getUTCDay()` of a `YYYY-MM-DD` date: 0 is Sunday. */
private fun jsDay(date: String): Int = LocalDate.parse(date).dayOfWeek.isoDayNumber % 7

/** The website's `startWeek`: the first day of the week [date] is in, for weeks starting on [weekStartsOn] (0 Sunday, 1 Monday). */
fun startWeek(date: String, weekStartsOn: Int): String = shiftDate(date, -((jsDay(date) - weekStartsOn + 7) % 7))

/** The month grid's 42 days (six weeks): from the start of the week holding the 1st, as the website's `start`. */
fun monthDays(month: YearMonth, weekStartsOn: Int): List<String> {
    val first = "$month-01"
    val start = shiftDate(first, -((jsDay(first) - weekStartsOn + 7) % 7))
    return List(42) { shiftDate(start, it) }
}

fun shiftMonth(month: YearMonth, n: Int): YearMonth = month.plus(n, DateTimeUnit.MONTH)

private val MONTH_NAMES = listOf(
    "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
)

/** The website's `monthTitle` in English: "November 2026". */
fun monthTitle(month: YearMonth): String = MONTH_NAMES[month.month.ordinal] + " " + month.year

private fun slotOrder(entry: PlanEntry) = SLOTS.indexOf(entry.slot)

/** A meal in the month grid, with the title it shows. */
data class MonthMeal(val entry: PlanEntry, val title: String)

/** The month grid: its 42 [days], and the meals of each day shown, in slot order. */
data class MonthLayout(val month: YearMonth, val days: List<String>, val meals: Map<String, List<MonthMeal>>)

fun monthLayout(state: State, month: YearMonth, weekStartsOn: Int): MonthLayout {
    val days = monthDays(month, weekStartsOn)
    val titles = state.recipes.associate { it.id to it.title }
    val first = days.first(); val last = days.last()
    val meals = state.plan.filter { it.date in first..last }
        .sortedBy(::slotOrder) // stable, so meals of one slot keep the plan's order, as the website's sort does
        .groupBy({ it.date }) { MonthMeal(it, titles[it.recipeId] ?: "Removed recipe") }
    return MonthLayout(month, days, meals)
}

/**
 * A meal card in the week grid (the website's `PlanCard`): its title, its recipe's title (null when the recipe is
 * gone; its buttons then say "meal"), and whether its leftovers' batch is cooked.
 */
data class WeekCard(val entry: PlanEntry, val title: String, val recipeTitle: String?, val hasBatch: Boolean)

/** The week grid: seven [days] from [week], and the cards of each day and slot. */
data class WeekLayout(val week: String, val days: List<String>, private val byDay: Map<Pair<String, String>, List<WeekCard>>) {
    fun cards(date: String, slot: String): List<WeekCard> = byDay[date to slot].orEmpty()
}

fun weekLayout(state: State, week: String): WeekLayout {
    val days = List(7) { shiftDate(week, it) }
    val titles = state.recipes.associate { it.id to it.title }
    val batches = state.batches.associateBy { it.id }
    val cards = state.plan.filter { it.date >= days.first() && it.date <= days.last() }
        .groupBy({ it.date to it.slot }) {
            val recipe = titles[it.recipeId]
            WeekCard(it, recipe ?: batches[it.batchId]?.title ?: "Saved meal", recipe, it.batchId in batches)
        }
    return WeekLayout(week, days, cards)
}
