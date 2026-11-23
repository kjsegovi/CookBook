package app.cookbook.app

import androidx.compose.ui.window.ComposeUIViewController
import app.cookbook.core.api.BackendConfig
import app.cookbook.core.api.KeychainSessionStorage
import app.cookbook.core.api.SessionStorage
import app.cookbook.core.store.DriverFactory
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import platform.Network.nw_path_get_status
import platform.Network.nw_path_monitor_create
import platform.Network.nw_path_monitor_set_queue
import platform.Network.nw_path_monitor_set_update_handler
import platform.Network.nw_path_monitor_start
import platform.Network.nw_path_status_satisfied
import platform.UIKit.UIViewController
import platform.darwin.DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL
import platform.darwin.dispatch_queue_create
import kotlin.concurrent.Volatile

/** The iOS host's services: SQLite file `cookbook.db`, the Keychain, and NWPathMonitor for connectivity. */
class IosPlatformServices : PlatformServices {
    override val driverFactory = DriverFactory()
    override val sessionStorage: SessionStorage = KeychainSessionStorage()

    @Volatile private var connected = true
    private val changes = MutableStateFlow(true)
    override val onlineChanges: Flow<Boolean> = changes.asStateFlow()
    override fun online(): Boolean = connected

    private val monitor = nw_path_monitor_create().also { monitor ->
        nw_path_monitor_set_update_handler(monitor) { path ->
            val now = nw_path_get_status(path) == nw_path_status_satisfied
            connected = now
            changes.value = now
        }
        nw_path_monitor_set_queue(monitor, dispatch_queue_create("app.cookbook.connectivity", DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL))
        nw_path_monitor_start(monitor)
    }
}

/** Builds the container from the values the Xcode configuration puts in Info.plist. */
fun makeAppContainer(supabaseUrl: String, publishableKey: String, publicAppUrl: String, build: String): AppContainer =
    AppContainer(AppConfig(BackendConfig(supabaseUrl, publishableKey, publicAppUrl), build), IosPlatformServices())

fun MainViewController(container: AppContainer): UIViewController = ComposeUIViewController { App(container) }
