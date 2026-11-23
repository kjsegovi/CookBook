package app.cookbook.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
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
import app.cookbook.app.recipes.LibraryScreen
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.theme.CookbookTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.painterResource

/** The root of both apps: Android calls it from `setContent`, iOS through `MainViewController`. */
@Composable
fun App(container: AppContainer) {
    val cookbook = container.cookbook
    val scope = rememberCoroutineScope()

    // Connection changes send waiting changes and update the offline state.
    LaunchedEffect(cookbook) {
        container.platform.onlineChanges.collect { cookbook.connectivityChanged() }
    }

    CookbookTheme {
        val auth = viewModel { AuthViewModel(cookbook) }
        val state by auth.state.collectAsStateWithLifecycle()

        // Back in the foreground: get the latest cookbook. The first start is AuthViewModel's open().
        LifecycleEventEffect(Lifecycle.Event.ON_START) {
            if (auth.state.value == AuthState.Ready) scope.launch {
                // A failed refresh is shown through status and lastError; the saved copy stays open.
                try { cookbook.refresh() } catch (e: CancellationException) { throw e } catch (e: Exception) { }
            }
        }

        when (val s = state) {
            AuthState.Loading -> OpeningScreen()
            is AuthState.SignedOut -> SignInScreen(auth, s.error)
            AuthState.Ready -> LibraryScreen(cookbook)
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
