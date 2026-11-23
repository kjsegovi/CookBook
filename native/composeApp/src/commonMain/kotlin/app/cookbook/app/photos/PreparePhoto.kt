package app.cookbook.app.photos

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A photo ready to add: [photo] of type [photoMime], and a small [thumbnail] for cards (null when there is none). */
class PreparedPhoto(val photo: ByteArray, val photoMime: String, val thumbnail: ByteArray?)

/** The long edge of an added photo, and of its thumbnail, as on the website (src/lib/prepare-photo.ts). */
internal const val PHOTO_EDGE = 1600
internal const val THUMBNAIL_EDGE = 480

/**
 * Shrinks a chosen photo ([bytes] of type [mime]) to [PHOTO_EDGE] px on its long edge, upright, plus a
 * [THUMBNAIL_EDGE] px thumbnail: WebP on Android (quality 84 and 76), JPEG on iOS, which has no WebP encoder. Throws
 * with a message to show when the photo can't be used. Slow: call it off the main thread.
 */
expect fun preparePhoto(bytes: ByteArray, mime: String): PreparedPhoto

/** The website's checks before preparing a photo; throws with its message. */
internal fun requirePreparable(bytes: ByteArray, mime: String) {
    if (bytes.size > 30_000_000) throw IllegalArgumentException("Choose a photo under 30 MB.")
    if (mime !in setOf("image/jpeg", "image/png", "image/webp")) throw IllegalArgumentException("Choose a JPEG, PNG, or WebP photo.")
}

/** The size that fits [width] x [height] within [maximum] on its long edge, never enlarged (the website's `fittedDimensions`). */
internal fun fittedDimensions(width: Int, height: Int, maximum: Int): Pair<Int, Int> {
    if (width <= 0 || height <= 0) throw IllegalArgumentException("This photo could not be read.")
    val scale = min(1.0, maximum.toDouble() / max(width, height))
    return max(1, (width * scale).roundToInt()) to max(1, (height * scale).roundToInt())
}

internal const val PREPARE_FAILED = "Your photo could not be prepared."

/** The photo's type from its first bytes: JPEG, PNG or WebP, else null. */
internal fun sniffImageType(bytes: ByteArray): String? = when {
    bytes.size >= 3 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte() -> "image/jpeg"
    bytes.size >= 8 && bytes[0] == 0x89.toByte() && bytes.decodeToString(1, 4) == "PNG" -> "image/png"
    bytes.size >= 12 && bytes.decodeToString(0, 4) == "RIFF" && bytes.decodeToString(8, 12) == "WEBP" -> "image/webp"
    else -> null
}

/**
 * A picked photo ready for [preparePhoto]: as it is when it is JPEG, PNG or WebP; otherwise (an iPhone's HEIC, a
 * HEIF from an Android camera) converted to an upright JPEG when the phone can read it. A photo it can't read is
 * passed on with its unknown type, and [preparePhoto] then refuses it with the website's message.
 */
fun preparable(bytes: ByteArray): Pair<ByteArray, String> {
    sniffImageType(bytes)?.let { return bytes to it }
    if (bytes.size > 30_000_000) return bytes to "image/heic"
    return convertToJpeg(bytes)?.let { it to "image/jpeg" } ?: (bytes to "image/heic")
}

/** The photo as an upright JPEG, or null when this phone can't read it. Slow: call it off the main thread. */
internal expect fun convertToJpeg(bytes: ByteArray): ByteArray?
