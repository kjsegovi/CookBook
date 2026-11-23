package app.cookbook.app.platform

import androidx.compose.runtime.staticCompositionLocalOf

/**
 * What the screens ask of the phone itself. Each host app provides one through [LocalPlatformActions]: the Android
 * one belongs to its activity (the window flag, the print dialog and the share sheet need it), the iOS one to the
 * app's window. Call from the main thread.
 */
interface PlatformActions {
    /** Keeps the screen from dimming and locking while [on] (the cooking view). */
    fun keepScreenOn(on: Boolean)

    /** Opens the system print dialog for the page [html], named [title]. */
    fun printRecipe(title: String, html: String)

    /** Offers the file [name] ([bytes] of type [mime]) through the system share sheet. */
    fun shareFile(name: String, bytes: ByteArray, mime: String)

    /** Opens [url] in the browser. */
    fun openUrl(url: String)
}

/** Does nothing: for tests and previews that don't provide their own. */
object NoPlatformActions : PlatformActions {
    override fun keepScreenOn(on: Boolean) {}
    override fun printRecipe(title: String, html: String) {}
    override fun shareFile(name: String, bytes: ByteArray, mime: String) {}
    override fun openUrl(url: String) {}
}

val LocalPlatformActions = staticCompositionLocalOf<PlatformActions> { NoPlatformActions }
