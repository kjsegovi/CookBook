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
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.backhandler.BackHandler
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.input.pointer.pointerInput
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.auth.AuthState
import app.cookbook.app.auth.AuthViewModel
import app.cookbook.app.auth.SignInScreen
import app.cookbook.app.nav.AppNavHost
import app.cookbook.app.photos.LocalPhotoLoader
import app.cookbook.app.photos.photoImageLoader
import app.cookbook.app.platform.LocalPlatformActions
import app.cookbook.app.platform.NoPlatformActions
import app.cookbook.app.platform.PlatformActions
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.core.Cookbook
import coil3.SingletonImageLoader
import coil3.compose.LocalPlatformContext
import coil3.compose.setSingletonImageLoaderFactory
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.emptyFlow
import org.jetbrains.compose.resources.painterResource

/**
 * The root of both apps: Android calls it from `setContent`, iOS through `MainViewController`. [actions] are the host's
 * print, share, keep-awake and open-link services.
 */
@Composable
fun App(container: AppContainer, actions: PlatformActions = NoPlatformActions) {
    // One photo image loader for the process, so its memory cache survives a rotation.
    setSingletonImageLoaderFactory { context -> photoImageLoader(context, container.photos) }
    val loader = SingletonImageLoader.get(LocalPlatformContext.current)
    // Signing out (or switching accounts) clears the photo files; the decoded photos in memory go with them.
    // PhotoRepository keeps no photo bytes in memory, only the disk cache the cookbook clears.
    LaunchedEffect(loader) { container.cookbook.account.drop(1).collect { loader.memoryCache?.clear() } }
    CompositionLocalProvider(LocalPhotoLoader provides loader, LocalPlatformActions provides actions) {
        App(container.cookbook, container.platform.onlineChanges, container.platform.foregroundEvents)
    }
}

/** [App] on a given cookbook, so tests can run it on fakes. */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun App(cookbook: Cookbook, onlineChanges: Flow<Boolean>, foregroundEvents: Flow<Unit> = emptyFlow()) {
    // Connection changes send waiting changes and update the offline state.
    LaunchedEffect(cookbook) {
        onlineChanges.collect { cookbook.connectivityChanged() }
    }

    CookbookTheme {
        val auth = viewModel { AuthViewModel(cookbook) }
        val state by auth.state.collectAsStateWithLifecycle()

        val app = viewModel { AppViewModel(cookbook, foregroundEvents) }

        // One frame, kept composed while signing in again over it, so the tab, back stack and typed text survive.
        val open = cookbook.view.value != null
        val signingIn = state is AuthState.SignedOut
        Box(Modifier.fillMaxSize()) {
            if (state is AuthState.Ready || (signingIn && open)) {
                Box(Modifier.fillMaxSize().then(if (signingIn) Modifier.clearAndSetSemantics { } else Modifier)) {
                    AppNavHost(cookbook, app, onSignIn = auth::requestSignIn)
                }
            }
            when (val s = state) {
                AuthState.Loading -> OpeningScreen()
                AuthState.Ready -> {}
                // Covers the frame and keeps touches from reaching it.
                is AuthState.SignedOut -> Box(Modifier.fillMaxSize().pointerInput(Unit) {}) {
                    // Registered when the overlay appears, so it comes after (and wins over) the navigation's own back
                    // handling: back closes the sign-in screen instead of popping the screen hidden behind it.
                    if (open) BackHandler { auth.cancelSignIn() }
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
