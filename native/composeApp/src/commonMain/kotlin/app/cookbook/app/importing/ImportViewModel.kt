package app.cookbook.app.importing

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import app.cookbook.app.ui.isoNow
import app.cookbook.core.Cookbook
import app.cookbook.core.domain.Ids
import app.cookbook.core.domain.Recipe
import app.cookbook.core.domain.blankRecipe
import app.cookbook.core.json.CookbookJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

// The website's text (src/components/kitchen.tsx).
private const val IMPORT_FAILED = "This link could not be imported."
private const val SAVE_FAILED = "Could not save. Try again."
private const val TEXT_DRAFT_WARNING = "Paste recipe text below, then use the connected assistant or fill in the recipe manually."
// The website's form is `type="url"`, which the browser checks; this is the phone's version of that check.
private const val NOT_A_LINK = "Enter a link starting with https://"

/**
 * The import dialog's logic (the website's `importUrl` and "Start a draft from text"). Both ways end in a draft whose
 * id is published in [draftId]; the dialog then opens its review. One import or save at a time: [busy] is on from the
 * tap until the result, and a second tap meanwhile does nothing.
 */
class ImportViewModel(private val cookbook: Cookbook) : ViewModel() {
    private val _busy = MutableStateFlow(false)
    val busy: StateFlow<Boolean> = _busy.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    /** Why the last import failed, until the next try or [reset]. */
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _draftId = MutableStateFlow<String?>(null)
    /** The draft to review, once imported or started. */
    val draftId: StateFlow<String?> = _draftId.asStateFlow()

    /** Imports [url]; offline, the link is kept as a draft to import again later (done by [Cookbook.importLink]). */
    fun import(url: String) {
        val link = url.trim()
        if (link.isEmpty() || _busy.value) return
        if (!link.startsWith("https://", ignoreCase = true) && !link.startsWith("http://", ignoreCase = true)) {
            _error.value = NOT_A_LINK
            return
        }
        run(IMPORT_FAILED) { cookbook.importLink(link) }
    }

    /** "Start a draft from text": `draft.save` with a blank recipe, as the website sends it. */
    fun startFromText() {
        if (_busy.value) return
        run(SAVE_FAILED) {
            val id = Ids.uuid()
            val recipe = blankRecipe(Ids.uuid(), isoNow())
            val payload = buildJsonObject {
                put("id", id)
                put("recipe", CookbookJson.encodeToJsonElement(Recipe.serializer(), recipe))
                put("text", "")
                putJsonArray("warnings") { add(JsonPrimitive(TEXT_DRAFT_WARNING)) }
            }
            cookbook.save("draft.save", payload).getOrThrow()
            id
        }
    }

    private fun run(fallback: String, work: suspend () -> String) {
        _busy.value = true
        _error.value = null
        viewModelScope.launch {
            try {
                _draftId.value = work()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _error.value = e.message?.takeIf { it.isNotBlank() } ?: fallback
            } finally {
                _busy.value = false
            }
        }
    }

    /** The dialog was closed, or has opened the draft: forget the last result. */
    fun reset() {
        if (_busy.value) return
        _error.value = null
        _draftId.value = null
    }

    fun dismissError() { _error.value = null }
}
