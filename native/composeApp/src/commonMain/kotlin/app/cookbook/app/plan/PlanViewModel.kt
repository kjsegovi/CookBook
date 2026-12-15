package app.cookbook.app.plan

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.app.recipes.COULD_NOT_SAVE
import app.cookbook.app.recipes.PlanInitial
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.PlanEntry
import app.cookbook.core.domain.PreparedBatch
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.shiftDate
import app.cookbook.core.json.CookbookJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.datetime.YearMonth
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

enum class PlanMode { Week, Month }

/** The forms the plan opens over itself (the website's `modal` types `plan`, `cook`, `eat` and `batch`). */
sealed interface PlanDialog {
    data class Plan(val initial: PlanInitial) : PlanDialog
    data class Cook(val recipe: Recipe, val entry: PlanEntry) : PlanDialog
    /** Eating a planned leftover meal ([entry]), or some portions straight from a [batch]. */
    data class Eat(val entry: PlanEntry?, val batch: PreparedBatch?) : PlanDialog
    data class Batch(val batch: PreparedBatch) : PlanDialog
}

/**
 * The meal plan (the website's plan section, `PlanCard` commits and `PlanMonth`): the week or month shown, the meal
 * picked up to move, and the plan's changes. The view mode, week, month and selection are kept in [handle], so they
 * survive rotation and process death. The grids are computed on [compute], off the main thread. Every change goes one
 * at a time ([saving]), so a double tap never moves, removes, cooks or eats twice.
 */
