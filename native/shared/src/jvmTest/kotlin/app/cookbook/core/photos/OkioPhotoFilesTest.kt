package app.cookbook.core.photos

import kotlinx.coroutines.test.runTest
import okio.FileSystem
import okio.Path.Companion.toOkioPath
import kotlin.io.path.createTempDirectory
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull

class OkioPhotoFilesTest {
    private val root = createTempDirectory("photos").toFile()

    @Test fun writesReadsAndDeletesByRelativePath() = runTest {
        val files = OkioPhotoFiles(root.toOkioPath() / "photos", FileSystem.SYSTEM)
        val path = files.write("uploads/a.webp", byteArrayOf(1, 2))
        assertEquals("uploads/a.webp", path, "saved paths survive the app's folder moving")
        assertContentEquals(byteArrayOf(1, 2), files.read(path))
        files.write(path, byteArrayOf(3))
        assertContentEquals(byteArrayOf(3), files.read(path), "replaced")
        // The same files from a new instance (a later launch).
        assertContentEquals(byteArrayOf(3), OkioPhotoFiles(root.toOkioPath() / "photos", FileSystem.SYSTEM).read(path))
        files.delete(path)
        assertNull(files.read(path))
        files.delete(path)  // nothing to delete
        assertNull(files.read("cache/full/missing"))
    }

    @Test fun clearRemovesAFolder() = runTest {
        val files = OkioPhotoFiles(root.toOkioPath() / "photos", FileSystem.SYSTEM)
        files.write("cache/full/a", byteArrayOf(1))
        files.write("cache/thumbnail/b", byteArrayOf(2))
        files.write("uploads/c.webp", byteArrayOf(3))
        files.clear("cache/")
        assertNull(files.read("cache/full/a"))
        assertNull(files.read("cache/thumbnail/b"))
        assertContentEquals(byteArrayOf(3), files.read("uploads/c.webp"))
        files.clear("cache/")  // nothing left to clear
    }

    @Test fun namesStayInsideTheFolder() = runTest {
        val files = OkioPhotoFiles(root.toOkioPath() / "photos", FileSystem.SYSTEM)
        assertFailsWith<IllegalArgumentException> { files.write("../outside", byteArrayOf(1)) }
        assertFailsWith<IllegalArgumentException> { files.write("/etc/outside", byteArrayOf(1)) }
    }

    @Test fun cacheNamesAreSafeAndDistinct() {
        val a = photoCacheName("photo:h/a.webp", "thumbnail")
        assertEquals(a, photoCacheName("photo:h/a.webp", "thumbnail"))
        assert(a != photoCacheName("photo:h/a.webp", "full"))
        assert(a != photoCacheName("photo:h/b.webp", "thumbnail"))
        assert(Regex("[a-z0-9/]+").matches(a)) { a }
    }
}
