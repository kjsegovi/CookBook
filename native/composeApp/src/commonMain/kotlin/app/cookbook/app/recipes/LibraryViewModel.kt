package app.cookbook.app.recipes

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Recipe
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.transformLatest
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** How long typing must pause before the search runs. */
private const val QUERY_DEBOUNCE_MS = 200L

/**
 * The library's filters and results. The filters live in [handle] so they survive rotation and process death; the
 * results are computed on [compute] (`Dispatchers.Default`), never on the main thread. [category] and [status] are the
 * route's `?category=` and `?status=`; they seed the filters only the first time.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class LibraryViewModel(
    private val cookbook: Cookbook,
    private val handle: SavedStateHandle,
    private val compute: CoroutineDispatcher = Dispatchers.Default,
    category: String? = null,
    status: String? = null,
) : ViewModel() {
    private val _filters = MutableStateFlow(
        if (handle.contains(QUERY)) read() else LibraryFilters(category = category.orEmpty(), collection = status.orEmpty()).also(::write),
    )
    val filters: StateFlow<LibraryFilters> = _filters

    fun update(change: (LibraryFilters) -> LibraryFilters) {
        val next = change(_filters.value)
        _filters.value = next
        write(next)
    }

    /** The filters with the query held back until typing pauses, so each keystroke does not search the whole library. */
    private val settled = run {
        var lastQuery = _filters.value.query
        _filters.transformLatest { f ->
            if (f.query != lastQuery) delay(QUERY_DEBOUNCE_MS)
            lastQuery = f.query
            emit(f)
        }
    }

    /** `null` until the first result has been computed, so the screen never shows a false "no recipes". */
    val results: StateFlow<List<Recipe>?> = combine(cookbook.view.map { it?.state }.distinctUntilChanged(), settled) { state, f ->
        if (state == null) emptyList() else filterRecipes(state, f)
    }.flowOn(compute).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** The heart on a card; the same payload as the website, guarded by the version the card showed. */
    fun favorite(recipe: Recipe) {
        viewModelScope.launch {
            cookbook.save(
                "recipe.favorite",
                buildJsonObject {
                    put("id", recipe.id)
                    put("favorite", !recipe.favorite)
                    put("expectedUpdatedAt", recipe.updatedAt)
                },
            )
        }
    }

    private fun read() = LibraryFilters(
        query = handle[QUERY] ?: "",
        category = handle[CATEGORY] ?: "",
        collection = handle[COLLECTION] ?: "",
        tags = handle[TAGS] ?: "",
        maxTime = handle.get<Int>(MAX_TIME)?.takeIf { it > 0 },
        pantryReady = handle[PANTRY] ?: false,
        minRating = handle[RATING] ?: 0,
        sort = handle[SORT] ?: "recent",
    )

    private fun write(f: LibraryFilters) {
        handle[QUERY] = f.query
        handle[CATEGORY] = f.category
        handle[COLLECTION] = f.collection
        handle[TAGS] = f.tags
        handle[MAX_TIME] = f.maxTime ?: 0
        handle[PANTRY] = f.pantryReady
        handle[RATING] = f.minRating
        handle[SORT] = f.sort
    }

    private companion object {
        // Prefixed: a back stack entry's handle also holds the route's own arguments.
        const val QUERY = "library.query"
        const val CATEGORY = "library.category"
        const val COLLECTION = "library.collection"
        const val TAGS = "library.tags"
        const val MAX_TIME = "library.maxTime"
        const val PANTRY = "library.pantry"
        const val RATING = "library.rating"
        const val SORT = "library.sort"
    }
}
