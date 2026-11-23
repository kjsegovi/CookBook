package app.cookbook.app.sync

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.app.ui.BannerText
import app.cookbook.core.OFFLINE
import app.cookbook.core.sync.SyncStatus

/** What the banner above the content says. [error] takes the place of [notice], as on the website. */
data class SyncBannerState(val notice: String?, val error: String?, val showSignIn: Boolean)

/** Shown when the saved sign-in is gone and nothing else explains it (the website's own sentence, src/app.tsx). */
const val SIGN_IN_PROMPT = "Your sign-in session could not be restored. Please sign in again."

/** Shown while a refresh runs and nothing is unsynced. */
const val CHECKING = "Checking for updates…"

fun offlineChanges(pending: Int): String =
    "Offline. $pending ${if (pending == 1) "change is" else "changes are"} saved on this device and will sync when you’re back online."

fun syncingChanges(pending: Int): String = "Syncing $pending ${if (pending == 1) "change" else "changes"}…"

/** The texts are the website's (src/components/kitchen.tsx, the `.alerts` area). */
fun syncBannerState(status: SyncStatus, lastError: String?, needsSignIn: Boolean, refreshing: Boolean = false): SyncBannerState {
    val notice = when {
        status.pending > 0 && status.offline -> offlineChanges(status.pending)
        status.pending > 0 -> syncingChanges(status.pending)
        refreshing -> CHECKING
        else -> null
    }
    // "You're offline." says less than the notice about the changes saved here, so the notice replaces it.
    val error = lastError?.takeUnless { it == OFFLINE && notice != null }
    return SyncBannerState(
        notice = if (error == null) notice else null,
        error = error ?: if (needsSignIn && notice == null) SIGN_IN_PROMPT else null,
        showSignIn = needsSignIn,
    )
}

/** The sync notice or error above the content; draws nothing when everything is in sync. */
@Composable
fun SyncBanner(
    status: SyncStatus, lastError: String?, needsSignIn: Boolean, refreshing: Boolean, onSignIn: () -> Unit, modifier: Modifier = Modifier,
) {
    val state = syncBannerState(status, lastError, needsSignIn, refreshing)
    val message = state.error ?: state.notice ?: return
    val colors = CookbookTheme.colors
    Banner(
        kind = if (state.error != null) BannerKind.Error else BannerKind.Notice,
        modifier = modifier.testTag("sync-banner"),
        actions = if (state.showSignIn) {
            { TextButton(onClick = onSignIn) { Text("Sign in", color = colors.green) } }
        } else null,
    ) { BannerText(message) }
}
