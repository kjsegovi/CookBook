package app.cookbook.app.photos

import kotlinx.cinterop.BetaInteropApi
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.useContents
import kotlinx.cinterop.usePinned
import platform.CoreGraphics.CGRectMake
import platform.CoreGraphics.CGSizeMake
import platform.Foundation.NSData
import platform.Foundation.create
import platform.UIKit.UIGraphicsImageRenderer
import platform.UIKit.UIGraphicsImageRendererFormat
import platform.UIKit.UIImage
import platform.UIKit.UIColor
import platform.UIKit.UIImageJPEGRepresentation
import platform.UIKit.UIRectFill
import platform.posix.memcpy

// iOS has no WebP encoder, so photos are JPEG, as the website's fallback upload.
actual fun preparePhoto(bytes: ByteArray, mime: String): PreparedPhoto {
    requirePreparable(bytes, mime)
    val image = UIImage.imageWithData(bytes.toNSData()) ?: throw IllegalArgumentException("This photo could not be read.")
    return PreparedPhoto(encode(image, PHOTO_EDGE, 0.84), "image/jpeg", encode(image, THUMBNAIL_EDGE, 0.76))
}

/** Drawn upright (UIImage applies the EXIF orientation) at the fitted size, one pixel per point. */
@OptIn(ExperimentalForeignApi::class)
private fun encode(image: UIImage, edge: Int, quality: Double): ByteArray {
    val (pointWidth, pointHeight) = image.size.useContents { width to height }
    val (width, height) = fittedDimensions((pointWidth * image.scale).toInt(), (pointHeight * image.scale).toInt(), edge)
    val format = UIGraphicsImageRendererFormat.preferredFormat().apply { scale = 1.0 }
    val renderer = UIGraphicsImageRenderer(size = CGSizeMake(width.toDouble(), height.toDouble()), format = format)
    val drawn = renderer.imageWithActions { _ ->
        val bounds = CGRectMake(0.0, 0.0, width.toDouble(), height.toDouble())
        // JPEG has no transparency: a transparent PNG goes on white rather than black.
        UIColor.whiteColor.setFill()
        UIRectFill(bounds)
        image.drawInRect(bounds)
    }
    val data = UIImageJPEGRepresentation(drawn, quality) ?: throw IllegalStateException(PREPARE_FAILED)
    return data.toByteArray()
}

@OptIn(ExperimentalForeignApi::class, BetaInteropApi::class)
private fun ByteArray.toNSData(): NSData = usePinned { NSData.create(bytes = it.addressOf(0), length = size.toULong()) }

@OptIn(ExperimentalForeignApi::class)
private fun NSData.toByteArray(): ByteArray {
    val result = ByteArray(length.toInt())
    if (result.isNotEmpty()) result.usePinned { memcpy(it.addressOf(0), bytes, length) }
    return result
}

// A HEIC photo from the iPhone's library or camera becomes a JPEG; UIImage keeps its orientation.
internal actual fun convertToJpeg(bytes: ByteArray): ByteArray? {
    val image = UIImage.imageWithData(bytes.toNSData()) ?: return null
    return UIImageJPEGRepresentation(image, 0.92)?.toByteArray()
}
