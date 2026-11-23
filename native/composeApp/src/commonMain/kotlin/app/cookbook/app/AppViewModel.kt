package app.cookbook.app

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Ids
import app.cookbook.core.store.Problem
import app.cookbook.core.sync.SyncStatus
import app.cookbook.core.sync.copyOfMine
import app.cookbook.core.sync.keepMine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Shown when a retried change is refused for a reason without a message (the website's own text). */
private const val STILL_CANT_SAVE = "This change still can’t be saved."

/**
 * What the app frame does on behalf of the cookbook: refreshing, and resolving rejected changes. It lives as long as the
 * activity's view-model store, so a rotation neither repeats the foreground refresh nor loses a refresh in progress.
 * [foreground] is the host's process-foreground signal (see `PlatformServices.foregroundEvents`).
 */
class AppViewModel(
    private val cookbook: Cookbook,
    foreground: Flow<Unit> = emptyFlow(),
) : ViewModel() {
    val status: StateFlow<SyncStatus> get() = cookbook.status
    val lastError: StateFlow<String?> get() = cookbook.lastError
    val needsSignIn: StateFlow<Boolean> get() = cookbook.needsSignIn

    private val _actionError = MutableStateFlow<String?>(null)
    /** Why a "Keep mine" or "Save mine as a copy" was refused, until dismissed. */
    val actionError: StateFlow<String?> = _actionError.asStateFlow()

    private val _refreshing = MutableStateFlow(false)
    /** A refresh is in flight ("Checking for updates…"). */
    val refreshing: StateFlow<Boolean> = _refreshing.asStateFlow()

    init {
        viewModelScope.launch { foreground.collect { onForeground() } }
    }

    /** The refresh button. A failed refresh is shown through [lastError]; the saved copy stays open. */
    fun refresh() {
        if (_refreshing.value) return
        _refreshing.value = true
        viewModelScope.launch {
            try {
                cookbook.refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Reported through status and lastError.
            } finally {
                _refreshing.value = false
            }
        }
    }

    /**
     * The app came back to the foreground: get the latest cookbook. Nothing before the cookbook is open, because
     * `AuthViewModel`'s `open()` reads it then.
     */
    fun onForeground() {
        if (cookbook.view.value == null) return
        refresh()
    }

    fun keepMine(problem: Problem) {
        val state = cookbook.view.value?.state ?: return
        resend(problem, keepMine(problem, state), null)
    }

    fun saveAsCopy(problem: Problem) {
        val state = cookbook.view.value?.state ?: return
        val copy = copyOfMine(problem, state, Ids.uuid()) ?: return
        resend(problem, copy, "recipe.save")
    }

    fun dismiss(problem: Problem) = cookbook.dismiss(problem.item.id)

    fun dismissActionError() { _actionError.value = null }

    private fun resend(problem: Problem, payload: kotlinx.serialization.json.JsonElement, type: String?) {
        viewModelScope.launch {
            _actionError.value = null
            cookbook.retry(problem.item.id, payload, type).onFailure { e ->
                if (e is CancellationException) throw e
                _actionError.value = e.message?.takeIf { it.isNotBlank() } ?: STILL_CANT_SAVE
            }
        }
    }
}
