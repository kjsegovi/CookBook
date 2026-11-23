package app.cookbook.app.recipes

import androidx.lifecycle.SavedStateHandle
import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryStore
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.ImportDraft
import app.cookbook.core.domain.IngredientLine
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Runnable
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class EditorViewModelTest {
    private val soup = blankRecipe("r1", "2026-01-01T00:00:00.000Z").copy(
        title = "Lemon soup", updatedAt = "2026-01-02T00:00:00.000Z", steps = listOf("Simmer."),
        ingredients = listOf(IngredientLine("i1", "lemon", 1.0, "", "", "", "1 lemon")),
        images = listOf("https://img.example.test/a.jpg", "https://img.example.test/b.jpg"), image = "https://img.example.test/a.jpg",
    )
    private val draft = ImportDraft("d1", blankRecipe("r9", "2026-01-01T00:00:00.000Z").copy(title = "Imported"), "source text", listOf("Check it."), "2026-01-01T00:00:00.000Z")

    private class World(scope: TestScope, recipes: List<Recipe>, drafts: List<ImportDraft>) {
        var online = false
        val api = FakeApi(Snapshot("household", 1, initialState().copy(recipes = recipes, drafts = drafts)))
        val store = MemoryStore().also { it.setLastAccount("user"); it.writeSnapshot("user", api.snapshot) }
        val dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher
        val cookbook = Cookbook(TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { online }, dispatcher = dispatcher)
        fun vm(recipeId: String? = null, draftId: String? = null, handle: SavedStateHandle = SavedStateHandle(), compute: CoroutineDispatcher = dispatcher) =
            EditorViewModel(cookbook, recipeId, draftId, handle, compute = compute)
        /** The last queued change of [type]. */
        fun queued(type: String) = store.outbox("user").last { it.type == type }.payload as JsonObject
    }

    private suspend fun TestScope.world(recipes: List<Recipe> = listOf(soup), drafts: List<ImportDraft> = listOf(draft)): World {
        Dispatchers.setMain(coroutineContext[ContinuationInterceptor] as CoroutineDispatcher)
        return World(this, recipes, drafts).also { it.cookbook.open() }
    }

    @AfterTest fun tearDown() = Dispatchers.resetMain()

    @Test fun savesWithExpectedUpdatedAtOnlyForExistingRecipes() = runTest {
        val w = world()
        val existing = w.vm(recipeId = "r1")
        existing.update { it.copy(title = "Better lemon soup") }
        existing.save()
        advanceUntilIdle()
        val edit = w.queued("recipe.save")
        assertEquals(JsonPrimitive("Better lemon soup"), edit["title"])
        assertEquals(JsonPrimitive("2026-01-02T00:00:00.000Z"), edit["expectedUpdatedAt"])
        assertEquals("r1", existing.saved.value)

        val fresh = w.vm()
        fresh.update { it.copy(title = "Toast", steps = listOf("Toast it.")) }
        fresh.pasteIngredients("2 slices bread")
        fresh.save()
        advanceUntilIdle()
        val created = w.queued("recipe.save")
        assertEquals(JsonPrimitive("Toast"), created["title"])
        assertFalse("expectedUpdatedAt" in created, "a new recipe has no version to check")
        assertTrue(w.cookbook.view.value!!.state.recipes.any { it.title == "Toast" })
    }

    @Test fun newRecipesStartWithTheKitchenServings() = runTest {
        val w = world()
        val fresh = w.vm()
        assertEquals(w.cookbook.view.value!!.state.settings.servings, fresh.recipe.value.servings)
        assertFalse(fresh.newerVersionAvailable.value)
    }

    @Test fun editorShowsNewerVersionBanner() = runTest {
        val w = world()
        val vm = w.vm(recipeId = "r1")
        vm.update { it.copy(notes = "typed but not saved") }
        assertFalse(vm.newerVersionAvailable.value)
        // Another device saves a newer version, and a refresh replaces the view under the editor.
        w.online = true
        w.api.snapshot = w.api.snapshot.copy(
            revision = 2,
            state = w.api.snapshot.state.copy(recipes = listOf(soup.copy(title = "Their soup", updatedAt = "2026-01-03T00:00:00.000Z"))),
        )
        w.cookbook.refresh()
        advanceUntilIdle()
        assertTrue(vm.newerVersionAvailable.value)
        // The typed text is kept until the latest version is loaded on purpose.
        assertEquals("typed but not saved", vm.recipe.value.notes)
        assertTrue(vm.dirty.value)
        vm.loadLatest()
        advanceUntilIdle()
        assertFalse(vm.newerVersionAvailable.value)
        assertEquals("Their soup", vm.recipe.value.title)
        assertFalse(vm.dirty.value)
    }

    @Test fun pasteParsesIngredients() = runTest {
        val w = world()
        val vm = w.vm(recipeId = "r1")
        vm.pasteIngredients("2 cups basmati rice\n\n  1/2 tsp salt \n3 eggs")
        val lines = vm.recipe.value.ingredients
        assertEquals(listOf("lemon", "basmati rice", "salt", "eggs"), lines.map { it.name })
        assertEquals(listOf(1.0, 2.0, 0.5, 3.0), lines.map { it.amount })
        assertEquals(listOf("", "cups", "tsp", ""), lines.map { it.unit })
        assertEquals(4, lines.map { it.id }.distinct().size, "each pasted line gets its own id")
    }

    @Test fun changingPrimaryPhotoMovesItFirst() = runTest {
        val w = world()
        val vm = w.vm(recipeId = "r1")
        vm.makeMainPhoto("https://img.example.test/b.jpg")
        assertEquals(listOf("https://img.example.test/b.jpg", "https://img.example.test/a.jpg"), vm.recipe.value.images)
        assertEquals("https://img.example.test/b.jpg", vm.recipe.value.image)
        vm.removePhoto("https://img.example.test/b.jpg")
        assertEquals("https://img.example.test/a.jpg", vm.recipe.value.image)
        vm.addPhotoLink("ftp://nope")
        assertEquals("Enter a photo link starting with https://", vm.error.value)
        vm.addPhotoLink("  https://img.example.test/c.jpg ")
        assertEquals(listOf("https://img.example.test/a.jpg", "https://img.example.test/c.jpg"), vm.recipe.value.images)
    }

    @Test fun firstCheckedCategoryIsTheMainOne() = runTest {
        val w = world()
        val vm = w.vm(recipeId = "r1")
        vm.toggleCategory("Sides", true)
        assertEquals(listOf("Entrées", "Sides"), vm.recipe.value.categories)
        vm.toggleCategory("Entrées", false)
        assertEquals(listOf("Sides"), vm.recipe.value.categories)
        assertEquals("Sides", vm.recipe.value.category)
    }

    @Test fun errorsFromSaveShowOnForm() = runTest {
        val w = world()
        val vm = w.vm()
        vm.save()
        advanceUntilIdle()
        assertEquals("Add a title, at least one named ingredient, and instructions before saving.", vm.error.value)
        assertNull(vm.saved.value)
        vm.dismissError()
        assertNull(vm.error.value)
    }

    @Test fun savingADraftToTheLibraryAddsTheRecipeAndRemovesTheDraft() = runTest {
        val w = world()
        val vm = w.vm(draftId = "d1")
        vm.update { it.copy(title = "Imported soup", steps = listOf("Simmer.")) }
        vm.pasteIngredients("1 lemon")
        vm.save()
        advanceUntilIdle()
        assertNull(vm.error.value)
        val payload = w.queued("recipe.save")
        // A draft's recipe is new to the library: no version guard.
        assertNull(payload["expectedUpdatedAt"])
        assertEquals("r9", vm.saved.value)
        val state = w.cookbook.view.value!!.state
        assertTrue(state.recipes.any { it.id == "r9" && it.title == "Imported soup" })
        assertTrue(state.drafts.none { it.id == "d1" })
    }

    @Test fun saveDraftSendsTheWebsitePayload() = runTest {
        val w = world()
        val vm = w.vm(draftId = "d1")
        assertEquals("source text", vm.sourceText.value)
        vm.update { it.copy(title = "Imported soup") }
        vm.setSourceText("better source")
        vm.saveDraft()
        advanceUntilIdle()
        val payload = w.queued("draft.save")
        assertEquals(JsonPrimitive("d1"), payload["id"])
        assertEquals(JsonPrimitive("Imported soup"), (payload["recipe"] as JsonObject)["title"])
        assertEquals(JsonPrimitive("better source"), payload["text"])
        assertEquals(JsonArray(listOf(JsonPrimitive("Check it."))), payload["warnings"])
        assertEquals(JsonPrimitive(draft.recipe.updatedAt), payload["expectedUpdatedAt"])
        // The editor follows its own saved draft instead of offering it as a newer version.
        assertFalse(vm.newerVersionAvailable.value)
        assertFalse(vm.dirty.value)
    }

    @Test fun theEditedRecipeSurvivesRecreation() = runTest {
        val w = world()
        val handle = SavedStateHandle()
        w.vm(recipeId = "r1", handle = handle).update { it.copy(title = "Half typed") }
        advanceUntilIdle()
        assertEquals("Half typed", w.vm(recipeId = "r1", handle = handle).recipe.value.title)
    }

    /** Counts what runs on the dispatcher it wraps. */
    private class Recording(private val inner: CoroutineDispatcher) : CoroutineDispatcher() {
        var dispatched = 0
        override fun dispatch(context: kotlin.coroutines.CoroutineContext, block: Runnable) { dispatched++; inner.dispatch(context, block) }
    }

    @Test fun typingIsKeptAfterAPauseAndEncodedOffTheMainThread() = runTest {
        val w = world()
        val handle = SavedStateHandle()
        val compute = Recording(w.dispatcher)
        val vm = w.vm(recipeId = "r1", handle = handle, compute = compute)
        vm.update { it.copy(title = "L") }
        vm.update { it.copy(title = "Le") }
        // Nothing is encoded while typing, on the main thread or anywhere.
        assertNull(handle.get<String>("editor.recipe"))
        assertEquals(0, compute.dispatched)
        advanceUntilIdle()
        assertTrue(handle.get<String>("editor.recipe")!!.contains("\"title\":\"Le\""))
        assertEquals(1, compute.dispatched, "one encoding, on the compute dispatcher, after the pause")
    }

    @Test fun anOversizedFormIsNotKeptInTheSavedState() = runTest {
        val w = world()
        val handle = SavedStateHandle()
        val vm = w.vm(recipeId = "r1", handle = handle)
        vm.update { it.copy(title = "Small") }
        advanceUntilIdle()
        assertTrue(handle.contains("editor.recipe"))
        vm.update { it.copy(notes = "x".repeat(120_000)) }
        advanceUntilIdle()
        assertFalse(handle.contains("editor.recipe"), "too large for the saved state: dropped rather than an old copy kept")
        // After process death it reopens from the stored recipe.
        assertEquals("Lemon soup", w.vm(recipeId = "r1", handle = handle).recipe.value.title)
    }

    @Test fun theServerConfirmingAnOwnDraftSaveShowsNoNewerVersion() = runTest {
        val w = world()
        w.online = true
        // The server stamps its own time on what it saves.
        w.api.serverClock = "2030-05-05T00:00:00.000Z"
        val vm = w.vm(draftId = "d1")
        vm.update { it.copy(title = "Imported soup") }
        vm.saveDraft()
        advanceUntilIdle()
        assertTrue(w.api.commands.any { it.first == "draft.save" }, "the save reached the server")
        val stored = w.cookbook.view.value!!.state.drafts.single { it.id == "d1" }.recipe
        assertEquals("2030-05-05T00:00:00.000Z", stored.updatedAt, "the confirmed copy carries the server's stamp")
        assertFalse(vm.newerVersionAvailable.value)
        assertEquals(stored.updatedAt, vm.recipe.value.updatedAt)
        assertEquals("Imported soup", vm.recipe.value.title)
        // Saving again is checked against the confirmed version, so the server accepts it.
        vm.update { it.copy(title = "Imported soup, again") }
        vm.saveDraft()
        advanceUntilIdle()
        assertEquals(JsonPrimitive("2030-05-05T00:00:00.000Z"), (w.api.commands.last().second as JsonObject)["expectedUpdatedAt"])
        assertEquals(emptyList(), w.cookbook.status.value.problems)
    }

    @Test fun aRecipeSavedOfflineAndReopenedTakesItsConfirmationSilently() = runTest {
        val w = world()
        w.api.serverClock = "2030-05-05T00:00:00.000Z"
        val first = w.vm(recipeId = "r1")
        first.update { it.copy(title = "Better lemon soup") }
        first.save()
        advanceUntilIdle()
        // Opened again before the change has been sent; then the connection returns and the server confirms it.
        val again = w.vm(recipeId = "r1")
        again.update { it.copy(notes = "typed meanwhile") }
        w.online = true
        w.cookbook.connectivityChanged()
        advanceUntilIdle()
        assertTrue(w.api.commands.any { it.first == "recipe.save" })
        assertFalse(again.newerVersionAvailable.value)
        assertEquals("2030-05-05T00:00:00.000Z", again.recipe.value.updatedAt)
        assertEquals("typed meanwhile", again.recipe.value.notes, "typed text is kept")
    }

    @Test fun aSecondSaveWhileTheFirstIsOnItsWayIsIgnored() = runTest {
        val w = world()
        val vm = w.vm(recipeId = "r1")
        vm.update { it.copy(title = "Better lemon soup") }
        vm.save()
        assertTrue(vm.saving.value)
        vm.save()
        advanceUntilIdle()
        assertFalse(vm.saving.value)
        assertEquals(1, w.store.outbox("user").count { it.type == "recipe.save" })
        // And none after the screen has moved on with the saved recipe.
        vm.save()
        advanceUntilIdle()
        assertEquals(1, w.store.outbox("user").count { it.type == "recipe.save" })
    }

}
