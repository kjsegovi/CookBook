package app.cookbook.app.importing

import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryStore
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.ImportDraft
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import app.cookbook.core.sync.SyncFailure
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class ImportViewModelTest {
    private class World(scope: TestScope, var online: Boolean) {
        val api = FakeApi(Snapshot("household", 1, initialState()))
        val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { online }, dispatcher = dispatcher)
        val imports = mutableListOf<String>()
        init {
            api.importer = { url, _, _ ->
                imports += url
                val draft = ImportDraft("draft-1", blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(title = "Soup", sourceUrl = url), "", emptyList(), "2026-01-01T00:00:00.000Z")
                val snapshot = api.snapshot.copy(revision = api.snapshot.revision + 1, state = api.snapshot.state.copy(drafts = listOf(draft)))
                api.snapshot = snapshot
                snapshot to "draft-1"
            }
        }
        fun vm() = ImportViewModel(cookbook)
        fun queued(type: String) = store.outbox("user").last { it.type == type }.payload as JsonObject
    }

    private suspend fun TestScope.world(online: Boolean = true): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this, online).also { it.cookbook.open() }
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun importOnlineNavigatesToDraft() = runTest {
        val w = world()
        val vm = w.vm()
        vm.import("  https://example.com/soup  ")
        advanceUntilIdle()
        assertEquals("draft-1", vm.draftId.value)
        assertEquals(listOf("https://example.com/soup"), w.imports)
        assertFalse(vm.busy.value)
        assertNull(vm.error.value)
        // The draft is in the cookbook the review screen opens.
        assertTrue(w.cookbook.view.value!!.state.drafts.any { it.id == "draft-1" })
    }

    @Test fun importOfflineSavesDraftWithWarning() = runTest {
        val w = world(online = false)
        val vm = w.vm()
        vm.import("https://www.example.com/soup")
        advanceUntilIdle()
        val id = assertNotNull(vm.draftId.value)
        assertTrue(w.imports.isEmpty())
        val saved = w.queued("draft.save")
        assertEquals(JsonPrimitive(id), saved["id"])
        assertEquals(JsonPrimitive("https://www.example.com/soup"), saved["text"])
        assertEquals(
            JsonArray(listOf(JsonPrimitive("Saved while offline. When you’re back online, use Import a link with this address to bring in the recipe."))),
            saved["warnings"],
        )
        assertEquals(JsonPrimitive("example.com"), saved["recipe"]!!.jsonObject["title"])
        assertEquals(JsonPrimitive("https://www.example.com/soup"), saved["recipe"]!!.jsonObject["sourceUrl"])
    }

    @Test fun startFromTextCreatesBlankDraft() = runTest {
        val w = world()
        val vm = w.vm()
        vm.startFromText()
        advanceUntilIdle()
        val id = assertNotNull(vm.draftId.value)
        // Online, the change goes to the server as it is saved.
        val saved = w.api.commands.last { it.first == "draft.save" }.second.jsonObject
        assertEquals(JsonPrimitive(id), saved["id"])
        assertEquals(JsonPrimitive(""), saved["text"])
        assertEquals(
            listOf(JsonPrimitive("Paste recipe text below, then use the connected assistant or fill in the recipe manually.")),
            saved["warnings"]!!.jsonArray.toList(),
        )
        assertEquals(JsonPrimitive(""), saved["recipe"]!!.jsonObject["title"])
    }

    @Test fun doubleTapImportsOnce() = runTest {
        val w = world()
        val gate = CompletableDeferred<Unit>()
        val inner = w.api.importer!!
        w.api.importer = { u, i, h -> gate.await(); inner(u, i, h) }
        val vm = w.vm()
        vm.import("https://example.com/soup")
        vm.import("https://example.com/soup")
        advanceUntilIdle()
        assertTrue(vm.busy.value)
        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(1, w.imports.size)
        assertFalse(vm.busy.value)
    }

    @Test fun failedImportShowsTheErrorAndAllowsRetry() = runTest {
        val w = world()
        val inner = w.api.importer!!
        var fail = true
        w.api.importer = { u, i, h -> if (fail) throw SyncFailure("This link could not be imported.", 422) else inner(u, i, h) }
        val vm = w.vm()
        vm.import("https://example.com/soup")
        advanceUntilIdle()
        assertEquals("This link could not be imported.", vm.error.value)
        assertNull(vm.draftId.value)
        assertFalse(vm.busy.value)
        fail = false
        vm.import("https://example.com/soup")
        advanceUntilIdle()
        assertNull(vm.error.value)
        assertEquals("draft-1", vm.draftId.value)
    }

    @Test fun aLinkWithoutHttpIsRefused() = runTest {
        val w = world()
        val vm = w.vm()
        vm.import("soup")
        advanceUntilIdle()
        assertEquals("Enter a link starting with https://", vm.error.value)
        assertTrue(w.imports.isEmpty())
        assertNull(vm.draftId.value)
    }
}
