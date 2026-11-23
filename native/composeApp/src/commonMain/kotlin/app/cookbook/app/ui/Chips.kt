package app.cookbook.app.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.cookbook.app.theme.CookbookTheme

/** A tag or filter chip; [onClick] null makes it a plain label. */
@Composable
fun Chip(
    text: String,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    leading: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    val colors = CookbookTheme.colors
    FilterChip(
        selected = selected,
        onClick = onClick ?: {},
        enabled = onClick != null,
        label = { Text(text, style = MaterialTheme.typography.labelLarge) },
        leadingIcon = leading,
        modifier = modifier,
        colors = FilterChipDefaults.filterChipColors(
            containerColor = colors.surface,
            labelColor = colors.ink,
            selectedContainerColor = colors.wash,
            selectedLabelColor = colors.greenDark,
            disabledContainerColor = colors.wash,
            disabledLabelColor = colors.ink,
        ),
        border = FilterChipDefaults.filterChipBorder(
            enabled = onClick != null,
            selected = selected,
            borderColor = colors.line,
            selectedBorderColor = colors.green,
            disabledBorderColor = colors.line,
        ),
    )
}

/** Chips that wrap onto further lines. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChipRow(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { content() }
}
