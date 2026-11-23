package app.cookbook.core.photos

import android.content.Context
import okio.FileSystem
import okio.Path.Companion.toOkioPath

/** The app's photo files, in its private files folder (`files/photos`). */
fun androidPhotoFiles(context: Context): PhotoFiles =
    OkioPhotoFiles(context.applicationContext.filesDir.toOkioPath() / "photos", FileSystem.SYSTEM)
