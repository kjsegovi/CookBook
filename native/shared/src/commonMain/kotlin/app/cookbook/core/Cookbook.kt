package app.cookbook.core

import app.cookbook.core.api.BackendConfig
import app.cookbook.core.api.CookbookApi
import app.cookbook.core.api.ReadResult
import app.cookbook.core.api.Session
import app.cookbook.core.commands.jsIsoString
import app.cookbook.core.domain.DomainError
import app.cookbook.core.domain.Ids
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.domain.parseHttpUrl
import app.cookbook.core.json.CookbookJson
import app.cookbook.core.store.LocalStore
import app.cookbook.core.store.Snapshot
import app.cookbook.core.sync.CommandSender
import app.cookbook.core.sync.SnapshotReader
import app.cookbook.core.sync.SyncEngine
import app.cookbook.core.sync.SyncFailure
import app.cookbook.core.sync.SyncStatus
import app.cookbook.core.sync.applyStatePatch
import app.cookbook.core.sync.asSyncFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.add
import kotlin.time.Clock

private const val SIGN_IN = "Please sign in to open your cookbook."
private const val NOT_OPEN = "Open your cookbook first."
private const val UNREADABLE = "The cookbook response could not be read. Please try again."
// Copied from the website (src/app.tsx).
/** The [lastError] shown when a read fails because the device is offline. */
const val OFFLINE = "You’re offline."
// Copied from the website (src/components/kitchen.tsx, importUrl).
private const val OFFLINE_IMPORT =
    "Saved while offline. When you’re back online, use Import a link with this address to bring in the recipe."
private const val OUTBOX_UNREADABLE = "Some unsynced changes on this device could not be read."
private val FLAGS = setOf("shopping.toggle", "recipe.favorite")

/**
 * The one object the app screens use: the signed-in cookbook, saved on this device and synced in the background.
 * Port of the website's flows in src/lib/api.ts, src/app.tsx and src/components/kitchen.tsx.
 *
 * Threading: all of the cookbook's work (the sync engine, JSON and the local database) runs one task at a time on
 * [dispatcher], a confined background dispatcher, never on the UI thread. Every public method may be called from any
 * thread: suspend functions switch to [dispatcher] themselves, and the others ([connectivityChanged], [dismiss],
 * [pause]) hand their work to it and return at once. Screens collect the StateFlows from wherever they like (the main
 * thread in the apps). [scope] only bounds the cookbook's lifetime (cancel it to stop all background work); its own
 * dispatcher is not used. Tests pass their test dispatcher as [dispatcher].
 *
 * [scope] must use a `SupervisorJob` (for example `CoroutineScope(SupervisorJob())`): background work such as a retry
 * timer runs as its children, and with a plain Job one unexpected failure would cancel the scope and stop every later
 * sync. [online] may be called on any thread (the confined dispatcher's pool, not the main thread), so it must be
 * thread-safe and quick, such as reading a value kept by a connectivity callback.
 */
