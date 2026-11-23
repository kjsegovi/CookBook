package app.cookbook.app

import app.cookbook.app.platform.platformHttpClient
import app.cookbook.core.Cookbook
import app.cookbook.core.api.BackendConfig
import app.cookbook.core.api.KtorCookbookApi
import app.cookbook.core.api.SessionStorage
import app.cookbook.core.api.SupabaseSession
import app.cookbook.core.store.DriverFactory
import app.cookbook.core.store.LocalStore
import app.cookbook.core.store.OutboxItem
import app.cookbook.core.store.PendingUpload
import app.cookbook.core.store.Problem
import app.cookbook.core.store.Snapshot
import app.cookbook.core.store.SqlLocalStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow

/** Which backend this build talks to; [build] is "debug" (staging), "release" (production) or "local" (synthetic). */
data class AppConfig(val backend: BackendConfig, val build: String)

/** What each platform host provides. */
interface PlatformServices {
    val driverFactory: DriverFactory
    val sessionStorage: SessionStorage
    /** Whether the device has a connection now; called from background threads, so it must be thread-safe and quick. */
    fun online(): Boolean
    /** Emits whenever the connection changes. */
    val onlineChanges: Flow<Boolean>
    /**
     * Emits when the app comes back to the foreground from the background (not on rotation or at first launch, where
     * `open()` already reads the cookbook).
     */
    val foregroundEvents: Flow<Unit>
}

/** The app's long-lived objects, created once per process by the platform host. */
class AppContainer(val config: AppConfig, val platform: PlatformServices) {
    // A SupervisorJob, as Cookbook requires: one failed background job must not stop later syncs.
    private val scope = CoroutineScope(SupervisorJob())
    private val session = SupabaseSession(config.backend, platform.sessionStorage)

    val cookbook: Cookbook = Cookbook(
        config = config.backend,
        session = session,
        // Opened on first use, which is on the cookbook's background dispatcher rather than the main thread.
        store = DeferredStore { SqlLocalStore(platform.driverFactory.create()) },
        api = KtorCookbookApi(config.backend, session, platformHttpClient()),
        scope = scope,
        online = platform::online,
    )
}

/** Opens the database the first time the cookbook touches it. */
private class DeferredStore(open: () -> LocalStore) : LocalStore {
    private val store by lazy(open)
    override fun readSnapshot(account: String) = store.readSnapshot(account)
    override fun writeSnapshot(account: String, snapshot: Snapshot) = store.writeSnapshot(account, snapshot)
    override fun writeConfirmed(account: String, snapshot: Snapshot, outbox: List<OutboxItem>) =
        store.writeConfirmed(account, snapshot, outbox)
    override fun outbox(account: String) = store.outbox(account)
    override fun replaceOutbox(account: String, items: List<OutboxItem>) = store.replaceOutbox(account, items)
    override fun problems(account: String) = store.problems(account)
    override fun replaceProblems(account: String, items: List<Problem>) = store.replaceProblems(account, items)
    override fun pendingUploads(account: String) = store.pendingUploads(account)
    override fun addPendingUpload(account: String, upload: PendingUpload) = store.addPendingUpload(account, upload)
    override fun removePendingUpload(id: String) = store.removePendingUpload(id)
    override fun clearAccount(account: String) = store.clearAccount(account)
    override fun lastAccount() = store.lastAccount()
    override fun setLastAccount(account: String?) = store.setLastAccount(account)
}
