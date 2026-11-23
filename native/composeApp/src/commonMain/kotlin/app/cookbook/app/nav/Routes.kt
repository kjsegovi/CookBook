package app.cookbook.app.nav

import kotlinx.serialization.Serializable

/**
 * The app's destinations, as type-safe Navigation routes. They are saved with the back stack, so the open tab and
 * screen survive rotation and process death.
 */
@Serializable
sealed interface Route {
    @Serializable data object Home : Route
    /** The library; [category] and [status] (`try`, ...) are the website's `?category=` and `?status=` filters. */
    @Serializable data class Recipes(val category: String? = null, val status: String? = null) : Route
    @Serializable data class Recipe(val id: String) : Route
    /** `id == null` is a new recipe. */
    @Serializable data class EditRecipe(val id: String? = null) : Route
    @Serializable data class Draft(val id: String) : Route
    @Serializable data object Plan : Route
    @Serializable data object Menus : Route
    @Serializable data object Pantry : Route
    @Serializable data object Shopping : Route
    @Serializable data object Settings : Route
}
