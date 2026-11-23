package app.cookbook.android

import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import app.cookbook.app.App

class MainActivity : ComponentActivity() {
    private val localNetwork = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val container = (application as CookbookApplication).container
        val actions = AndroidPlatformActions(this)
        setContent { App(container, actions) }
        if (BuildConfig.BUILD_NAME == "local") askForLocalNetwork()
    }

    /** The local build talks to the synthetic backend on the host (10.0.2.2), which Android 17 counts as local network. */
    private fun askForLocalNetwork() {
        if (Build.VERSION.SDK_INT < 37) return
        val permission = "android.permission.ACCESS_LOCAL_NETWORK"
        if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) localNetwork.launch(permission)
    }
}
