package app.cookbook.app.recipes

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** The website's fallback when a change fails without a message. */
internal const val COULD_NOT_SAVE = "Could not save. Try again."

/** The forms the recipe screen opens over itself. */
enum class RecipeDialog { Cook, Plan }

/**
 * The recipe screen's changes (the website's `RecipeDetail` commits): rating, favourite, delete, and the cook and
 * plan forms it opens. An open form keeps the cookbook as it was when the form opened ([dialogState]), as the
 * website's CookForm does, so its review is checked against that version; it survives rotation with the view model.
 */
class RecipeDetailViewModel(private val cookbook: Cookbook, val recipeId: String) : ViewModel() {
    val state: StateFlow<State?> = cookbook.view.map { it?.state }.stateIn(viewModelScope, SharingStarted.Eagerly, cookbook.view.value?.state)

    val recipe: StateFlow<Recipe?> = state.map { s -> s?.recipes?.firstOrNull { it.id == recipeId } }
        .stateIn(viewModelScope, SharingStarted.Eagerly, cookbook.view.value?.state?.recipes?.firstOrNull { it.id == recipeId })

    private val _error = MutableStateFlow<String?>(null)
    /** Why the last change was refused (its DomainError message), until dismissed or the next change. */
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _saving = MutableStateFlow(false)
    /** A form's change is on its way; its button is off ("Saving…") until it is done. */
    val saving: StateFlow<Boolean> = _saving.asStateFlow()

    private val _dialog = MutableStateFlow<RecipeDialog?>(null)
    val dialog: StateFlow<RecipeDialog?> = _dialog.asStateFlow()

    /** The cookbook as it was when the open form opened. */
    var dialogState: State? = null
        private set

    fun dismissError() { _error.value = null }

    fun open(dialog: RecipeDialog) {
        dialogState = cookbook.view.value?.state ?: return
        _error.value = null
        _dialog.value = dialog
    }

    fun closeDialog() {
        _dialog.value = null
        dialogState = null
        _error.value = null
    }

    /** The stars: `recipe.rate`; tapping the current rating clears it (the Stars component sends 0). */
    fun rate(rating: Int) = commit("recipe.rate", buildJsonObject { put("id", recipeId); put("rating", rating) })

    /** The heart: `recipe.favorite`, guarded by the version shown. */
    fun favorite() {
        val r = recipe.value ?: return
        commit("recipe.favorite", buildJsonObject { put("id", r.id); put("favorite", !r.favorite); put("expectedUpdatedAt", r.updatedAt) })
    }

    /** "Delete recipe", once confirmed. */
    fun delete(onDeleted: () -> Unit) = commit("recipe.delete", buildJsonObject { put("id", recipeId) }, onDeleted)

    /** Saves an open form's change ([type] `cook` or `plan.save`) and closes the form; a refusal shows on the form. */
    fun submit(type: String, payload: JsonElement) {
        // One at a time, and never after the form has closed: a second tap would plan the meal or cook the batch twice.
        if (_saving.value || _dialog.value == null) return
        _saving.value = true
        commit(type, payload, onDone = { _saving.value = false }) { closeDialog() }
    }

    private fun commit(type: String, payload: JsonElement, onDone: () -> Unit = {}, onSaved: () -> Unit = {}) {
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
                onDone()
            }
        }
    }
}
