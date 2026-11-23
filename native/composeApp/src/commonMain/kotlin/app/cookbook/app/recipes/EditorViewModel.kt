package app.cookbook.app.recipes

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.app.photos.preparePhoto
import app.cookbook.app.photos.preparable
import app.cookbook.app.ui.isoNow
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Ids
import app.cookbook.core.domain.ImportDraft
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.Nutrition
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.parseIngredient
import app.cookbook.core.json.CookbookJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put

// The website's text (src/components/recipe-editor.tsx and kitchen.tsx).
private const val PHOTO_LINK = "Enter a photo link starting with https://"
private const val UPLOAD_FAILED = "Photo upload failed."
private const val SAVE_FAILED = "Could not save. Try again."
private const val MAX_PHOTOS = 12

/** A recipe's photos, primary first: `r.images?.length ? r.images : r.image ? [r.image] : []`. */
fun Recipe.photoList(): List<String> = images.ifEmpty { if (image.isNotEmpty()) listOf(image) else emptyList() }

/**
 * The recipe editor's form (the website's `RecipeEditor`): a copy of the recipe ([recipeId]; null for a new one) or
 * of an import draft's recipe ([draftId]), changed here and saved as a whole. The copy and the draft's source text
 * live in [handle] as JSON, so a half-filled form survives rotation and process death. JSON and photo work run on
 * [compute], never on the main thread.
 *
 * A refresh that brings a newer version of what is being edited never replaces the copy:
 * [newerVersionAvailable] turns on until [loadLatest] is chosen, and saving stays off while it is on.
 */
