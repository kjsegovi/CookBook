package app.cookbook.core.photos

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.withContext
import okio.FileSystem
import okio.Path
import okio.ByteString.Companion.encodeUtf8
import kotlin.random.Random

/**
 * Photo bytes kept on this device: photos waiting to upload, and the display cache that shows recipe photos offline
 * (the website's photo-cache.ts). [write] returns the path to read the file back by; paths are relative to the files'
 * own folder, so a saved path keeps working when the app's folder moves (iOS moves the app container on updates).
 * Implementations do the file work off the calling thread.
 */
interface PhotoFiles {
    /** Writes (or replaces) the file [name], a relative path such as `uploads/<id>.webp`, and returns its path. */
    suspend fun write(name: String, bytes: ByteArray): String
    /** The file's bytes, or null when there is none or it can't be read. */
    suspend fun read(path: String): ByteArray?
    /** Removes the file; nothing happens when there is none. */
    suspend fun delete(path: String)
    /** Removes every file whose path starts with [prefix], a folder such as `cache/`. */
    suspend fun clear(prefix: String)
}

/** The display cache's folder; every cached photo, private or from the web, is inside it. */
const val PHOTO_CACHE = "cache/"

/**
 * The display cache's file for a photo [reference] (a `photo:` reference or a web address) in [variant]
 * ("thumbnail" or "full"). Hashed, so every reference makes a safe file name.
 */
fun photoCacheName(reference: String, variant: String): String = PHOTO_CACHE + "$variant/" + reference.encodeUtf8().sha256().hex()

/** [PhotoFiles] in the folder [root] of [fileSystem]; a file is replaced in one step, so a reader never sees half of it. */
internal class OkioPhotoFiles(
    private val root: Path,
    private val fileSystem: FileSystem,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) : PhotoFiles {
    override suspend fun clear(prefix: String) {
        val folder = resolve(prefix.trimEnd('/'))
        withContext(io) { fileSystem.deleteRecursively(folder, mustExist = false) }
    }

    private fun resolve(path: String): Path {
        val parts = path.split('/')
        require(path.isNotEmpty() && !path.startsWith("/") && parts.none { it.isEmpty() || it == "." || it == ".." }) {
            "A photo file must be a path inside the photo folder."
        }
        return root / path
    }

    override suspend fun write(name: String, bytes: ByteArray): String {
        val target = resolve(name)
        withContext(io) {
            target.parent?.let { fileSystem.createDirectories(it) }
            // Its own partial file, so two writes of the same name at once can't mix their bytes.
            val partial = target.parent!! / (target.name + "." + Random.nextLong().toULong().toString(16) + ".partial")
            fileSystem.write(partial) { write(bytes) }
            fileSystem.atomicMove(partial, target)
        }
        return name
    }

    override suspend fun read(path: String): ByteArray? {
        val file = resolve(path)
        return withContext(io) {
            try { fileSystem.read(file) { readByteArray() } } catch (e: okio.IOException) { null }
        }
    }

    override suspend fun delete(path: String) {
        val file = resolve(path)
        withContext(io) { fileSystem.delete(file, mustExist = false) }
    }
}
