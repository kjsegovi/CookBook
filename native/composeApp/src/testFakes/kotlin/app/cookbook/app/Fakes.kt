package app.cookbook.app

import app.cookbook.core.OFFLINE
import app.cookbook.core.api.BackendConfig
import app.cookbook.core.api.CookbookApi
import app.cookbook.core.api.INVALID_CREDENTIALS
import app.cookbook.core.api.ReadResult
import app.cookbook.core.api.Session
import app.cookbook.core.api.SignInFailure
import app.cookbook.core.commands.applyCommand
import app.cookbook.core.domain.initialState
import app.cookbook.core.photos.PhotoFiles
import app.cookbook.core.store.LocalStore
import app.cookbook.core.store.OutboxItem
import app.cookbook.core.store.PendingUpload
import app.cookbook.core.store.Problem
import app.cookbook.core.store.Snapshot
import app.cookbook.core.sync.SyncFailure
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

// Minimal fakes for composeApp tests; the shared module's test fakes are not visible here. This directory is a source
// directory of both the host tests (commonTest) and the emulator tests (androidDeviceTest).

internal val TEST_CONFIG = BackendConfig("https://backend.example.test", "publishable", "https://kitchen.example.test/")

internal const val PASSWORD = "right-password"

internal class FakeSession(signedIn: Boolean = false) : Session {
    private var token: String? = if (signedIn) "token" else null
    private val user = MutableStateFlow(if (signedIn) "user" else null)
    val resets = mutableListOf<Pair<String, String>>()
    override val userId: StateFlow<String?> = user
    override suspend fun accessToken() = token
    override suspend fun signIn(email: String, password: String) {
        if (password != PASSWORD) throw SignInFailure(INVALID_CREDENTIALS)
        token = "token"; user.value = "user"
    }
    override suspend fun signOut() { token = null; user.value = null }
    override suspend fun sendPasswordReset(email: String, redirectTo: String) { resets += email to redirectTo }
}

/** Reads answer with [snapshot]; commands are recorded in [commands] and accepted; nothing else is used by these tests. */
internal class FakeApi(var snapshot: Snapshot = Snapshot("household", 1, initialState())) : CookbookApi {
    /** How many times the cookbook was read. */
    var reads = 0
    /** Every call fails as it does with no connection. */
    var offline = false
    private fun checkOnline() { if (offline) throw SyncFailure(OFFLINE, 0) }
    override suspend fun read(knownRevision: Long?): ReadResult {
        reads++
        checkOnline()
        return if (knownRevision == snapshot.revision) ReadResult.Unchanged(snapshot.revision, snapshot.householdId) else ReadResult.Full(snapshot)
    }
    val commands = mutableListOf<Pair<String, JsonElement>>()
    /** When set, the server applies each command at this time (as the real server stamps its own `updatedAt`). */
    var serverClock: String? = null
    /** Uploads and commands in the order they reached the server. */
    val calls = mutableListOf<String>()
    override suspend fun command(type: String, payload: JsonElement, id: String, revision: Long, household: String): ReadResult {
        checkOnline()
        commands += type to payload
        calls += "command:$type"
        val clock = serverClock
        snapshot = snapshot.copy(
            revision = snapshot.revision + 1,
            state = if (clock != null) applyCommand(snapshot.state, type, payload, id, clock) else snapshot.state,
        )
        return ReadResult.Full(snapshot)
    }
    override suspend fun setFlag(
        type: String, recordId: String, checked: Boolean, operationId: String, revision: Long, expectedUpdatedAt: String?,
    ) = error("unused")
    /** Answers [importLink]: the cookbook with the new draft, and the draft's id. */
    var importer: (suspend (url: String, id: String, household: String) -> Pair<Snapshot, String>)? = null
    override suspend fun importLink(url: String, id: String, household: String): Pair<Snapshot, String> {
        checkOnline()
        return (importer ?: error("unused"))(url, id, household)
    }
    /** Each photoUrls request: (references, variant). */
    val photoUrlRequests = mutableListOf<Pair<List<String>, String>>()
    /** Answers photoUrls for one reference and variant: (url, fallback), or null when there is no such photo. */
    var signedUrl: (reference: String, variant: String) -> Pair<String, String?>? = { reference, variant -> "https://signed.example.test/$variant/$reference" to null }
    override suspend fun photoUrls(references: List<String>, variant: String): Map<String, Pair<String, String?>> {
        checkOnline()
        photoUrlRequests += references to variant
        return references.mapNotNull { reference -> signedUrl(reference, variant)?.let { reference to it } }.toMap()
    }
    override suspend fun uploadPhoto(id: String, photo: ByteArray, photoType: String, thumbnail: ByteArray?): String {
        checkOnline()
        calls += "upload:$id"
        return "photo:${snapshot.householdId}/$id." + (if (photoType == "image/jpeg") "jpg" else if (photoType == "image/png") "png" else "webp")
    }
    override suspend fun export() = error("unused")
    override suspend fun restore(backup: JsonObject) = error("unused")
    override suspend fun remindersBegin(list: String, returnUrl: String) = error("unused")
    override suspend fun remindersStatus(syncId: String) = error("unused")
}

internal class MemoryStore : LocalStore {
    private val snapshots = mutableMapOf<String, Snapshot>()
    private val outboxes = mutableMapOf<String, List<OutboxItem>>()
    private val problemLists = mutableMapOf<String, List<Problem>>()
    private var last: String? = null

    override fun readSnapshot(account: String) = snapshots[account]
    override fun writeSnapshot(account: String, snapshot: Snapshot) { snapshots[account] = snapshot }
    override fun writeConfirmed(account: String, snapshot: Snapshot, outbox: List<OutboxItem>) {
        snapshots[account] = snapshot; outboxes[account] = outbox
    }
    override fun outbox(account: String) = outboxes[account] ?: emptyList()
    override fun replaceOutbox(account: String, items: List<OutboxItem>) { outboxes[account] = items }
    override fun problems(account: String) = problemLists[account] ?: emptyList()
    override fun replaceProblems(account: String, items: List<Problem>) { problemLists[account] = items }
    private val uploads = mutableMapOf<String, List<PendingUpload>>()
    override fun pendingUploads(account: String) = uploads[account] ?: emptyList()
    override fun addPendingUpload(account: String, upload: PendingUpload) { uploads[account] = pendingUploads(account) + upload }
    override fun removePendingUpload(id: String) { uploads.keys.toList().forEach { uploads[it] = uploads.getValue(it).filter { u -> u.id != id } } }
    override fun clearAccount(account: String) {
        snapshots.remove(account); outboxes.remove(account); problemLists.remove(account); uploads.remove(account)
    }
    override fun lastAccount() = last
    override fun setLastAccount(account: String?) { last = account }
}

/** Photo files kept in memory; paths are the names, as on the device. */
internal class MemoryPhotoFiles : PhotoFiles {
    val files = mutableMapOf<String, ByteArray>()
    override suspend fun write(name: String, bytes: ByteArray): String { files[name] = bytes.copyOf(); return name }
    override suspend fun read(path: String): ByteArray? = files[path]?.copyOf()
    override suspend fun delete(path: String) { files.remove(path) }
    override suspend fun clear(prefix: String) { files.keys.removeAll { it.startsWith(prefix) } }
}
