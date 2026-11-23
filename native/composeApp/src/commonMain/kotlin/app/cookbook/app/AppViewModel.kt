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
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlin.time.TimeSource

/** Shown when a retried change is refused for a reason without a message (the website's own text). */
private const val STILL_CANT_SAVE = "This change still can’t be saved."

/** Stopped and started again within this time is the screen being recreated (rotation), not coming back to the app. */
private const val RECREATION_MS = 2_000L

/**
 * What the app frame does on behalf of the cookbook: refreshing, and resolving rejected changes. It lives as long as the
 * activity's view-model store, so a rotation neither repeats the foreground refresh nor loses a refresh in progress.
 */
class AppViewModel(
    private val cookbook: Cookbook,
    private val elapsedMs: () -> Long = TimeSource.Monotonic.markNow().let { start -> { start.elapsedNow().inWholeMilliseconds } },
) : ViewModel() {
    val status: StateFlow<SyncStatus> get() = cookbook.status
    val lastError: StateFlow<String?> get() = cookbook.lastError
    val needsSignIn: StateFlow<Boolean> get() = cookbook.needsSignIn

    private val _actionError = MutableStateFlow<String?>(null)
    /** Why a "Keep mine" or "Save mine as a copy" was refused, until dismissed. */
    val actionError: StateFlow<String?> = _actionError.asStateFlow()

    private var refreshing = false
    private var stoppedAt: Long? = null

    /** The refresh button. A failed refresh is shown through [lastError]; the saved copy stays open. */
    fun refresh() {
        if (refreshing) return
        refreshing = true
        viewModelScope.launch {
            try {
                cookbook.refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Reported through status and lastError.
            } finally {
                refreshing = false
            }
        }
    }

    /** The screen went to the background (Android `ON_STOP`). */
    fun onBackground() {
        stoppedAt = elapsedMs()
    }

    /**
     * The app came to the foreground: get the latest cookbook. The first start is `AuthViewModel`'s `open()`, and a stop
     * that ended at once was only the activity being recreated, so neither refreshes again.
     */
    fun onForeground() {
        if (cookbook.view.value == null) return
        val stopped = stoppedAt ?: return
        if (elapsedMs() - stopped < RECREATION_MS) return
        stoppedAt = null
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