class PlanViewModel(
    private val cookbook: Cookbook,
    private val handle: SavedStateHandle = SavedStateHandle(),
    private val today: () -> String = { app.cookbook.app.ui.today() },
    compute: CoroutineDispatcher = Dispatchers.Default,
) : ViewModel() {
    val state: StateFlow<State?> = cookbook.view.map { it?.state }.stateIn(viewModelScope, SharingStarted.Eagerly, cookbook.view.value?.state)

    private val weekStartsOn = state.map { it?.settings?.weekStartsOn ?: 1 }.distinctUntilChanged()

    val mode: StateFlow<PlanMode> = handle.getStateFlow(MODE, PlanMode.Week.name).map { PlanMode.valueOf(it) }
        .stateIn(viewModelScope, SharingStarted.Eagerly, PlanMode.valueOf(handle[MODE] ?: PlanMode.Week.name))

    /** The week as it was last set; the week shown starts on the kitchen's first day (the website re-aligns it). */
    val week: StateFlow<String> = handle.getStateFlow(WEEK, startWeek(today(), 1))

    val month: StateFlow<YearMonth> = handle.getStateFlow(MONTH, today().take(7)).map { YearMonth.parse(it) }
        .stateIn(viewModelScope, SharingStarted.Eagerly, YearMonth.parse(handle[MONTH] ?: today().take(7)))

    /** The meal picked up in the month grid, waiting for the day to move to. */
    val selected: StateFlow<String?> = handle.getStateFlow<String?>(SELECTED, null)

    val weekLayout: StateFlow<WeekLayout?> = combine(state, week, weekStartsOn) { s, w, starts ->
        s?.let { weekLayout(it, startWeek(w, starts)) }
    }.flowOn(compute).stateIn(viewModelScope, SharingStarted.Eagerly, null)

    val monthLayout: StateFlow<MonthLayout?> = combine(state, month, weekStartsOn) { s, m, starts ->
        s?.let { monthLayout(it, m, starts) }
    }.flowOn(compute).stateIn(viewModelScope, SharingStarted.Eagerly, null)

    private val _error = MutableStateFlow<String?>(null)
    /** Why the last change was refused (its DomainError message), until dismissed or the next change. */
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _saving = MutableStateFlow(false)
    /** A change is on its way (the website's `busy`): buttons are off and meals cannot be picked up until it is done. */
    val saving: StateFlow<Boolean> = _saving.asStateFlow()

    private val _dialog = MutableStateFlow<PlanDialog?>(null)
    val dialog: StateFlow<PlanDialog?> = _dialog.asStateFlow()

    /** The cookbook as it was when the open form opened, as on the recipe screen. */
    var dialogState: State? = null
        private set

    /** Week or Month; a meal picked up in the month is put back, as the website's month view does when it closes. */
    fun setMode(mode: PlanMode) {
        handle[MODE] = mode.name
        handle[SELECTED] = null
    }

    fun shiftWeek(weeks: Int) { handle[WEEK] = shiftDate(shownWeek(), 7 * weeks) }

    fun thisWeek() { handle[WEEK] = startWeek(today(), state.value?.settings?.weekStartsOn ?: 1) }

    fun shiftMonth(months: Int) { handle[MONTH] = shiftMonth(month.value, months).toString() }

    fun thisMonth() { handle[MONTH] = today().take(7) }

    private fun shownWeek() = startWeek(week.value, state.value?.settings?.weekStartsOn ?: 1)

    /** Tapping a meal picks it up; tapping it again puts it back. Completed meals stay where they are. */
    fun select(id: String?) {
        handle[SELECTED] = if (id == null || id == selected.value) null else id
    }

    fun dismissError() { _error.value = null }

    fun open(dialog: PlanDialog) {
        dialogState = cookbook.view.value?.state ?: return
        _error.value = null
        _dialog.value = dialog
    }

    fun closeDialog() {
        _dialog.value = null
        dialogState = null
        _error.value = null
    }

    /** The website's `move`: puts the meal down on [date] (`plan.move`), unless it is already there. */
    fun move(id: String, date: String) {
        handle[SELECTED] = null
        val entry = state.value?.plan?.firstOrNull { it.id == id } ?: return
        if (entry.date == date) return
        change("plan.move", buildJsonObject { put("id", id); put("date", date) })
    }

    /** "Remove … from plan": `plan.delete`. */
    fun delete(id: String) = change("plan.delete", buildJsonObject { put("id", id) })

    /** "Save meal" on the plan form: `plan.save` as the form built it. */
    fun savePlan(payload: JsonObject) = submit("plan.save", payload)

    /** "Confirm cooked meal" for the planned [entry] being cooked. */
    fun cook(entry: PlanEntry, payload: JsonObject) {
        if ((_dialog.value as? PlanDialog.Cook)?.entry?.id != entry.id) return
        submit("cook", payload)
    }

    /** "Confirm meal eaten" for a planned leftover meal: its own portions, from its batch. */
    fun eat(entry: PlanEntry) {
        val batch = (_dialog.value as? PlanDialog.Eat)?.batch ?: return
        submit("leftover.eat", eatPayload(batch, entry, entry.eatServings))
    }

    /** "Confirm meal eaten" for portions eaten straight from a batch ("Eat some now"). */
    fun eatFromBatch(batch: PreparedBatch, amount: Double) = submit("leftover.eat", eatPayload(batch, null, amount))

    /** "Save portions": `batch.update`, guarded by the batch as the form opened it. */
    fun saveBatch(batch: PreparedBatch, remaining: Double, location: String) = submit(
        "batch.update",
        buildJsonObject {
            put("id", batch.id)
            put("remaining", remaining)
            put("location", location)
            put("__expected", CookbookJson.encodeToString(PreparedBatch.serializer(), batch))
        },
    )

    /** A form's change: saved, then the form closes; a refusal shows on the form. */
    private fun submit(type: String, payload: JsonElement) {
        if (_dialog.value == null) return
        change(type, payload) { closeDialog() }
    }

    private fun change(type: String, payload: JsonElement, onSaved: () -> Unit = {}) {
        // One at a time: a second tap while the first is saving would move, remove or eat twice.
        if (_saving.value) return
        _saving.value = true
        viewModelScope.launch {
            try {
                _error.value = null
                cookbook.save(type, payload)
                    .onSuccess { onSaved() }
                    .onFailure { e ->
                        if (e is CancellationException) throw e
                        _error.value = e.message?.takeIf { it.isNotBlank() } ?: COULD_NOT_SAVE
                    }
            } finally {
                _saving.value = false
            }
        }
    }

    private companion object {
        const val MODE = "mode"
        const val WEEK = "week"
        const val MONTH = "month"
        const val SELECTED = "selected"
    }
}

/** The website's `leftover.eat` payload: `batchId` and `planId` only when there are ones. */
internal fun eatPayload(batch: PreparedBatch?, entry: PlanEntry?, amount: Double): JsonObject = buildJsonObject {
    batch?.let { put("batchId", it.id) }
    entry?.let { put("planId", it.id) }
    put("amount", amount)
}
