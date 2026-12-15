package app.cookbook.app.plan

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.cookbook.app.photos.RecipePhoto
import app.cookbook.app.recipes.PlanInitial
import app.cookbook.app.recipes.SLOTS
import app.cookbook.app.recipes.number
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_check
import app.cookbook.app.resources.ic_chef_hat
import app.cookbook.app.resources.ic_pencil
import app.cookbook.app.resources.ic_plus
import app.cookbook.app.resources.ic_refrigerator
import app.cookbook.app.resources.ic_x
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.SectionHead
import app.cookbook.app.ui.shortDate
import app.cookbook.app.ui.today
import app.cookbook.app.ui.weekdayShort
import app.cookbook.core.domain.State
import app.cookbook.core.domain.reserved
import app.cookbook.core.domain.weekEnd
import org.jetbrains.compose.resources.DrawableResource
import org.jetbrains.compose.resources.painterResource

/** The week (the website's `WeekPicker`, week grid of `PlanCard`s, and "Portions for later"). */
@Composable
internal fun WeekScreen(vm: PlanViewModel, state: State, busy: Boolean, onOpenRecipe: (String) -> Unit) {
    val layout by vm.weekLayout.collectAsStateWithLifecycle()
    val week = layout ?: return
    val now = today()
    PeriodPicker(
        "${shortDate(week.week)} – ${shortDate(weekEnd(week.week))}", "Previous week", "Next week", "This week",
        onShift = vm::shiftWeek, onNow = vm::thisWeek,
    )
    for (date in week.days) Day(date, isToday = date == now, week, busy, vm, onOpenRecipe)
    Portions(state, vm)
}

@Composable
private fun Day(date: String, isToday: Boolean, week: WeekLayout, busy: Boolean, vm: PlanViewModel, onOpenRecipe: (String) -> Unit) {
    val colors = CookbookTheme.colors
    val shape = RoundedCornerShape(12.dp)
    Column(
        Modifier.fillMaxWidth().background(colors.surface, shape).border(1.dp, if (isToday) colors.green else colors.line, shape)
            .padding(bottom = 10.dp).testTag("plan-day-$date"),
    ) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(weekdayShort(date), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge, color = colors.ink)
            Spacer(Modifier.width(8.dp))
            Text(date.takeLast(2).toInt().toString(), style = MaterialTheme.typography.titleLarge, color = colors.muted)
            Spacer(Modifier.weight(1f))
            IconButton(onClick = { vm.open(PlanDialog.Plan(PlanInitial(date = date))) }) {
                Icon(painterResource(Res.drawable.ic_plus), "Add meal for " + shortDate(date), tint = colors.ink, modifier = Modifier.size(17.dp))
            }
        }
        for (slot in SLOTS) Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp)) {
            Text(slot, Modifier.width(76.dp).padding(top = 9.dp), style = MaterialTheme.typography.labelMedium, color = colors.muted)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (card in week.cards(date, slot)) PlanCard(card, busy, vm, onOpenRecipe)
                Row(
                    Modifier.clickable { vm.open(PlanDialog.Plan(PlanInitial(date = date, slot = slot))) }
                        .semantics(mergeDescendants = true) { contentDescription = "Add " + slot.lowercase() + " for " + shortDate(date) }
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(painterResource(Res.drawable.ic_plus), null, tint = colors.muted, modifier = Modifier.size(14.dp))
                    Text("Add", style = MaterialTheme.typography.bodySmall, color = colors.muted)
                }
            }
        }
    }
}

