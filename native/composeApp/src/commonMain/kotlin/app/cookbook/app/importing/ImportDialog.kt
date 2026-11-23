package app.cookbook.app.importing

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.FormDialog
import app.cookbook.app.ui.Muted
import app.cookbook.app.ui.PrimaryButton
import app.cookbook.app.ui.SecondaryButton
import app.cookbook.app.ui.TextInput
import app.cookbook.core.Cookbook

/**
 * "Bring a recipe home" (the website's `ImportForm` dialog): a link to import, or a draft started from text.
 * [onDraft] opens the draft's review once it exists; [onDismiss] closes the dialog (not while an import is running).
 */
@Composable
fun ImportDialog(cookbook: Cookbook, onDismiss: () -> Unit, onDraft: (String) -> Unit) {
    val vm = viewModel { ImportViewModel(cookbook) }
    val busy by vm.busy.collectAsStateWithLifecycle()
    val error by vm.error.collectAsStateWithLifecycle()
    val draftId by vm.draftId.collectAsStateWithLifecycle()
    var url by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(draftId) {
        draftId?.let { id ->
            vm.reset()
            onDraft(id)
        }
    }
    val close = { if (!busy) { vm.reset(); onDismiss() } }
    val colors = CookbookTheme.colors
    FormDialog("Bring a recipe home", onDismiss = close, error = error, tag = "import-dialog") {
        Text(
            "Paste a recipe-page or YouTube link. We’ll bring in the details and photo that are available, then you can review everything.",
            style = MaterialTheme.typography.bodyMedium, color = colors.muted,
        )
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            TextInput(url, { url = it }, "Recipe or video link", Modifier.testTag("import-url"), placeholder = "https://…", keyboardType = KeyboardType.Uri)
            PrimaryButton(
                if (busy) "Reading the source…" else "Import recipe", { vm.import(url) },
                Modifier.fillMaxWidth().testTag("import-submit"), enabled = !busy && url.isNotBlank(),
            )
        }
        HorizontalDivider(color = colors.line)
        Text("Have the recipe text instead?", style = MaterialTheme.typography.labelLarge, color = colors.muted)
        SecondaryButton("Start a draft from text", vm::startFromText, Modifier.fillMaxWidth().testTag("import-text"), enabled = !busy)
        Muted("Video transcripts aren’t always accessible. You can paste one into the draft and ask your connected assistant to finish it.")
    }
}
