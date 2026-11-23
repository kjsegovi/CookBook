package app.cookbook.app.auth

import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryStore
import app.cookbook.app.PASSWORD
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals

@OptIn(ExperimentalCoroutinesApi::class)
class AuthViewModelTest {
    private class World(scope: TestScope, signedIn: Boolean = false) {
        val session = FakeSession(signedIn)
        val api = FakeApi()
        val store = MemoryStore()
        val cookbook = Cookbook(
            TEST_CONFIG, session, store, api, scope.backgroundScope, { true },
            dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher,
        )
    }

    private fun TestScope.world(signedIn: Boolean = false): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this, signedIn)
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun opensToTheSavedCookbook() = runTest {
        val w = world()
        // Signed in on this device before; the sign-in can't be checked now, so the saved copy opens.
        w.store.setLastAccount("user")
        w.store.writeSnapshot("user", Snapshot("household", 1, w.api.snapshot.state))
        val vm = AuthViewModel(w.cookbook)
        assertEquals(AuthState.Loading, vm.state.value)
        advanceUntilIdle()
        assertEquals(AuthState.Ready, vm.state.value)
    }

    @Test fun withNothingSavedAndNoSignInAsksToSignIn() = runTest {
        val w = world()
        val vm = AuthViewModel(w.cookbook)
        advanceUntilIdle()
        assertEquals(AuthState.SignedOut(null), vm.state.value)
    }

    @Test fun aWrongPasswordShowsTheWebsitesText() = runTest {
        val w = world()
        val vm = AuthViewModel(w.cookbook)
        advanceUntilIdle()
        vm.signIn("qa@example.test", "wrong")
        advanceUntilIdle()
        assertEquals(AuthState.SignedOut("That email and password didn’t match. Please try again."), vm.state.value)
    }

    @Test fun signingInOpensTheCookbook() = runTest {
        val w = world()
        val vm = AuthViewModel(w.cookbook)
        advanceUntilIdle()
        vm.signIn(" qa@example.test ", PASSWORD)
        advanceUntilIdle()
        assertEquals(AuthState.Ready, vm.state.value)
    }

    @Test fun signingOutReturnsToSignIn() = runTest {
        val w = world(signedIn = true)
        val vm = AuthViewModel(w.cookbook)
        advanceUntilIdle()
        assertEquals(AuthState.Ready, vm.state.value)
        w.cookbook.signOut()
        advanceUntilIdle()
        assertEquals(AuthState.SignedOut(null), vm.state.value)
    }

    @Test fun resetLinkReturnsToTheRecoveryPage() = runTest {
        val w = world()
        val vm = AuthViewModel(w.cookbook)
        advanceUntilIdle()
        vm.sendReset(" qa@example.test ")
        advanceUntilIdle()
        assertEquals(listOf("qa@example.test" to "https://kitchen.example.test/?auth=recovery"), w.session.resets)
        assertEquals("If an account exists for that email, a password reset link is on its way.", vm.notice.value)
    }
}
