package app.cookbook.app.sync

import app.cookbook.core.sync.SyncStatus
import kotlin.test.Test
import kotlin.test.assertEquals

/** The banner's texts are the website's (src/components/kitchen.tsx, the `.alerts` area). */
class SyncBannerStateTest {
    private fun status(pending: Int = 0, offline: Boolean = false) = SyncStatus(pending, emptyList(), offline, false)

    @Test fun inSyncShowsNothing() {
        assertEquals(SyncBannerState(null, null, false), syncBannerState(status(), null, false))
    }

    @Test fun offlineWithOneChange() {
        assertEquals(
            "Offline. 1 change is saved on this device and will sync when you’re back online.",
            syncBannerState(status(1, offline = true), null, false).notice,
        )
    }

    @Test fun offlineWithSeveralChanges() {
        assertEquals(
            "Offline. 3 changes are saved on this device and will sync when you’re back online.",
            syncBannerState(status(3, offline = true), null, false).notice,
        )
    }

    @Test fun onlineSyncing() {
        assertEquals("Syncing 1 change…", syncBannerState(status(1), null, false).notice)
        assertEquals("Syncing 2 changes…", syncBannerState(status(2), null, false).notice)
    }

    @Test fun lastErrorIsShownAndReplacesTheNotice() {
        val state = syncBannerState(status(2), "The cookbook response could not be read. Please try again.", false)
        assertEquals("The cookbook response could not be read. Please try again.", state.error)
        assertEquals(null, state.notice)
    }

    @Test fun offlineErrorYieldsToTheMoreSpecificOfflineNotice() {
        val state = syncBannerState(status(2, offline = true), "You’re offline.", false)
        assertEquals(null, state.error)
        assertEquals("Offline. 2 changes are saved on this device and will sync when you’re back online.", state.notice)
    }

    @Test fun offlineWithNothingWaitingShowsTheOfflineError() {
        assertEquals("You’re offline.", syncBannerState(status(0, offline = true), "You’re offline.", false).error)
    }

    @Test fun refreshingShowsCheckingForUpdatesOnlyWhenNothingIsUnsynced() {
        assertEquals("Checking for updates…", syncBannerState(status(), null, false, refreshing = true).notice)
        assertEquals("Syncing 2 changes…", syncBannerState(status(2), null, false, refreshing = true).notice)
        assertEquals(null, syncBannerState(status(), "Boom", false, refreshing = true).notice, "an error replaces it")
        assertEquals(null, syncBannerState(status(), null, false, refreshing = false).notice)
    }

    @Test fun signInIsOfferedWhenTheSessionIsGone() {
        val withError = syncBannerState(status(), "Please sign in to open your cookbook.", true)
        assertEquals(true, withError.showSignIn)
        assertEquals("Please sign in to open your cookbook.", withError.error)
        // Nothing else to say: the banner explains itself.
        assertEquals(SIGN_IN_PROMPT, syncBannerState(status(), null, true).error)
        // Changes are waiting: the notice stays, with the button.
        val waiting = syncBannerState(status(2), null, true)
        assertEquals("Syncing 2 changes…", waiting.notice)
        assertEquals(true, waiting.showSignIn)
    }
}
