package app.cookbook.android

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import app.cookbook.app.PlatformServices
import app.cookbook.core.api.SessionStorage
import app.cookbook.core.api.SharedPreferencesSessionStorage
import app.cookbook.core.photos.PhotoFiles
import app.cookbook.core.photos.androidPhotoFiles
import app.cookbook.core.store.DriverFactory
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** SQLite, the saved sign-in, photo files and connectivity (a ConnectivityManager default-network callback). */
class AndroidPlatformServices(context: Context) : PlatformServices {
    override val driverFactory = DriverFactory(context.applicationContext)
    override val sessionStorage: SessionStorage = SharedPreferencesSessionStorage(context.applicationContext)
    override val photoFiles: PhotoFiles = androidPhotoFiles(context)

    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val changes = MutableStateFlow(currentlyOnline())
    override val onlineChanges: Flow<Boolean> = changes.asStateFlow()
    // A StateFlow is thread-safe, so this may be read from the cookbook's background threads.
    override fun online(): Boolean = changes.value

    private val foreground = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    // The process lifecycle starts when the first activity starts and does not stop for a rotation, so this is a real
    // return to the app (the first launch is also reported; nothing is open then, so it does nothing).
    override val foregroundEvents: Flow<Unit> = foreground

    init {
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) { foreground.tryEmit(Unit) }
        })
        connectivity.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                changes.value = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            }
            override fun onLost(network: Network) {
                changes.value = false
            }
        })
    }

    private fun currentlyOnline(): Boolean {
        val capabilities = connectivity.getNetworkCapabilities(connectivity.activeNetwork) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }
}
