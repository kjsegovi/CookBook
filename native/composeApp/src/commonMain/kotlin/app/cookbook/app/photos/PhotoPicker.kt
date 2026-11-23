package app.cookbook.app.photos

import androidx.compose.runtime.Composable

/** The phone's photo pickers. [takePhoto] is null where there is no camera to use. */
class PhotoPickers(val chooseFromLibrary: () -> Unit, val takePhoto: (() -> Unit)?)

/** Remembers the photo library and camera pickers; [onPicked] receives the chosen photo's bytes (on the main thread). */
@Composable
expect fun rememberPhotoPickers(onPicked: (ByteArray) -> Unit): PhotoPickers
