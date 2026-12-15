package app.cookbook.app.nav

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavDestination
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import app.cookbook.app.AppViewModel
import app.cookbook.app.importing.ImportDialog
import app.cookbook.app.plan.PlanScreen
import app.cookbook.app.recipes.LibraryScreen
import app.cookbook.app.recipes.RecipeDetailScreen
import app.cookbook.app.recipes.RecipeEditorScreen
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.resources.ic_calendar_days
import app.cookbook.app.resources.ic_refresh_cw
import app.cookbook.app.resources.ic_refrigerator
import app.cookbook.app.resources.ic_settings
import app.cookbook.app.resources.ic_shopping_basket
import app.cookbook.app.resources.ic_utensils
import app.cookbook.app.sync.ProblemCard
import app.cookbook.app.sync.SyncBanner
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.app.ui.BannerText
import app.cookbook.app.ui.PageHead
import app.cookbook.core.Cookbook
import androidx.compose.material3.MaterialTheme
import org.jetbrains.compose.resources.DrawableResource
import org.jetbrains.compose.resources.painterResource
import kotlin.reflect.KClass

/** The bottom tabs, in the website's mobile navigation order. */
private enum class Tab(val label: String, val tag: String, val route: Route, val kind: KClass<out Route>, val icon: DrawableResource) {
    Home("Home", "tab-home", Route.Home, Route.Home::class, Res.drawable.ic_book_open),
    Recipes("Recipes", "tab-recipes", Route.Recipes(), Route.Recipes::class, Res.drawable.ic_utensils),
    Plan("Plan", "tab-plan", Route.Plan, Route.Plan::class, Res.drawable.ic_calendar_days),
    Pantry("Pantry", "tab-pantry", Route.Pantry, Route.Pantry::class, Res.drawable.ic_refrigerator),
    Shop("Shop", "tab-shop", Route.Shopping, Route.Shopping::class, Res.drawable.ic_shopping_basket),
}

private fun NavDestination?.isIn(tab: Tab): Boolean = this?.hasRoute(tab.kind) == true ||
    // Recipe screens belong to the Recipes tab.
    (tab == Tab.Recipes && (this?.hasRoute(Route.Recipe::class) == true || this?.hasRoute(Route.EditRecipe::class) == true ||
        this?.hasRoute(Route.Draft::class) == true))

