package app.cookbook.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_chevron_down
import app.cookbook.app.resources.ic_x
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import app.cookbook.core.json.jsNumberString
import kotlinx.datetime.LocalDate
import kotlinx.datetime.TimeZone
import kotlinx.datetime.atStartOfDayIn
import kotlinx.datetime.toLocalDateTime
import kotlin.time.Instant
import org.jetbrains.compose.resources.painterResource

// Form pieces shared by the screens: the website's dialog, labelled fields and the primary button.

/**
 * The website's `Dialog`: a title with a "Close dialog" button over a scrolling form. [error] shows at the top, as the
 * website's `dialog-error`.
 */
@Composable
fun FormDialog(title: String, onDismiss: () -> Unit, error: String? = null, tag: String = "form-dialog", content: @Composable ColumnScope.() -> Unit) {
    val colors = CookbookTheme.colors
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            color = colors.surface, shape = CardShape,
            modifier = Modifier.fillMaxWidth().padding(12.dp).heightIn(max = 760.dp).imePadding().testTag(tag),
        ) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.headlineSmall, color = colors.ink)
                    IconButton(onClick = onDismiss) { Icon(painterResource(Res.drawable.ic_x), "Close dialog", tint = colors.ink, modifier = Modifier.size(20.dp)) }
                }
                if (error != null) Banner(BannerKind.Error, Modifier.testTag("dialog-error")) { BannerText(error) }
                content()
            }
        }
    }
}

/** The website's `.button`: the green primary action. */
@Composable
fun PrimaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, content: (@Composable () -> Unit)? = null) {
    val colors = CookbookTheme.colors
    Button(
        onClick = onClick, enabled = enabled, shape = MaterialTheme.shapes.small,
        colors = ButtonDefaults.buttonColors(containerColor = colors.green, contentColor = colors.surface),
        modifier = modifier,
    ) {
        content?.invoke()
        Text(text)
    }
}

/** The website's `.button.secondary`. */
@Composable
fun SecondaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, content: (@Composable () -> Unit)? = null) {
    val colors = CookbookTheme.colors
    OutlinedButton(onClick = onClick, enabled = enabled, border = BorderStroke(1.dp, colors.line), shape = MaterialTheme.shapes.small, modifier = modifier) {
        content?.invoke()
        Text(text, color = colors.greenDark)
    }
}

/** A number typed as text: the field keeps what is typed ("1." on the way to "1.5"), and follows [value] when it is changed elsewhere. */
@Composable
fun NumberField(
    value: Double?,
    onValue: (Double?) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    /** What a blank field means: null for "not set", or the website's `Number('')`, 0. */
    blank: Double? = null,
) {
    fun parse(text: String) = text.trim().replace(',', '.').toDoubleOrNull() ?: blank
    fun show(v: Double?) = v?.let(::jsNumberString) ?: ""
    var text by rememberSaveable { mutableStateOf(show(value)) }
    LaunchedEffect(value) { if (parse(text) != value) text = show(value) }
    OutlinedTextField(
        value = text,
        onValueChange = { text = it; onValue(parse(it)) },
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
        modifier = modifier,
    )
}

/** A text field with its label above, as the website's labelled inputs. */
@Composable
fun TextInput(
    value: String,
    onValue: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    singleLine: Boolean = true,
    minLines: Int = 1,
    keyboardType: KeyboardType = KeyboardType.Text,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValue,
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = singleLine,
        minLines = minLines,
        keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
        modifier = modifier.fillMaxWidth(),
    )
}

/** The website's `.checkbox-label`: a checkbox and its text, toggled by tapping either. */
@Composable
fun LabeledCheckbox(text: String, checked: Boolean, onChecked: (Boolean) -> Unit, modifier: Modifier = Modifier) {
    val colors = CookbookTheme.colors
    Row(
        modifier.toggleable(checked, role = Role.Checkbox, onValueChange = onChecked).padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Checkbox(checked, onCheckedChange = null, colors = CheckboxDefaults.colors(checkedColor = colors.green))
        Text(text, Modifier.padding(start = 8.dp), style = MaterialTheme.typography.bodyMedium, color = colors.ink)
    }
}

/** A labelled single-choice field (the website's `<select>`). */
@Composable
fun Picker(label: String, value: String, options: List<Pair<String, String>>, tag: String, modifier: Modifier = Modifier, onSelect: (String) -> Unit) {
    val colors = CookbookTheme.colors
    var open by remember { mutableStateOf(false) }
    val current = options.firstOrNull { it.first == value }?.second ?: options.first().second
    Column(modifier) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = colors.muted)
        Box {
            OutlinedButton(
                onClick = { open = true }, border = BorderStroke(1.dp, colors.line), shape = CardShape,
                modifier = Modifier.fillMaxWidth().semantics { contentDescription = "$label: ${current.trim()}" }.testTag(tag),
            ) {
                Text(current, Modifier.weight(1f), color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(Res.drawable.ic_chevron_down), null, tint = colors.muted, modifier = Modifier.size(16.dp))
            }
            DropdownMenu(open, onDismissRequest = { open = false }) {
                for ((v, text) in options) DropdownMenuItem(text = { Text(text) }, onClick = { onSelect(v); open = false })
            }
        }
    }
}

/** A date field ([value] `YYYY-MM-DD`) that opens the date picker. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateField(label: String, value: String, onValue: (String) -> Unit, tag: String, modifier: Modifier = Modifier) {
    val colors = CookbookTheme.colors
    var open by remember { mutableStateOf(false) }
    Column(modifier) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = colors.muted)
        OutlinedButton(
            onClick = { open = true }, border = BorderStroke(1.dp, colors.line), shape = CardShape,
            modifier = Modifier.fillMaxWidth().semantics { contentDescription = "$label: $value" }.testTag(tag),
        ) {
            Text(if (value.isEmpty()) "Choose a date" else shortDate(value, weekday = true) + ", " + value.take(4), Modifier.weight(1f), color = colors.ink)
        }
    }
    if (open) {
        val picker = rememberDatePickerState(
            initialSelectedDateMillis = runCatching { LocalDate.parse(value).atStartOfDayIn(TimeZone.UTC).toEpochMilliseconds() }.getOrNull(),
        )
        DatePickerDialog(
            onDismissRequest = { open = false },
            confirmButton = {
                TextButton(onClick = {
                    picker.selectedDateMillis?.let { onValue(Instant.fromEpochMilliseconds(it).toLocalDateTime(TimeZone.UTC).date.toString()) }
                    open = false
                }) { Text("OK", color = colors.green) }
            },
            dismissButton = { TextButton(onClick = { open = false }) { Text("Cancel", color = colors.muted) } },
        ) { DatePicker(picker) }
    }
}

/** A small muted note, as the website's `.muted` paragraphs. */
@Composable
fun Muted(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = CookbookTheme.colors.muted)
}

/** The website's portion bar under the servings fields: how much is eaten now and how much is kept for later. */
@Composable
fun PortionStrip(cooked: Double, eaten: Double) {
    val colors = CookbookTheme.colors
    val share = (eaten / maxOf(1.0, cooked)).coerceIn(0.0, 1.0).toFloat()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.fillMaxWidth().background(colors.wash, CardShape).heightIn(min = 8.dp)) {
            Box(Modifier.fillMaxWidth(share).background(colors.green, CardShape).heightIn(min = 8.dp))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("${jsNumberString(eaten)} to eat now", style = MaterialTheme.typography.bodySmall, color = colors.ink)
            Text("${jsNumberString(maxOf(0.0, cooked - eaten))} for later", style = MaterialTheme.typography.bodySmall, color = colors.ink)
        }
    }
}
