package app.cookbook.app.photos

import androidx.compose.runtime.Composable

// The JVM target only runs host tests; it has no pickers.
@Composable
actual fun rememberPhotoPickers(onPicked: (ByteArray) -> Unit): PhotoPickers = PhotoPickers(chooseFromLibrary = {}, takePhoto = null)
