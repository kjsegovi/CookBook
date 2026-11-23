package app.cookbook.app.platform

import kotlinx.cinterop.BetaInteropApi
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import platform.Foundation.NSData
import platform.Foundation.NSTemporaryDirectory
import platform.Foundation.NSURL
import platform.Foundation.create
import platform.Foundation.writeToURL
import platform.UIKit.UIActivityViewController
import platform.UIKit.UIApplication
import platform.UIKit.UIMarkupTextPrintFormatter
import platform.UIKit.UIPrintInfo
import platform.UIKit.UIPrintInfoOutputType
import platform.UIKit.UIPrintInteractionController
import platform.UIKit.UIViewController
import platform.UIKit.UIWindow
import platform.UIKit.UIWindowScene
import platform.UIKit.popoverPresentationController

/** The iOS host's [PlatformActions]: the idle timer, the print sheet, the share sheet and the browser. */
class IosPlatformActions : PlatformActions {
    override fun keepScreenOn(on: Boolean) {
        UIApplication.sharedApplication.idleTimerDisabled = on
    }

    override fun printRecipe(title: String, html: String) {
        val controller = UIPrintInteractionController.sharedPrintController
        controller.printInfo = UIPrintInfo.printInfo().apply {
            jobName = title
            outputType = UIPrintInfoOutputType.UIPrintInfoOutputGeneral
        }
        controller.printFormatter = UIMarkupTextPrintFormatter(markupText = html)
        controller.presentAnimated(true, completionHandler = null)
    }

    @OptIn(ExperimentalForeignApi::class, BetaInteropApi::class)
    override fun shareFile(name: String, bytes: ByteArray, mime: String) {
        val url = NSURL.fileURLWithPath(NSTemporaryDirectory() + name.substringAfterLast('/'))
        val data = bytes.usePinned { NSData.create(bytes = it.addressOf(0), length = bytes.size.toULong()) }
        if (!data.writeToURL(url, atomically = true)) return
        val top = topViewController() ?: return
        val sheet = UIActivityViewController(activityItems = listOf(url), applicationActivities = null)
        // On iPad the sheet is a popover and needs a place to point from.
        sheet.popoverPresentationController?.sourceView = top.view
        top.presentViewController(sheet, animated = true, completion = null)
    }

    override fun openUrl(url: String) {
        val link = NSURL.URLWithString(url) ?: return
        UIApplication.sharedApplication.openURL(link, options = emptyMap<Any?, Any>(), completionHandler = null)
    }

    private fun topViewController(): UIViewController? {
        val window = UIApplication.sharedApplication.connectedScenes
            .filterIsInstance<UIWindowScene>()
            .flatMap { scene -> scene.windows.filterIsInstance<UIWindow>() }
            .firstOrNull { it.isKeyWindow() }
        var top = window?.rootViewController
        while (top?.presentedViewController != null) top = top.presentedViewController
        return top
    }
}
