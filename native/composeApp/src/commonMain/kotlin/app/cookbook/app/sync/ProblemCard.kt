package app.cookbook.app.sync

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.app.ui.Banner
import app.cookbook.app.ui.BannerKind
import app.cookbook.core.domain.State
import app.cookbook.core.store.Problem
import app.cookbook.core.sync.copyOfMine
import app.cookbook.core.sync.describeProblem
import androidx.compose.material3.MaterialTheme

/** Whether "Save mine as a copy" applies: only recipe edits can be saved as a new recipe. */
fun canSaveAsCopy(problem: Problem, state: State): Boolean = copyOfMine(problem, state, "copy") != null

/**
 * A change the server would not accept, for example because someone else edited the same recipe first. Nothing is
 * lost until you choose (the website's `SyncProblem`): Keep mine (409 only), Save mine as a copy, and Keep theirs (409)
 * or Discard.
 */
@Composable
fun ProblemCard(
    problem: Problem,
    state: State,
    onKeepMine: () -> Unit,
    onCopy: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = CookbookTheme.colors
    val conflict = problem.status == 409
    val copy = canSaveAsCopy(problem, state)
    Banner(
        kind = BannerKind.Warning,
        modifier = modifier.testTag("problem-" + problem.item.id),
        actions = {
            if (conflict) TextButton(onClick = onKeepMine) { Text("Keep mine", color = colors.green) }
            if (copy) TextButton(onClick = onCopy) { Text("Save mine as a copy", color = colors.green) }
            TextButton(onClick = onDismiss) { Text(if (conflict) "Keep theirs" else "Discard", color = colors.green) }
        },
    ) {
        val text = remember(problem) {
            buildAnnotatedString {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(describeProblem(problem) + " not synced.") }
                append(" " + problem.message)
            }
        }
        Text(text, style = MaterialTheme.typography.bodyMedium, color = colors.ink)
    }
}
