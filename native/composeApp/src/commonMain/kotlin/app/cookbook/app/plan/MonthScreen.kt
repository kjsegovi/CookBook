package app.cookbook.app.plan

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.cookbook.app.recipes.PlanInitial
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.today
import app.cookbook.app.ui.weekdayShort
import app.cookbook.core.domain.State

/**
 * The month (the website's `PlanMonth`): drag a meal to another day (after a long press), or tap it and then tap the
 * day. Tapping works everywhere, including with a screen reader. Completed meals stay put, and nothing can be picked
 * up while a change is saving.
 */
@Composable
internal fun MonthScreen(vm: PlanViewModel, state: State, busy: Boolean) {
    val colors = CookbookTheme.colors
    val layout by vm.monthLayout.collectAsStateWithLifecycle()
    val selected by vm.selected.collectAsStateWithLifecycle()
    val month = layout ?: return
    val now = today()
    // Where each day is on screen, for finding the day a dragged meal is dropped on.
    val days = remember { mutableStateMapOf<String, Rect>() }
    var over by remember { mutableStateOf<String?>(null) }
    fun dayAt(point: Offset) = days.entries.firstOrNull { it.value.contains(point) }?.key

    PeriodPicker(monthTitle(month.month), "Previous month", "Next month", "This month", onShift = vm::shiftMonth, onNow = vm::thisMonth)
    val moving = selected?.let { id -> state.plan.firstOrNull { it.id == id } }
    Text(
        if (moving != null) "Moving ${state.recipes.firstOrNull { it.id == moving.recipeId }?.title ?: "Removed recipe"}: choose a day, or tap it again to cancel."
        else "Drag a meal to another day, or tap a meal and then a day.",
        style = MaterialTheme.typography.bodyMedium, color = colors.muted,
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag("month-status"),
    )
    Column(Modifier.fillMaxWidth().testTag("month-grid"), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (d in month.days.take(7)) Text(
                weekdayShort(d), Modifier.weight(1f).padding(vertical = 4.dp),
                style = MaterialTheme.typography.labelMedium, color = colors.muted, textAlign = TextAlign.Center,
            )
        }
        for (row in month.days.chunked(7)) Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (date in row) Box(Modifier.weight(1f)) {
                DayCell(
                    date, month.meals[date].orEmpty(), outside = date.take(7) != month.month.toString(), isToday = date == now,
                    drop = over == date, selected = selected, busy = busy, vm = vm,
                    onPlaced = { days[date] = it },
                    onDrag = { point -> over = point?.let(::dayAt) },
                    onDrop = { id, point -> over = null; dayAt(point)?.let { vm.move(id, it) } },
                )
            }
        }
    }
}

@Composable
private fun DayCell(
    date: String, meals: List<MonthMeal>, outside: Boolean, isToday: Boolean, drop: Boolean, selected: String?, busy: Boolean,
    vm: PlanViewModel, onPlaced: (Rect) -> Unit, onDrag: (Offset?) -> Unit, onDrop: (String, Offset) -> Unit,
) {
    val colors = CookbookTheme.colors
    val shape = RoundedCornerShape(10.dp)
    Column(
        Modifier.fillMaxWidth().heightIn(min = 64.dp)
            .alpha(if (outside) 0.5f else 1f)
            .background(if (drop) colors.wash else colors.surface, shape)
            .border(1.dp, if (drop || isToday) colors.green else colors.line, shape)
            .onGloballyPositioned { onPlaced(it.boundsInRoot()) }
            .clickable(enabled = selected != null) { selected?.let { vm.move(it, date) } }
            .semantics { contentDescription = date }
            .padding(3.dp)
            .testTag("month-day-$date"),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(date.takeLast(2).toInt().toString(), style = MaterialTheme.typography.labelLarge.copy(fontSize = 12.sp), color = colors.ink)
            Spacer(Modifier.weight(1f))
            if (selected == null) Text(
                "+",
                Modifier.clickable { vm.open(PlanDialog.Plan(PlanInitial(date = date))) }
                    .semantics { contentDescription = "Add meal for $date" }
                    .padding(horizontal = 4.dp).testTag("month-add-$date"),
                style = MaterialTheme.typography.bodyLarge, color = colors.muted,
            )
        }
        for (meal in meals) MealChip(meal, selected == meal.entry.id, busy, vm, onDrag, onDrop)
    }
}

@Composable
private fun MealChip(meal: MonthMeal, isSelected: Boolean, busy: Boolean, vm: PlanViewModel, onDrag: (Offset?) -> Unit, onDrop: (String, Offset) -> Unit) {
    val colors = CookbookTheme.colors
    val p = meal.entry
    val shape = RoundedCornerShape(6.dp)
    var origin by remember { mutableStateOf(Offset.Zero) }
    var pointer by remember { mutableStateOf(Offset.Zero) }
    val movable = !p.done && !busy
    Text(
        (if (p.kind == "leftover") "Leftovers: " else "") + meal.title,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
        style = MaterialTheme.typography.bodySmall.copy(fontSize = 10.sp, lineHeight = 13.sp),
        color = colors.ink,
        textDecoration = if (p.done) TextDecoration.LineThrough else null,
        modifier = Modifier.fillMaxWidth()
            .alpha(if (p.done) 0.55f else 1f)
            .background(if (p.kind == "leftover") colors.amber.copy(alpha = 0.14f) else colors.wash, shape)
            .then(if (isSelected) Modifier.border(2.dp, colors.green, shape) else Modifier)
            .onGloballyPositioned { origin = it.positionInRoot() }
            .then(
                if (!movable) Modifier
                else Modifier.pointerInput(p.id) {
                    detectDragGesturesAfterLongPress(
                        onDragStart = { at -> pointer = origin + at; onDrag(pointer) },
                        onDrag = { change, amount -> change.consume(); pointer += amount; onDrag(pointer) },
                        onDragEnd = { onDrop(p.id, pointer) },
                        onDragCancel = { onDrag(null) },
                    )
                },
            )
            // As on the website, nothing is picked up while a change is saving.
            .clickable(enabled = movable) { vm.select(p.id) }
            .semantics {
                selected = isSelected
                contentDescription = "${p.slot}: ${meal.title}"
            }
            .padding(horizontal = 3.dp, vertical = 2.dp)
            .testTag("month-meal-${p.id}"),
    )
}
