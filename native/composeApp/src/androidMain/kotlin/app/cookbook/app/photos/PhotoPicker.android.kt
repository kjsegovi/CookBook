package app.cookbook.app.photos

import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import io.github.vinceglb.filekit.PlatformFile
import io.github.vinceglb.filekit.dialogs.FileKitType
import io.github.vinceglb.filekit.dialogs.compose.rememberCameraPickerLauncher
import io.github.vinceglb.filekit.dialogs.compose.rememberFilePickerLauncher
import io.github.vinceglb.filekit.readBytes
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// FileKit's photo library picker and camera.
@Composable
actual fun rememberPhotoPickers(onPicked: (ByteArray) -> Unit): PhotoPickers {
    val scope = rememberCoroutineScope()
    val read = { file: PlatformFile? ->
        if (file != null) scope.launch { onPicked(withContext(Dispatchers.Default) { file.readBytes() }) }
    }
    val library = rememberFilePickerLauncher(type = FileKitType.Image) { read(it) }
    val camera = rememberCameraPickerLauncher { read(it) }
    return PhotoPickers(chooseFromLibrary = { library.launch() }, takePhoto = { camera.launch() })
}
