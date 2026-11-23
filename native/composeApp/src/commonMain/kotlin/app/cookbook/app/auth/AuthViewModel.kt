package app.cookbook.app.auth

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.core.Cookbook
import app.cookbook.core.api.SignInFailure
import app.cookbook.core.sync.SyncFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

sealed interface AuthState {
    /** Opening the saved cookbook or checking the saved sign-in. */
    data object Loading : AuthState
    /** Show the sign-in screen, with [error] when the last attempt failed. */
    data class SignedOut(val error: String?) : AuthState
    /** The cookbook is open ([Cookbook.view] is set). */
    data object Ready : AuthState
}

// Copied from the website (src/app.tsx, Login).
private const val FAILED = "We couldn’t complete that request. Please try again."
private const val RESET_SENT = "If an account exists for that email, a password reset link is on its way."

/** The sign-in flow of the website's `App` and `Login` (src/app.tsx). */
class AuthViewModel(private val cookbook: Cookbook) : ViewModel() {
    private val _state = MutableStateFlow<AuthState>(AuthState.Loading)
    val state: StateFlow<AuthState> = _state.asStateFlow()

    private val _busy = MutableStateFlow(false)
    /** A sign-in or reset request is running ("One moment…"). */
    val busy: StateFlow<Boolean> = _busy.asStateFlow()

    private val _notice = MutableStateFlow<String?>(null)
    /** The reset link was requested. */
    val notice: StateFlow<String?> = _notice.asStateFlow()

    init {
        viewModelScope.launch {
            val error = try {
                cookbook.open()
                null
            } catch (e: CancellationException) {
                throw e
            } catch (e: SyncFailure) {
                // 401: nothing saved and no sign-in, so the plain sign-in screen.
                if (e.status == 401) null else e.message
            } catch (e: Exception) {
                FAILED
            }
            _state.value = if (cookbook.view.value != null) AuthState.Ready else AuthState.SignedOut(error)
            // Signing out (from settings, or a forced sign-out) closes the cookbook.
            cookbook.view.collect { view ->
                if (view == null && _state.value == AuthState.Ready) _state.value = AuthState.SignedOut(null)
            }
        }
    }

    fun signIn(email: String, password: String) = request {
        cookbook.signIn(email.trim(), password)
        if (cookbook.view.value != null) _state.value = AuthState.Ready
    }

    fun sendReset(email: String) = request {
        cookbook.sendPasswordReset(email.trim())
        _notice.value = RESET_SENT
    }

    /** The cookbook is open but its sign-in is gone: show the sign-in screen without closing the cookbook. */
    fun requestSignIn() {
        if (_state.value == AuthState.Ready) _state.value = AuthState.SignedOut(null)
    }

    /** Back from [requestSignIn] to the open cookbook. */
    fun cancelSignIn() {
        if (cookbook.view.value != null && _state.value is AuthState.SignedOut) _state.value = AuthState.Ready
    }

    /** Clears the error and notice, as the website does when switching between sign-in and reset. */
    fun clearMessages() {
        _notice.value = null
        if (_state.value is AuthState.SignedOut) _state.value = AuthState.SignedOut(null)
    }

    private fun request(block: suspend () -> Unit) {
        if (_busy.value) return
        _busy.value = true
        _notice.value = null
        if (_state.value is AuthState.SignedOut) _state.value = AuthState.SignedOut(null)
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: SignInFailure) {
                _state.value = AuthState.SignedOut(e.message)
            } catch (e: SyncFailure) {
                _state.value = AuthState.SignedOut(e.message)
            } catch (e: Exception) {
                _state.value = AuthState.SignedOut(FAILED)
            } finally {
                _busy.value = false
            }
        }
    }
}