/** The signed-in frame: top bar, banners, the destination and the bottom tabs (the website's `Kitchen` frame). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppNavHost(cookbook: Cookbook, app: AppViewModel, onSignIn: () -> Unit, navController: NavHostController = rememberNavController()) {
    val colors = CookbookTheme.colors
    val entry by navController.currentBackStackEntryAsState()
    val destination = entry?.destination

    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = colors.paper,
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        buildAnnotatedString { append("CookBook"); withStyle(SpanStyle(color = colors.green)) { append(".") } },
                        style = MaterialTheme.typography.titleLarge,
                        color = colors.ink,
                    )
                },
                actions = {
                    IconButton(onClick = { navController.navigate(Route.Menus) { launchSingleTop = true } }, modifier = Modifier.testTag("action-menus")) {
                        Icon(painterResource(Res.drawable.ic_calendar_days), "Menus", tint = colors.ink, modifier = Modifier.size(22.dp))
                    }
                    IconButton(onClick = app::refresh, modifier = Modifier.testTag("action-refresh")) {
                        Icon(painterResource(Res.drawable.ic_refresh_cw), "Refresh kitchen", tint = colors.ink, modifier = Modifier.size(20.dp))
                    }
                    IconButton(onClick = { navController.navigate(Route.Settings) { launchSingleTop = true } }, modifier = Modifier.testTag("action-settings")) {
                        Icon(painterResource(Res.drawable.ic_settings), "Kitchen settings", tint = colors.ink, modifier = Modifier.size(22.dp))
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.surface, titleContentColor = colors.ink),
            )
        },
        bottomBar = {
            NavigationBar(containerColor = colors.surface) {
                for (tab in Tab.entries) {
                    val selected = destination.isIn(tab)
                    NavigationBarItem(
                        selected = selected,
                        onClick = {
                            navController.navigate(tab.route) {
                                // One entry per tab; each tab keeps its own back stack and state.
                                popUpTo(navController.graph.findStartDestination().id) { saveState = true }
                                launchSingleTop = true
                                restoreState = true
                            }
                        },
                        icon = { Icon(painterResource(tab.icon), null, modifier = Modifier.size(22.dp)) },
                        label = { Text(tab.label) },
                        modifier = Modifier.testTag(tab.tag),
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = colors.greenDark, selectedTextColor = colors.greenDark,
                            indicatorColor = colors.wash,
                            unselectedIconColor = colors.muted, unselectedTextColor = colors.muted,
                        ),
                    )
                }
            }
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            Alerts(cookbook, app, onSignIn)
            NavHost(navController, startDestination = Route.Home, modifier = Modifier.weight(1f).fillMaxWidth()) {
                composable<Route.Home> { Placeholder("Your kitchen, all together.", "Recipes to keep. Meals to look forward to.") }
                composable<Route.Recipes> { entry ->
                    val route = entry.toRoute<Route.Recipes>()
                    var importing by rememberSaveable { mutableStateOf(false) }
                    if (importing) ImportDialog(
                        cookbook,
                        onDismiss = { importing = false },
                        onDraft = { importing = false; navController.navigate(Route.Draft(it)) },
                    )
                    LibraryScreen(
                        cookbook, route.category, route.status,
                        onOpenRecipe = { navController.navigate(Route.Recipe(it)) },
                        onOpenDraft = { navController.navigate(Route.Draft(it)) },
                        onImport = { importing = true },
                        onAddRecipe = { navController.navigate(Route.EditRecipe()) },
                    )
                }
                composable<Route.Recipe> { entry ->
                    val id = entry.toRoute<Route.Recipe>().id
                    RecipeDetailScreen(
                        cookbook, id,
                        onBack = { navController.backToLibrary(popRecipe = false) },
                        onEdit = { navController.navigate(Route.EditRecipe(id)) },
                        onDeleted = { navController.backToLibrary(popRecipe = true) },
                        // A new library entry each time, so the category always applies (its filters are seeded once).
                        onCategory = { navController.navigate(Route.Recipes(category = it)) },
                        onOpenRecipe = { navController.navigate(Route.Recipe(it)) },
                    )
                }
                composable<Route.EditRecipe> { entry ->
                    val id = entry.toRoute<Route.EditRecipe>().id
                    RecipeEditorScreen(
                        cookbook, id, null,
                        onSaved = { navController.showSavedRecipe(it) },
                        onBack = { navController.popBackStack() },
                    )
                }
                // The draft review is the recipe editor in draft mode; saving to the library opens the recipe.
                composable<Route.Draft> { entry ->
                    RecipeEditorScreen(
                        cookbook, null, entry.toRoute<Route.Draft>().id,
                        onSaved = { navController.showSavedRecipe(it) },
                        onBack = { navController.popBackStack() },
                    )
                }
                composable<Route.Plan> { PlanScreen(cookbook, onOpenRecipe = { navController.navigate(Route.Recipe(it)) }) }
                composable<Route.Menus> { Placeholder("Menus worth making again.", "Group recipes you make together and plan them in one step.") }
                composable<Route.Pantry> { Placeholder("What’s in your kitchen", "A clear view of what you have, down to the last half bottle.") }
                composable<Route.Shopping> { Placeholder("A little less to think about.", "Your week’s ingredients, minus what you already have.") }
                composable<Route.Settings> { Placeholder("Your kitchen settings", "Make CookBook fit the way your household cooks.") }
            }
        }
    }
}

/** Back to the library: the one just below when there is one (keeping its filters), else an unfiltered one. */
private fun NavHostController.backToLibrary(popRecipe: Boolean) {
    if (previousBackStackEntry?.destination?.hasRoute(Route.Recipes::class) == true) {
        popBackStack()
        return
    }
    navigate(Route.Recipes()) { if (popRecipe) popUpTo<Route.Recipe> { inclusive = true } }
}

/** After a save, the recipe: the screen the editor was opened from, or the recipe in place of the editor. */
private fun NavHostController.showSavedRecipe(id: String) {
    val previous = previousBackStackEntry
    if (previous?.destination?.hasRoute(Route.Recipe::class) == true && previous.toRoute<Route.Recipe>().id == id) {
        popBackStack()
        return
    }
    // The editor, or the draft review, is replaced by the recipe.
    val editor = currentDestination?.id
    navigate(Route.Recipe(id)) { if (editor != null) popUpTo(editor) { inclusive = true } }
}

/** The website's `.alerts` area: rejected changes first, then the error or the sync notice. */
@Composable
private fun Alerts(cookbook: Cookbook, app: AppViewModel, onSignIn: () -> Unit) {
    val status by app.status.collectAsStateWithLifecycle()
    val lastError by app.lastError.collectAsStateWithLifecycle()
    val needsSignIn by app.needsSignIn.collectAsStateWithLifecycle()
    val actionError by app.actionError.collectAsStateWithLifecycle()
    val refreshing by app.refreshing.collectAsStateWithLifecycle()
    val view by cookbook.view.collectAsStateWithLifecycle()
    val state = view?.state
    if (status.problems.isEmpty() && actionError == null && lastError == null && status.pending == 0 && !needsSignIn && !refreshing) return
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (state != null) for (problem in status.problems) {
            ProblemCard(
                problem, state,
                onKeepMine = { app.keepMine(problem) },
                onCopy = { app.saveAsCopy(problem) },
                onDismiss = { app.dismiss(problem) },
            )
        }
        actionError?.let { Banner(BannerKind.Error, onDismiss = app::dismissActionError) { BannerText(it) } }
        SyncBanner(status, lastError, needsSignIn, refreshing, onSignIn)
    }
}

/** Stands in for the screens of the next tasks. */
@Composable
private fun Placeholder(title: String, subtitle: String) {
    Column(Modifier.fillMaxSize().background(CookbookTheme.colors.paper).verticalScroll(rememberScrollState()).padding(PaddingValues(16.dp))) {
        PageHead(title, subtitle)
    }
}