class Cookbook(
    val config: BackendConfig,
    private val session: Session,
    private val store: LocalStore,
    private val api: CookbookApi,
    scope: CoroutineScope,
    private val online: () -> Boolean,
    private val now: () -> Long = { Clock.System.now().toEpochMilliseconds() },
    private val dispatcher: CoroutineDispatcher = Dispatchers.Default.limitedParallelism(1),
) {
    /** Where the engine and every state change run: [scope]'s lifetime on the confined [dispatcher]. */
    private val scope = CoroutineScope(scope.coroutineContext + dispatcher)

    private var engine: SyncEngine? = null
    private var watchers: Job? = null
    // The last read failed for lack of a connection; the engine only notices that while sending.
    private var unreachable = false

    private val _account = MutableStateFlow<String?>(null)
    private val _view = MutableStateFlow<Snapshot?>(null)
    private val _status = MutableStateFlow(currentStatus())
    private val _needsSignIn = MutableStateFlow(false)

    /** The account whose cookbook is open (the last signed-in one when opened offline). */
    val account: StateFlow<String?> = _account.asStateFlow()
    /** What you see: the last confirmed cookbook with unsent changes applied; null until [open] finds one. */
    val view: StateFlow<Snapshot?> = _view.asStateFlow()
    val status: StateFlow<SyncStatus> = _status.asStateFlow()
    /** The saved sign-in is missing or the server refused it (401). Unsent changes are kept; sign in to send them. */
    val needsSignIn: StateFlow<Boolean> = _needsSignIn.asStateFlow()
    private val _lastError = MutableStateFlow<String?>(null)
    /** The latest failed read (refresh, open, import) shown beside the cookbook; null after the next successful read. */
    val lastError: StateFlow<String?> = _lastError.asStateFlow()

    private fun currentStatus(): SyncStatus {
        val engineStatus = engine?.status?.value ?: SyncStatus(0, emptyList(), !online(), false)
        return if (unreachable && !engineStatus.offline) engineStatus.copy(offline = true) else engineStatus
    }

    /** Copies the engine's state into the public flows; called after every operation and on each engine update. */
    private fun sync() {
        _view.value = engine?.view?.value
        _status.value = currentStatus()
    }

    private fun failed(e: SyncFailure) {
        _lastError.value = e.message
        if (e.status == 0) unreachable = true
        if (e.status == 401) _needsSignIn.value = true
        sync()
    }

    // The saved outbox couldn't be read this session; shown until the account changes.
    private var outboxWarning: String? = null

    private fun reachedServer() {
        unreachable = false
        _lastError.value = outboxWarning
        _needsSignIn.value = false
    }

    // --- opening ---

    private suspend fun signedInUser(): String? {
        val token = try { session.accessToken() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
        if (token == null) return null
        // The session may publish its user a moment after the token is available.
        return session.userId.value ?: withTimeoutOrNull(5_000) { session.userId.first { it != null } }
    }

    /**
     * Opens the cookbook of the signed-in account, or of the last signed-in account when the sign-in can't be checked
     * (offline). A saved copy opens without the network, then a refresh is tried; any refresh failure is
     * shown through [status], [needsSignIn] and [lastError]. With no saved copy the cookbook is read from the server, and a failure
     * is thrown ([SyncFailure]) with [view] left null.
     */
    suspend fun open(): Unit = withContext(dispatcher) {
        val user = signedInUser()
        if (user == null) _needsSignIn.value = true
        val account = user ?: store.lastAccount() ?: run { sync(); throw SyncFailure(SIGN_IN, 401) }
        if (user != null) store.setLastAccount(user)
        if (engine == null || _account.value != account) {
            stop()
            // The previous account's household must never be sent for this one.
            if (_account.value != account) api.reset()
            _account.value = account
            // A saved copy that can't be read (damaged, or from a newer version) is read again; the outbox is kept.
            val saved = try { store.readSnapshot(account) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            if (saved == null) {
                val snapshot = try { full() } catch (e: SyncFailure) { failed(e); throw e }
                store.writeSnapshot(account, snapshot)
                start(account, snapshot)
                reachedServer()
                sync()
                return@withContext
            }
            start(account, saved)
        }
        // A saved copy is showing: a failed refresh is reported through status, needsSignIn and lastError.
        try { refresh() } catch (e: SyncFailure) { }
    }

    private fun start(account: String, snapshot: Snapshot) {
        var created: SyncEngine? = null
        val engine = SyncEngine(
            initial = snapshot, account = account, store = store,
            sender = CommandSender { type, payload, id, revision -> send(created!!, type, payload, id, revision) },
            reader = SnapshotReader { read(created!!) },
            online = online, scope = scope, now = now,
        )
        created = engine
        this.engine = engine
        // Its stored rows are kept (the engine never writes them this session); opened with an empty queue.
        outboxWarning = if (engine.outboxUnreadable) OUTBOX_UNREADABLE else null
        if (outboxWarning != null) _lastError.value = outboxWarning
        watchers = scope.launch {
            launch { engine.view.collect { sync() } }
            launch { engine.status.collect { sync() } }
        }
        sync()
    }

    private fun stop() {
        engine?.close()
        watchers?.cancel()
        engine = null
        watchers = null
        sync()
    }

    // --- server mapping ---

    /**
     * A server call. A refused sign-in (401) is refreshed once and the call repeated (commands carry their operation
     * id, so a repeat is safe); only a second refusal asks to sign in again. Data this version can't decode is a 426.
     */
    private suspend fun <T> call(block: suspend () -> T): T {
        try {
            return decoded(block)
        } catch (e: SyncFailure) {
            if (e.status != 401) throw e
            val token = try {
                session.refreshAccessToken()
            } catch (c: CancellationException) {
                throw c
            } catch (x: Exception) {
                // The refresh itself couldn't reach the server: try again later rather than asking to sign in.
                throw SyncFailure(OFFLINE, 0)
            }
            if (token == null) { _needsSignIn.value = true; throw e }
        }
        try {
            return decoded(block)
        } catch (e: SyncFailure) {
            if (e.status == 401) _needsSignIn.value = true
            throw e
        }
    }

    private suspend fun <T> decoded(block: suspend () -> T): T = try {
        block()
    } catch (e: IllegalArgumentException) {
        // SerializationException is an IllegalArgumentException: a cookbook from a newer version of the server.
        throw asSyncFailure(e)
    }

    private suspend fun full(): Snapshot =
        (call { api.read(null) } as? ReadResult.Full)?.snapshot ?: throw SyncFailure(UNREADABLE, 502)

    /** A server answer on top of [base]: a delta applies only to the revision it was made from. */
    private suspend fun resolve(base: Snapshot, result: ReadResult): Snapshot = when (result) {
        is ReadResult.Full -> result.snapshot
        is ReadResult.Changes ->
            if (result.baseRevision == base.revision && result.householdId == base.householdId) {
                // Any delta that can't be applied (incomplete, or rows this version can't read) means a full read.
                try {
                    Snapshot(result.householdId, result.revision, applyStatePatch(base.state, result.patch))
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    full()
                }
            } else full()
        is ReadResult.Unchanged ->
            if (result.revision == base.revision && result.householdId == base.householdId) base else full()
    }

    private suspend fun send(engine: SyncEngine, type: String, payload: JsonElement, id: String, revision: Long): Snapshot {
        val base = engine.confirmedSnapshot
        val result = call {
            if (type in FLAGS) {
                // Checkmarks and hearts take the database fast path, as on the website.
                val o = payload as? JsonObject ?: JsonObject(emptyMap())
                fun text(key: String) = (o[key] as? JsonPrimitive)?.contentOrNull
                val checked = (o[if (type == "shopping.toggle") "checked" else "favorite"] as? JsonPrimitive)?.booleanOrNull ?: false
                api.setFlag(type, text("id") ?: "", checked, id, revision, text("expectedUpdatedAt"))
            } else api.command(type, payload, id, revision, base.householdId)
        }
        return resolve(base, result)
    }

    private suspend fun read(engine: SyncEngine): Snapshot {
        val base = engine.confirmedSnapshot
        return resolve(base, call { api.read(base.revision) })
    }

    // --- using the cookbook ---

    /**
     * Applies the change here at once and queues it for the server. An invalid change fails with its [DomainError]
     * (any other unexpected error is returned the same way). Returns once the change is shown in [view].
     */
    suspend fun save(type: String, payload: JsonElement): Result<Unit> = withContext(dispatcher) {
        val engine = engine ?: return@withContext Result.failure(DomainError(NOT_OPEN, 409))
        try {
            engine.enqueue(type, payload)
            sync()
            Result.success(Unit)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    /** Gets the latest cookbook from the server; throws [SyncFailure] when it can't. */
    suspend fun refresh(): Unit = withContext(dispatcher) {
        val engine = engine ?: return@withContext open()
        try { engine.refresh() } catch (e: SyncFailure) { failed(e); throw e }
        reachedServer()
        sync()
    }

    /** Waits for unsent changes; false while any remain (offline or signed out). Rejected changes become problems. */
    suspend fun flush(): Boolean = withContext(dispatcher) {
        val engine = engine ?: return@withContext true
        val done = engine.flush()
        if (done) unreachable = false
        sync()
        done
    }

    /** Call when the device's connection changes (from any thread): sends waiting changes and updates [status]. */
    fun connectivityChanged() {
        scope.launch {
            if (online()) unreachable = false
            sync()
            val engine = engine ?: return@launch
            engine.drain()
            sync()
        }
    }

    /** Discards a rejected change. */
    fun dismiss(problemId: String) {
        scope.launch { engine?.dismiss(problemId); sync() }
    }

    /**
     * Keep mine: resends a rejected change with [payload] against the latest version, as the same kind of change
     * unless [type] says otherwise (a recipe copy is a new `recipe.save`). Returns the new change's id, or
     * the failure (a [DomainError] when the change is invalid).
     */
    suspend fun retry(problemId: String, payload: JsonElement, type: String? = null): Result<String?> = withContext(dispatcher) {
        try {
            Result.success(engine?.retry(problemId, payload, type)).also { sync() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    /** Stops retry timers while no screen shows the cookbook. */
    fun pause() {
        scope.launch { engine?.pause() }
    }

    /**
     * Imports a recipe link as a draft and returns the draft's id. Offline, the link is kept as a draft holding only
     * its address, to import again later, as on the website.
     */
    suspend fun importLink(url: String): String = withContext(dispatcher) {
        val engine = engine ?: throw DomainError(NOT_OPEN, 409)
        if (!online()) return@withContext offlineDraft(url)
        engine.flush()
        val (snapshot, draftId) = try {
            call { api.importLink(url, Ids.uuid(), engine.confirmedSnapshot.householdId) }
        } catch (e: SyncFailure) {
            failed(e)
            if (e.status == 0) return@withContext offlineDraft(url)
            throw e
        }
        engine.accept(snapshot)
        reachedServer()
        sync()
        draftId
    }

    private suspend fun offlineDraft(url: String): String {
        val id = Ids.uuid()
        val host = parseHttpUrl(url)?.substringAfter("://")?.substringBefore('/')
            ?.let { if (it.startsWith("[")) it.substringBefore(']') + "]" else it.substringBefore(':') }
            ?.removePrefix("www.") ?: ""
        val recipe = blankRecipe(Ids.uuid(), jsIsoString(now())).copy(sourceUrl = url, title = host)
        val payload = buildJsonObject {
            put("id", id)
            put("recipe", CookbookJson.encodeToJsonElement(Recipe.serializer(), recipe))
            put("text", url)
            putJsonArray("warnings") { add(OFFLINE_IMPORT) }
        }
        save("draft.save", payload).getOrThrow()
        return id
    }

    // --- account ---

    /**
     * Signs in, then opens that account's cookbook and sends any changes waiting from before. A refused sign-in throws
     * [app.cookbook.core.api.SignInFailure]; a cookbook that then can't be read throws [SyncFailure].
     */
    suspend fun signIn(email: String, password: String): Unit = withContext(dispatcher) {
        session.signIn(email, password)
        _needsSignIn.value = false
        open()
    }

    /**
     * Emails a password reset link that returns to the website's recovery page, as the website's
     * `resetPasswordForEmail(email, { redirectTo: publicAppUrl() + '?auth=recovery' })`.
     */
    suspend fun sendPasswordReset(email: String): Unit = withContext(dispatcher) {
        session.sendPasswordReset(email, config.publicAppUrl + "?auth=recovery")
    }

    /**
     * Signs out and forgets this device's copy of the cookbook. Returns false, doing nothing, while changes are unsent
     * unless [force] is set (the screen first warns that they will be lost).
     */
    suspend fun signOut(force: Boolean = false): Boolean = withContext(dispatcher) {
        if (status.value.pending > 0 && !force) return@withContext false
        val account = _account.value
        stop()
        outboxWarning = null
        api.reset()
        try { session.signOut() } catch (e: CancellationException) { throw e } catch (e: Exception) { /* forgotten locally regardless */ }
        account?.let { store.clearAccount(it) }
        store.setLastAccount(null)
        _account.value = null
        unreachable = false
        _needsSignIn.value = false
        _lastError.value = null
        sync()
        true
    }
}
