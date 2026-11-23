package app.cookbook.app.photos

// The JVM target only runs view-model tests on the host; photos are prepared on the phones.
actual fun preparePhoto(bytes: ByteArray, mime: String): PreparedPhoto {
    requirePreparable(bytes, mime)
    throw UnsupportedOperationException(PREPARE_FAILED)
}

internal actual fun convertToJpeg(bytes: ByteArray): ByteArray? = null
