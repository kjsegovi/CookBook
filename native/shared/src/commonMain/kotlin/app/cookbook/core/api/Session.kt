package app.cookbook.core.api

import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.providers.builtin.Email
import io.github.jan.supabase.auth.exception.AuthErrorCode
import io.github.jan.supabase.auth.exception.AuthRestException
import io.github.jan.supabase.auth.exception.NoSessionFoundException
import io.github.jan.supabase.auth.user.UserSession
import io.github.jan.supabase.auth.SessionManager
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.exceptions.HttpRequestException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.github.jan.supabase.exceptions.RestException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlin.time.Clock
import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant

interface Session {
    /** The saved sign-in's access token, refreshed first when it has expired or is about to; null when signed out. */
    suspend fun accessToken(): String?
    /**
     * Refreshes the sign-in now (after the server refused the token) and returns the new token; null when there is no
     * saved sign-in or the server refused the refresh. Throws when the server can't be reached.
     */
    suspend fun refreshAccessToken(): String? = null
    val userId: StateFlow<String?>
    /** Throws [SignInFailure] with the text to show when the server refuses the sign-in or can't be reached. */
    suspend fun signIn(email: String, password: String)
    suspend fun signOut()
    /** Emails a reset link that opens [redirectTo]. */
    suspend fun sendPasswordReset(email: String, redirectTo: String)
}

/** Copied from the website (src/app.tsx, Login). */
const val INVALID_CREDENTIALS = "That email and password didn’t match. Please try again."

/** A refused or failed sign-in; [message] is the text the sign-in screen shows. */
class SignInFailure(message: String) : Exception(message)

// Copied from the website (src/app.tsx).
private const val OFFLINE_SIGN_IN = "You’re offline."

/** Tokens this close to expiry are refreshed before use, as the website's getSession() does. */
private val EXPIRY_MARGIN = 60.seconds

/**
 * The token to send: refreshed first when it expires within a minute. A refresh that fails (offline) keeps the saved
 * token; the server then decides, and a 401 is refreshed once more before asking to sign in.
 */
internal suspend fun freshAccessToken(expiresAt: Instant?, now: Instant, refresh: suspend () -> Unit, current: () -> String?): String? {
    if (expiresAt == null) return current()
    if (expiresAt - now < EXPIRY_MARGIN) {
        try { refresh() } catch (e: CancellationException) { throw e } catch (e: Exception) { /* use the saved token */ }
    }
    return current()
}

/** A tiny persistent string slot for the saved sign-in. Android: SharedPreferences, iOS: Keychain, tests: memory. */
interface SessionStorage {
    suspend fun load(): String?
    suspend fun save(value: String)
    suspend fun clear()
}

class InMemorySessionStorage : SessionStorage {
    private var value: String? = null
    override suspend fun load() = value
    override suspend fun save(value: String) { this.value = value }
    override suspend fun clear() { value = null }
}

private class StorageSessionManager(private val storage: SessionStorage) : SessionManager {
    override suspend fun saveSession(session: UserSession) = storage.save(Json.encodeToString(UserSession.serializer(), session))
    override suspend fun loadSession(): UserSession =
        storage.load()?.let { runCatching { Json.decodeFromString(UserSession.serializer(), it) }.getOrNull() }
            ?: throw NoSessionFoundException()
    override suspend fun deleteSession() = storage.clear()
}

/** Supabase Auth; the library keeps the token fresh and saves it through [storage]. */
class SupabaseSession(config: BackendConfig, storage: SessionStorage) : Session {
    private val client = createSupabaseClient(config.supabaseUrl, config.publishableKey) {
        install(Auth) { sessionManager = StorageSessionManager(storage) }
    }
    private val auth get() = client.auth
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val user = MutableStateFlow<String?>(null)
    override val userId: StateFlow<String?> = user.asStateFlow()

    init {
        scope.launch { auth.sessionStatus.collect { user.value = auth.currentUserOrNull()?.id } }
    }

    override suspend fun accessToken(): String? {
        auth.awaitInitialization()
        // After the app was suspended past the token's lifetime the library may not have refreshed it yet.
        return freshAccessToken(auth.currentSessionOrNull()?.expiresAt, Clock.System.now(), { auth.refreshCurrentSession() }) {
            auth.currentAccessTokenOrNull()
        }
    }

    override suspend fun refreshAccessToken(): String? {
        auth.awaitInitialization()
        if (auth.currentSessionOrNull() == null) return null
        try {
            auth.refreshCurrentSession()
        } catch (e: RestException) {
            // The server refused the refresh token: the saved sign-in is no longer valid.
            return null
        }
        return auth.currentAccessTokenOrNull()
    }

    override suspend fun signIn(email: String, password: String) {
        try {
            auth.signInWith(Email) { this.email = email; this.password = password }
        } catch (e: AuthRestException) {
            // As the website: its own text for a wrong password, otherwise the server's message.
            val wrong = e.errorCode == AuthErrorCode.InvalidCredentials || e.error == "invalid_credentials"
            throw SignInFailure(if (wrong) INVALID_CREDENTIALS else e.errorDescription.ifBlank { e.error })
        } catch (e: HttpRequestException) {
            throw SignInFailure(OFFLINE_SIGN_IN)
        } catch (e: HttpRequestTimeoutException) {
            throw SignInFailure(OFFLINE_SIGN_IN)
        }
        user.value = auth.currentUserOrNull()?.id
    }

    override suspend fun signOut() {
        // Offline the server can't be told; the saved sign-in is still forgotten on this device.
        try { auth.signOut() } catch (e: CancellationException) { throw e } catch (e: Exception) { auth.clearSession() }
        user.value = null
    }

    override suspend fun sendPasswordReset(email: String, redirectTo: String) = auth.resetPasswordForEmail(email, redirectTo)
}