class EditorViewModel(
    private val cookbook: Cookbook,
    private val recipeId: String?,
    private val draftId: String?,
    private val handle: SavedStateHandle = SavedStateHandle(),
    private val compute: CoroutineDispatcher = Dispatchers.Default,
) : ViewModel() {
    private val opened: State? = cookbook.view.value?.state

    /** The recipe or draft to edit isn't in the cookbook (removed by someone in the household). */
    val missing: Boolean = (recipeId != null && opened?.recipes?.none { it.id == recipeId } != false) ||
        (draftId != null && opened?.drafts?.none { it.id == draftId } != false)

    private val _recipe = MutableStateFlow(
        handle.get<String>(RECIPE)?.let { CookbookJson.decodeFromString(Recipe.serializer(), it) } ?: stored(opened) ?: newRecipe(opened),
    )
    /** The form: the editor's own copy of the recipe. */
    val recipe: StateFlow<Recipe> = _recipe.asStateFlow()

    private val _sourceText = MutableStateFlow(handle.get<String>(SOURCE) ?: draftOf(opened)?.text ?: "")
    /** A draft's recipe text or transcript. */
    val sourceText: StateFlow<String> = _sourceText.asStateFlow()

    private val _dirty = MutableStateFlow(handle.get<Boolean>(DIRTY) ?: false)
    /** Changed since opened, saved or reloaded. */
    val dirty: StateFlow<Boolean> = _dirty.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    /** Why the last save or photo failed (a DomainError message), until dismissed. */
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _uploading = MutableStateFlow(false)
    val uploading: StateFlow<Boolean> = _uploading.asStateFlow()

    private val _saved = MutableStateFlow<String?>(null)
    /** The id of the recipe once saved to the library; the screen then opens it. */
    val saved: StateFlow<String?> = _saved.asStateFlow()

    /** The latest cookbook, as shown. */
    val state: StateFlow<State?> = cookbook.view.map { it?.state }.stateIn(viewModelScope, SharingStarted.Eagerly, opened)

    /** The draft being reviewed, as now stored. */
    val draft: StateFlow<ImportDraft?> = state.map(::draftOf).stateIn(viewModelScope, SharingStarted.Eagerly, draftOf(opened))

    /** The stored recipe or draft has a different version from the one this form started from. */
    val newerVersionAvailable: StateFlow<Boolean> = combine(state, _recipe) { s, r ->
        stored(s)?.let { it.updatedAt != r.updatedAt } ?: false
    }.stateIn(viewModelScope, SharingStarted.Eagerly, stored(opened)?.let { it.updatedAt != _recipe.value.updatedAt } ?: false)

    /** Editing a recipe already in the library (not a new one or a draft of a new one). */
    val existing: Boolean get() = current()?.recipes?.any { it.id == _recipe.value.id } == true

    /** The cookbook as shown this moment (a save shows in it at once; [state] follows a moment later). */
    private fun current(): State? = cookbook.view.value?.state

    private fun draftOf(s: State?): ImportDraft? = draftId?.let { id -> s?.drafts?.firstOrNull { it.id == id } }

    /** What the form edits as it is stored now: the recipe, or the draft's recipe. */
    private fun stored(s: State?): Recipe? =
        if (draftId != null) draftOf(s)?.recipe else recipeId?.let { id -> s?.recipes?.firstOrNull { it.id == id } }

    private fun newRecipe(s: State?): Recipe =
        blankRecipe(Ids.uuid(), isoNow()).let { r -> s?.let { r.copy(servings = it.settings.servings) } ?: r }

    private fun set(recipe: Recipe, dirty: Boolean = true) {
        _recipe.value = recipe
        handle[RECIPE] = CookbookJson.encodeToString(Recipe.serializer(), recipe)
        setDirty(dirty)
    }

    private fun setDirty(dirty: Boolean) {
        _dirty.value = dirty
        handle[DIRTY] = dirty
    }

    fun update(change: (Recipe) -> Recipe) = set(change(_recipe.value))

    fun setSourceText(text: String) {
        _sourceText.value = text
        handle[SOURCE] = text
        setDirty(true)
    }

    fun dismissError() { _error.value = null }

    // --- photos and categories: the first is the primary one, and the single field follows it ---

    private fun setImages(images: List<String>) = update { it.copy(images = images, image = images.firstOrNull() ?: "") }

    fun makeMainPhoto(image: String) = _recipe.value.photoList().let { all -> setImages(listOf(image) + all.filter { it != image }) }

    fun removePhoto(image: String) = setImages(_recipe.value.photoList().filter { it != image })

    fun removeAllPhotos() = setImages(emptyList())

    fun addPhotoLink(text: String): Boolean {
        val link = text.trim()
        if (!link.startsWith("https://") && !link.startsWith("http://")) {
            _error.value = PHOTO_LINK
            return false
        }
        setImages((_recipe.value.photoList() + link).take(MAX_PHOTOS))
        return true
    }

    /**
     * Adds a photo picked on the phone: converted when it isn't JPEG, PNG or WebP (an iPhone's HEIC), shrunk with a
     * thumbnail, and added through the cookbook, which keeps it on this device until it uploads.
     */
    fun addPhoto(bytes: ByteArray) {
        if (_uploading.value) return
        _uploading.value = true
        viewModelScope.launch {
            try {
                val reference = withContext(compute) {
                    val (photo, mime) = preparable(bytes)
                    val prepared = preparePhoto(photo, mime)
                    cookbook.addPhoto(prepared.photo, prepared.photoMime, prepared.thumbnail)
                }
                setImages((_recipe.value.photoList() + reference).take(MAX_PHOTOS))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _error.value = e.message?.takeIf { it.isNotBlank() } ?: UPLOAD_FAILED
            } finally {
                _uploading.value = false
            }
        }
    }

    fun toggleCategory(category: String, checked: Boolean) = update { r ->
        val list = if (checked) recipeCategories(r) + category else recipeCategories(r).filter { it != category }
        r.copy(categories = list, category = list.firstOrNull() ?: r.category)
    }

    // --- ingredients ---

    fun addIngredient() = update { it.copy(ingredients = it.ingredients + IngredientLine(Ids.uuid(), "", null, "", "", "", "")) }

    fun changeIngredient(id: String, change: (IngredientLine) -> IngredientLine) =
        update { r -> r.copy(ingredients = r.ingredients.map { if (it.id == id) change(it) else it }) }

    fun removeIngredient(id: String) = update { r -> r.copy(ingredients = r.ingredients.filter { it.id != id }) }

    /** "Paste an ingredient list": one ingredient per line, blank lines skipped. */
    fun pasteIngredients(text: String) = update { r ->
        r.copy(ingredients = r.ingredients + text.split('\n').map { it.trim() }.filter { it.isNotEmpty() }.map { parseIngredient(it) })
    }

    // --- nutrition and related ---

    /** Editing a value marks the nutrition as the cook's own (`estimated: false`). */
    fun setNutrient(key: String, value: Double?) = update { r ->
        val n = r.nutrition ?: Nutrition()
        val changed = when (key) {
            "calories" -> n.copy(calories = value); "protein" -> n.copy(protein = value); "carbs" -> n.copy(carbs = value)
            "fat" -> n.copy(fat = value); "fiber" -> n.copy(fiber = value); "sugar" -> n.copy(sugar = value)
            else -> n.copy(sodium = value)
        }
        r.copy(nutrition = changed.copy(estimated = false))
    }

    fun setServingSize(text: String) = update { r -> r.copy(nutrition = (r.nutrition ?: Nutrition()).copy(servingSize = text)) }

    fun addRelated(id: String) = update { r -> r.copy(related = (r.related + id).distinct()) }

    fun removeRelated(id: String) = update { r -> r.copy(related = r.related.filter { it != id }) }

    // --- versions and saving ---

    /** "Load latest version": the stored recipe (and draft text) replace the form. */
    fun loadLatest() {
        val s = current()
        val latest = stored(s) ?: return
        set(latest, dirty = false)
        _sourceText.value = draftOf(s)?.text ?: ""
        handle[SOURCE] = _sourceText.value
    }

    /** "Save recipe": `recipe.save` with the whole recipe, guarded by the version opened when it is already saved. */
    fun save() {
        viewModelScope.launch {
            val r = _recipe.value
            val exists = existing
            val payload = withContext(compute) {
                val fields = CookbookJson.encodeToJsonElement(Recipe.serializer(), r).jsonObject
                JsonObject(if (exists) fields + ("expectedUpdatedAt" to JsonPrimitive(r.updatedAt)) else fields)
            }
            cookbook.save("recipe.save", payload)
                .onSuccess {
                    // Now the saved version: no "newer version" while the screen moves on.
                    stored(current())?.let { set(it, dirty = false) } ?: setDirty(false)
                    _saved.value = r.id
                }
                .onFailure(::failed)
        }
    }

    /** "Keep as draft" / "Save draft & source text": `draft.save`, as the website sends it. */
    fun saveDraft() {
        viewModelScope.launch {
            val r = _recipe.value
            val draft = draftOf(current())
            val payload = withContext(compute) {
                buildJsonObject {
                    draft?.let { put("id", it.id) }
                    put("recipe", CookbookJson.encodeToJsonElement(Recipe.serializer(), r))
                    put("text", _sourceText.value)
                    put("warnings", JsonArray((draft?.warnings ?: emptyList()).map(::JsonPrimitive)))
                    if (draft != null) put("expectedUpdatedAt", r.updatedAt)
                }
            }
            cookbook.save("draft.save", payload)
                .onSuccess { loadLatest() }
                .onFailure(::failed)
        }
    }

    private fun failed(e: Throwable) {
        if (e is CancellationException) throw e
        _error.value = e.message?.takeIf { it.isNotBlank() } ?: SAVE_FAILED
    }

    private companion object {
        const val RECIPE = "editor.recipe"
        const val SOURCE = "editor.source"
        const val DIRTY = "editor.dirty"
    }
}
