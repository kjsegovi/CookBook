package app.cookbook.app.ui

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_star
import app.cookbook.app.resources.ic_star_filled
import app.cookbook.app.theme.CookbookTheme
import org.jetbrains.compose.resources.painterResource

/** The website's `Stars`: five stars; with [onRate] they are buttons, and tapping the current rating clears it. */
@Composable
fun Stars(rating: Int, modifier: Modifier = Modifier, size: Dp = 18.dp, onRate: ((Int) -> Unit)? = null) {
    val colors = CookbookTheme.colors
    Row(modifier.semantics(mergeDescendants = onRate == null) { if (onRate == null) contentDescription = "$rating of 5 stars" }) {
        for (n in 1..5) {
            val on = n <= rating
            val star = @Composable {
                Icon(
                    painterResource(if (on) Res.drawable.ic_star_filled else Res.drawable.ic_star),
                    contentDescription = if (onRate != null) "$n star${if (n > 1) "s" else ""}" else null,
                    tint = if (on) colors.amber else colors.line,
                    modifier = Modifier.size(size),
                )
            }
            if (onRate != null) {
                Row(Modifier.selectable(selected = rating == n, role = Role.RadioButton, onClick = { onRate(if (rating == n) 0 else n) })) { star() }
            } else star()
        }
    }
}
