package app.cookbook.android

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.print.PrintAttributes
import android.print.PrintManager
import android.view.WindowManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import androidx.core.content.FileProvider
import app.cookbook.app.platform.PlatformActions
import java.io.File

/** The Android host's [PlatformActions], tied to [activity] (its window, print dialog and share sheet). */
class AndroidPlatformActions(private val activity: ComponentActivity) : PlatformActions {
    // Kept until printing has started: the print job reads the page from this view.
    private var printing: WebView? = null

    override fun keepScreenOn(on: Boolean) {
        if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun printRecipe(title: String, html: String) {
        val view = WebView(activity)
        printing = view
        view.webViewClient = object : WebViewClient() {
            // The page is only the recipe; it never navigates anywhere.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun onPageFinished(page: WebView, url: String?) {
                val manager = activity.getSystemService(PrintManager::class.java) ?: return
                manager.print(title, page.createPrintDocumentAdapter(title), PrintAttributes.Builder().build())
                printing = null
            }
        }
        view.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
    }

    override fun shareFile(name: String, bytes: ByteArray, mime: String) {
        val folder = File(activity.cacheDir, "shared").apply { mkdirs() }
        val file = File(folder, File(name).name).apply { writeBytes(bytes) }
        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".share", file)
        val send = Intent(Intent.ACTION_SEND)
            .setType(mime)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(Intent.createChooser(send, name))
    }

    override fun openUrl(url: String) {
        try {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        } catch (e: ActivityNotFoundException) {
            // No browser on this device: nothing to open it with.
        }
    }
}
