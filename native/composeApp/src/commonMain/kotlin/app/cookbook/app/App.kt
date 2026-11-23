package app.cookbook.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.auth.AuthState
import app.cookbook.app.auth.AuthViewModel
import app.cookbook.app.auth.SignInScreen
import app.cookbook.app.nav.AppNavHost
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.core.Cookbook
import kotlinx.coroutines.flow.Flow
import org.jetbrains.compose.resources.painterResource

/** The root of both apps: Android calls it from `setContent`, iOS through `MainViewController`. */
@Composable
fun App(container: AppContainer) = App(container.cookbook, container.platform.onlineChanges)

/** [App] on a given cookbook, so tests can run it on fakes. */
@Composable
internal fun App(cookbook: Cookbook, onlineChanges: Flow<Boolean>) {
    // Connection changes send waiting changes and update the offline state.
    LaunchedEffect(cookbook) {
        onlineChanges.collect { cookbook.connectivityChanged() }
    }

    CookbookTheme {
        val auth = viewModel { AuthViewModel(cookbook) }
        val state by auth.state.collectAsStateWithLifecycle()

        val app = viewModel { AppViewModel(cookbook) }

        // Back in the foreground: get the latest cookbook. The view-model skips the first start (AuthViewModel's
        // open()) and an activity recreation.
        LifecycleEventEffect(Lifecycle.Event.ON_STOP) { app.onBackground() }
        LifecycleEventEffect(Lifecycle.Event.ON_START) { app.onForeground() }

        // Signing in again over an open cookbook keeps the cookbook (and its tab) underneath.
        val open = cookbook.view.value != null
        Box(Modifier.fillMaxSize()) {
            when (val s = state) {
                AuthState.Loading -> OpeningScreen()
                AuthState.Ready -> AppNavHost(cookbook, app, onSignIn = auth::requestSignIn)
                is AuthState.SignedOut -> {
                    if (open) AppNavHost(cookbook, app, onSignIn = auth::requestSignIn)
                    SignInScreen(auth, s.error, onCancel = if (open) auth::cancelSignIn else null)
                }
            }
        }
    }
}

/** The website's loading state: "Opening your cookbook…". */
@Composable
private fun OpeningScreen() {
    val colors = CookbookTheme.colors
    Column(
        Modifier.fillMaxSize().background(colors.paper),
        verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(painterResource(Res.drawable.ic_book_open), null, tint = colors.green, modifier = Modifier.size(36.dp))
        Text("Opening your cookbook…", style = MaterialTheme.typography.headlineSmall, color = colors.ink)
    }
}
