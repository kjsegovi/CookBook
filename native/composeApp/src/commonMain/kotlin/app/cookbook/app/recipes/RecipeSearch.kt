package app.cookbook.app.recipes

import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.State
import app.cookbook.core.domain.availability
import app.cookbook.core.domain.inventoryIndex

/** The library's filters and sort, as the website's `Library` keeps them. Empty strings and `null` mean "not set". */
data class LibraryFilters(
    val query: String = "",
    val category: String = "",
    /** `""`, `"try"`, `"favorites"` or `"cooked"`. */
    val collection: String = "",
    /** Comma-separated; every listed tag must match. */
    val tags: String = "",
    val maxTime: Int? = null,
    val pantryReady: Boolean = false,
    /** 0 is any rating. */
    val minRating: Int = 0,
    /** `"recent"`, `"title"`, `"rating"` or `"time"`. */
    val sort: String = "recent",
)

/** Port of `recipeSearchText` (recipe-index.ts): what a search matches against. */
fun recipeSearchText(r: Recipe): String =
    (listOf(r.title, r.description) + r.ingredients.map { it.name } + r.tags).joinToString(" ").lowercase()

// Categories nest with " / " (for example "Dinner / Pasta"); a parent includes its children.
const val CATEGORY_SEPARATOR = " / "

fun recipeCategories(r: Recipe): List<String> = r.categories.ifEmpty { listOf(r.category) }

fun inCategory(r: Recipe, wanted: String): Boolean =
    recipeCategories(r).any { it == wanted || it.startsWith(wanted + CATEGORY_SEPARATOR) }

/** Every category in the settings and on recipes, with each parent of a nested one, sorted. */
fun allCategories(state: State): List<String> {
    val names = HashSet<String>()
    for (c in state.settings.categories + state.recipes.flatMap(::recipeCategories)) {
        val parts = c.split(CATEGORY_SEPARATOR)
        for (i in parts.indices) names += parts.take(i + 1).joinToString(CATEGORY_SEPARATOR)
    }
    return names.sortedWith(titleOrder)
}

/** A nested category shows indented and by its last part only. */
fun categoryLabel(c: String): String {
    val parts = c.split(CATEGORY_SEPARATOR)
    return "  ".repeat(parts.size - 1) + parts.last()
}

// `localeCompare` ignores case first and puts the lowercase form first on a tie.
private val titleOrder: Comparator<String> = Comparator<String> { a, b -> a.compareTo(b, ignoreCase = true) }
    .thenComparator { a, b -> b.compareTo(a) }

/** Pure and thread-agnostic: the ViewModel runs it on `Dispatchers.Default`. The same rules and sort orders as the website. */
fun filterRecipes(state: State, f: LibraryFilters): List<Recipe> {
    val search = f.query.lowercase()
    // The website splits on commas and trims each, so an empty entry (a trailing comma) matches nothing.
    val wantedTags = f.tags.split(',').map { it.trim().lowercase() }
    val cooked = if (f.collection == "cooked") state.batches.mapTo(HashSet()) { it.recipeId } else emptySet()
    val inventory = if (f.pantryReady) inventoryIndex(state) else null
    val matches = state.recipes.filter { r ->
        (search.isEmpty() || recipeSearchText(r).contains(search)) &&
            (f.category.isEmpty() || inCategory(r, f.category)) &&
            (f.minRating <= 0 || r.rating >= f.minRating) &&
            (f.tags.isEmpty() || wantedTags.all { tag -> r.tags.any { it.lowercase() == tag } }) &&
            when (f.collection) {
                "try" -> r.wantToTry
                "favorites" -> r.favorite
                "" -> true
                else -> r.id in cooked
            } &&
            (f.maxTime == null || (r.prepMinutes + r.cookMinutes > 0 && r.prepMinutes + r.cookMinutes <= f.maxTime)) &&
            (inventory == null || availability(state, r, state.settings.servings, inventory).all { it.status == "ready" })
    }
    return when (f.sort) {
        "title" -> matches.sortedWith(compareBy(titleOrder) { it.title })
        "rating" -> matches.sortedWith(compareByDescending<Recipe> { it.rating }.then(compareBy(titleOrder) { it.title }))
        "time" -> matches.sortedBy { it.prepMinutes + it.cookMinutes }
        else -> matches.sortedByDescending { it.createdAt }
    }
}
