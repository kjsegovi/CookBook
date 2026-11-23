package app.cookbook.core.photos

import okio.FileSystem
import okio.Path.Companion.toPath
import platform.Foundation.NSApplicationSupportDirectory
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSUserDomainMask

/** The app's photo files, in its Application Support folder (`photos`). */
fun iosPhotoFiles(): PhotoFiles {
    val support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, true).first() as String
    return OkioPhotoFiles(support.toPath() / "photos", FileSystem.SYSTEM)
}
