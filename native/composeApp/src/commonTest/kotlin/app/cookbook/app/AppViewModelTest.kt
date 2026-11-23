package app.cookbook.app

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
class AppViewModelTest {
    private class World(scope: TestScope) {
        val api = FakeApi()
        val store = MemoryStore().also {
            it.setLastAccount("user")
            it.writeSnapshot("user", Snapshot("household", 1, api.snapshot.state))
        }
        var now = 0L
        val cookbook = Cookbook(
            TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { true },
            dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher,
        )
        val vm by lazy { AppViewModel(cookbook) { now } }
    }

    private fun TestScope.world(): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this)
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun firstStartDoesNotRefresh() = runTest {
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        val before = w.api.reads
        w.vm.onForeground(); advanceUntilIdle()
        assertEquals(before, w.api.reads)
    }

    @Test fun returningAfterBackgroundRefreshesOnce() = runTest {
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        val before = w.api.reads
        w.vm.onBackground(); w.now = 30_000
        w.vm.onForeground(); advanceUntilIdle()
        assertEquals(before + 1, w.api.reads)
        // A second start without another stop is not a return to the app.
        w.vm.onForeground(); advanceUntilIdle()
        assertEquals(before + 1, w.api.reads)
    }

    @Test fun recreationDoesNotRefresh() = runTest {
        val w = world()
        w.cookbook.open(); advanceUntilIdle()
        val before = w.api.reads
        w.vm.onBackground(); w.now = 300 // rotation: stopped and started again at once
        w.vm.onForeground(); advanceUntilIdle()
        assertEquals(before, w.api.reads)
    }
}
