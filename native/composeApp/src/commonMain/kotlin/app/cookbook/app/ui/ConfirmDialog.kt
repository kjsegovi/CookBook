package app.cookbook.app.ui

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import app.cookbook.app.theme.CookbookTheme

/** Asks before something that can't be undone; [destructive] colours the confirm button as a warning. */
@Composable
fun ConfirmDialog(
    title: String,
    message: String,
    confirmLabel: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    dismissLabel: String = "Cancel",
    destructive: Boolean = false,
) {
    val colors = CookbookTheme.colors
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.surface,
        title = { Text(title, color = colors.ink) },
        text = { Text(message, color = colors.ink) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(confirmLabel, color = if (destructive) colors.danger else colors.green) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(dismissLabel, color = colors.muted) } },
    )
}
