package app.cookbook.app.photos

import app.cookbook.app.FakeApi
import app.cookbook.app.FakeSession
import app.cookbook.app.MemoryPhotoFiles
import app.cookbook.app.MemoryStore
import app.cookbook.app.TEST_CONFIG
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.initialState
import app.cookbook.core.domain.parseIngredient
import app.cookbook.core.json.CookbookJson
import app.cookbook.core.photos.photoCacheName
import app.cookbook.core.store.Snapshot
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val HOUSEHOLD = "10000000-0000-4000-8000-000000000001"

class PhotoRepositoryTest {
    private class World(scope: TestScope) {
        val api = FakeApi(Snapshot(HOUSEHOLD, 1, initialState()))
        val store = MemoryStore()
        val files = MemoryPhotoFiles()
        var online = true
        /** What each address downloads to; a missing address fails (404). */
        val web = mutableMapOf<String, ByteArray>()
        val downloads = mutableListOf<String>()
        val cookbook = Cookbook(
            TEST_CONFIG, FakeSession(signedIn = true), store, api, scope.backgroundScope, { online },
            dispatcher = scope.coroutineContext[ContinuationInterceptor] as CoroutineDispatcher, photoFiles = files,
        )
        val photos = PhotoRepository(api, files, scope.backgroundScope) { url -> downloads += url; web[url] }

        fun goOffline() { online = false; api.offline = true; cookbook.connectivityChanged() }
        fun goOnline() { online = true; api.offline = false; cookbook.connectivityChanged() }
    }

    private val photo = "RIFF\u0000\u0000\u0000\u0000WEBPVP8 photo".encodeToByteArray()
    private val thumbnail = "RIFF\u0000\u0000\u0000\u0000WEBPVP8 thumb".encodeToByteArray()

    @Test fun offlinePhotoShowsLocallyAndUploadsBeforeCommand() = runTest {
        val w = World(this)
        w.cookbook.open()
        w.goOffline()
        val reference = w.cookbook.addPhoto(photo, "image/webp", thumbnail)
        // Shown at once from this device, without the network.
        assertContentEquals(thumbnail, w.photos.image(reference, "thumbnail"))
        assertContentEquals(photo, w.photos.image(reference, "full"))
        assertEquals(emptyList(), w.api.photoUrlRequests)
        assertEquals(emptyList(), w.downloads)
        // The recipe that uses it saves offline, and the upload goes first once back online.
        val recipe = blankRecipe("soup", "2026-01-01T00:00:00.000Z").copy(
            title = "Soup", image = reference, images = listOf(reference),
            ingredients = listOf(parseIngredient("1 l stock", "stock")), steps = listOf("Warm it."),
        )
        w.cookbook.save("recipe.save", CookbookJson.encodeToJsonElement(Recipe.serializer(), recipe)).getOrThrow()
        assertEquals(emptyList(), w.api.calls)
        w.goOnline()
        assertTrue(w.cookbook.flush())
        val id = reference.substringAfter('/').substringBefore('.')
        assertEquals(listOf("upload:$id", "command:recipe.save"), w.api.calls)
        assertEquals(emptyList(), w.store.pendingUploads("user"))
    }

    @Test fun photoUrlsAreBatchedBy24() = runTest {
        val w = World(this)
        val references = (1..50).map { "photo:$HOUSEHOLD/00000000-0000-4000-8000-${it.toString().padStart(12, '0')}.webp" }
        references.forEach { w.web["https://signed.example.test/thumbnail/$it"] = it.encodeToByteArray() }
        val images = references.map { async { w.photos.image(it, "thumbnail") } }.awaitAll()
        assertEquals(references, images.map { it!!.decodeToString() })
        assertEquals(listOf(24, 24, 2), w.api.photoUrlRequests.map { it.first.size }.sortedDescending())
        assertEquals(references.toSet(), w.api.photoUrlRequests.flatMap { it.first }.toSet())
        assertTrue(w.api.photoUrlRequests.all { it.second == "thumbnail" })
        // Kept on the device: asking again needs no network.
        assertContentEquals(references[0].encodeToByteArray(), w.files.read(photoCacheName(references[0], "thumbnail")))
        w.api.offline = true
        assertEquals(references[3], w.photos.image(references[3], "thumbnail")!!.decodeToString())
        assertEquals(3, w.api.photoUrlRequests.size)
    }

    @Test fun missingThumbnailFallsBackToFull() = runTest {
        val w = World(this)
        val reference = "photo:$HOUSEHOLD/00000000-0000-4000-8000-000000000001.webp"
        w.api.signedUrl = { _, _ -> "https://signed.example.test/thumb" to "https://signed.example.test/full" }
        w.web["https://signed.example.test/full"] = photo  // the thumbnail address fails
        assertContentEquals(photo, w.photos.image(reference, "thumbnail"))
        assertEquals(listOf("https://signed.example.test/thumb", "https://signed.example.test/full"), w.downloads)
        assertContentEquals(photo, w.files.read(photoCacheName(reference, "thumbnail")))
    }

    @Test fun webImagesAreFetchedDirectly() = runTest {
        val w = World(this)
        w.web["https://images.example.test/soup.jpg"] = photo
        assertContentEquals(photo, w.photos.image("https://images.example.test/soup.jpg", "thumbnail"))
        assertEquals(emptyList(), w.api.photoUrlRequests)
        assertNull(w.photos.image("", "thumbnail"))
        assertNull(w.photos.image("ftp://images.example.test/soup.jpg", "thumbnail"))
    }

    @Test fun anUnavailablePhotoIsNull() = runTest {
        val w = World(this)
        w.api.offline = true
        assertNull(w.photos.image("photo:$HOUSEHOLD/00000000-0000-4000-8000-000000000001.webp", "full"))
        w.api.offline = false
        w.api.signedUrl = { _, _ -> null }
        assertNull(w.photos.image("photo:$HOUSEHOLD/00000000-0000-4000-8000-000000000001.webp", "full"))
    }
}
