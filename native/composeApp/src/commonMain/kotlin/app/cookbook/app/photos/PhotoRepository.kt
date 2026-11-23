package app.cookbook.app.photos

import app.cookbook.core.api.CookbookApi
import app.cookbook.core.photos.PhotoFiles
import app.cookbook.core.photos.photoCacheName
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** The server signs at most this many photos per request. */
private const val BATCH = 24
/** Requests arriving this close together share one signing request (cards come into view a frame at a time). */
private const val BATCH_WINDOW_MS = 16L

/**
 * Recipe photos for the screens, kept on this device so they show offline. Port of the website's photo-cache.ts and
 * photo-resolver.ts: private `photo:` references are signed in batches of up to 24 (signed links expire, so the bytes
 * are kept under the stable reference instead), web images are fetched directly. Photos added on this device are
 * already in the cache ([app.cookbook.core.Cookbook.addPhoto] puts them there).
 *
 * [download] fetches an address's bytes, or null when it fails. [scope] runs the batched signing requests; it must
 * use a SupervisorJob. Safe to call from any thread; the file work happens in [files], off the caller's thread.
 */
class PhotoRepository(
    private val api: CookbookApi,
    private val files: PhotoFiles,
    private val scope: CoroutineScope,
    private val download: suspend (url: String) -> ByteArray?,
) {
    private val lock = Mutex()
    /** Waiting to be signed, by variant, then reference. */
    private var queued = mutableMapOf<String, LinkedHashMap<String, CompletableDeferred<Pair<String, String?>?>>>()
    private var scheduled = false

    /**
     * The photo's bytes in [variant] ("thumbnail" or "full"; ignored for web images), or null when it can't be loaded
     * now (no connection, or no such photo). A missing thumbnail falls back to the full photo.
     */
    suspend fun image(reference: String, variant: String): ByteArray? {
        val private = reference.startsWith("photo:")
        // Recipe images are already checked addresses (the commands keep only `photo:` and http(s) links).
        if (!private && !reference.startsWith("https://") && !reference.startsWith("http://")) return null
        val name = photoCacheName(reference, if (private) variant else "web")
        files.read(name)?.let { return it }
        val urls = if (private) {
            val (url, fallback) = sign(reference, variant) ?: return null
            listOfNotNull(url, fallback)
        } else listOf(reference)
        for (url in urls.distinct()) {
            val bytes = try {
                download(url)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                null
            } ?: continue
            try {
                files.write(name, bytes)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Shown this time; loaded again next time.
            }
            return bytes
        }
        return null
    }

    /** The photo's signed address and fallback, from a batched request; null when it can't be signed. */
    private suspend fun sign(reference: String, variant: String): Pair<String, String?>? {
        val waiter = lock.withLock {
            val waiter = queued.getOrPut(variant) { LinkedHashMap() }.getOrPut(reference) { CompletableDeferred() }
            if (!scheduled) {
                scheduled = true
                scope.launch { delay(BATCH_WINDOW_MS); flush() }
            }
            waiter
        }
        return waiter.await()
    }

    private suspend fun flush() {
        val batches = lock.withLock {
            scheduled = false
            queued.also { queued = mutableMapOf() }
        }
        try {
            coroutineScope {
                for ((variant, waiters) in batches) for (batch in waiters.entries.chunked(BATCH)) launch {
                    val urls = try {
                        api.photoUrls(batch.map { it.key }, variant)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        emptyMap()
                    }
                    batch.forEach { (reference, waiter) -> waiter.complete(urls[reference]) }
                }
            }
        } finally {
            // Stopped early: nobody is left waiting.
            batches.values.forEach { waiters -> waiters.values.forEach { it.complete(null) } }
        }
    }
}