/** The website's `PlanCard`. */
@Composable
private fun PlanCard(card: WeekCard, busy: Boolean, vm: PlanViewModel, onOpenRecipe: (String) -> Unit) {
    val colors = CookbookTheme.colors
    val p = card.entry
    val shape = RoundedCornerShape(9.dp)
    val name = card.recipeTitle ?: "meal"
    Column(
        Modifier.fillMaxWidth().background(if (p.done) colors.wash else colors.surface, shape).border(1.dp, colors.line, shape)
            .padding(12.dp).testTag("plan-card-${p.id}"),
    ) {
        Text(
            card.title, Modifier.clickable { onOpenRecipe(p.recipeId) },
            style = MaterialTheme.typography.titleLarge.copy(fontSize = 15.sp, lineHeight = 20.sp), color = colors.ink,
        )
        Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(painterResource(if (p.kind == "leftover") Res.drawable.ic_refrigerator else Res.drawable.ic_chef_hat), null, tint = colors.ink, modifier = Modifier.size(13.dp))
            Text(
                if (p.kind == "leftover") "${number(p.eatServings)} leftover portions" else "Cook ${number(p.cookServings)} · eat ${number(p.eatServings)}",
                style = MaterialTheme.typography.bodySmall, color = colors.ink,
            )
            if (p.kind == "leftover" && p.auto == true) {
                Text(
                    "AUTO", Modifier.background(colors.wash, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp),
                    style = MaterialTheme.typography.labelSmall.copy(fontSize = 9.sp), color = colors.green,
                )
            }
        }
        if (p.note.isNotEmpty()) Muted(p.note, Modifier.padding(top = 4.dp))
        if (p.done) {
            Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Icon(painterResource(Res.drawable.ic_check), null, tint = colors.green, modifier = Modifier.size(13.dp))
                Text(if (p.kind == "cook") "Cooked" else "Eaten", style = MaterialTheme.typography.bodySmall, color = colors.green)
            }
            return@Column
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton(
                onClick = {
                    val s = vm.state.value ?: return@TextButton
                    if (p.kind == "cook") s.recipes.firstOrNull { it.id == p.recipeId }?.let { vm.open(PlanDialog.Cook(it, p)) }
                    else vm.open(PlanDialog.Eat(p, s.batches.firstOrNull { it.id == p.batchId }))
                },
                enabled = !busy && !(p.kind == "leftover" && !card.hasBatch),
                modifier = Modifier.testTag("plan-card-action-${p.id}"),
            ) {
                Text(
                    if (p.kind == "cook") "Mark as cooked" else if (card.hasBatch) "Eat leftovers" else "Cook batch first",
                    style = MaterialTheme.typography.labelLarge,
                    color = if (!busy && !(p.kind == "leftover" && !card.hasBatch)) colors.green else colors.muted,
                )
            }
            Spacer(Modifier.weight(1f))
            CardIcon(Res.drawable.ic_pencil, "Edit $name", enabled = true) { vm.open(PlanDialog.Plan(PlanInitial(entry = p))) }
            CardIcon(Res.drawable.ic_x, "Remove $name from plan", enabled = !busy) { vm.delete(p.id) }
        }
    }
}

@Composable
private fun CardIcon(icon: DrawableResource, label: String, enabled: Boolean, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled, modifier = Modifier.size(34.dp)) {
        Icon(painterResource(icon), label, tint = if (enabled) CookbookTheme.colors.ink else CookbookTheme.colors.muted, modifier = Modifier.size(14.dp))
    }
}

/** "Portions for later": batches with portions left, to plan or manage. */
@Composable
private fun Portions(state: State, vm: PlanViewModel) {
    val colors = CookbookTheme.colors
    val batches = state.batches.filter { it.remaining > 0 }
    SectionHead("Portions for later")
    if (batches.isEmpty()) {
        Column(Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(painterResource(Res.drawable.ic_refrigerator), null, tint = colors.muted, modifier = Modifier.size(28.dp))
            Text("Make room for leftovers", style = MaterialTheme.typography.titleLarge, color = colors.ink)
            Muted("When you cook a larger batch, its saved portions will appear here.")
        }
        return
    }
    for (b in batches) Row(Modifier.fillMaxWidth().testTag("portions-${b.id}"), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        val recipe = state.recipes.firstOrNull { it.id == b.recipeId }
        RecipePhoto(recipe?.image ?: "", recipe?.title ?: b.title, Modifier.size(85.dp).background(colors.wash, CardShape))
        Column(Modifier.weight(1f)) {
            Text(b.title, style = MaterialTheme.typography.titleMedium, color = colors.ink)
            Text("${number(b.remaining)} portions left · ${number(reserved(state, b.id))} assigned", style = MaterialTheme.typography.bodySmall, color = colors.ink)
            Muted("${b.location} · Cooked ${shortDate(b.preparedAt.take(10))}")
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton(onClick = { vm.open(PlanDialog.Plan(PlanInitial(kind = "leftover", batchId = b.id, recipeId = b.recipeId))) }) {
                    Text("Plan a meal", color = colors.green, style = MaterialTheme.typography.labelLarge)
                }
                TextButton(onClick = { vm.open(PlanDialog.Batch(b)) }) {
                    Text("Manage portions", color = colors.green, style = MaterialTheme.typography.labelLarge)
                }
            }
        }
    }
}
