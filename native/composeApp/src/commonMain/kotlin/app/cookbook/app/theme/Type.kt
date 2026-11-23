package app.cookbook.app.theme

import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.dmsans
import app.cookbook.app.resources.lora
import org.jetbrains.compose.resources.Font

// Lora (headings) and DM Sans (body), the website's fonts. The google/fonts repository ships them as variable fonts;
// each weight below selects its instance through the font's weight axis.

@Composable
fun loraFamily() = FontFamily(
    Font(Res.font.lora, FontWeight.Normal),
    Font(Res.font.lora, FontWeight.SemiBold),
)

@Composable
fun dmSansFamily() = FontFamily(
    Font(Res.font.dmsans, FontWeight.Normal),
    Font(Res.font.dmsans, FontWeight.Medium),
    Font(Res.font.dmsans, FontWeight.Bold),
)

@Composable
fun cookbookTypography(): Typography {
    val heading = loraFamily()
    val body = dmSansFamily()
    val base = Typography()
    fun TextStyle.headingStyle(size: Int, line: Int) =
        copy(fontFamily = heading, fontWeight = FontWeight.SemiBold, fontSize = size.sp, lineHeight = line.sp)
    return Typography(
        displayLarge = base.displayLarge.headingStyle(44, 50),
        displayMedium = base.displayMedium.headingStyle(36, 42),
        displaySmall = base.displaySmall.headingStyle(30, 36),
        headlineLarge = base.headlineLarge.headingStyle(28, 34),
        headlineMedium = base.headlineMedium.headingStyle(24, 30),
        headlineSmall = base.headlineSmall.headingStyle(21, 27),
        titleLarge = base.titleLarge.headingStyle(19, 25),
        titleMedium = base.titleMedium.copy(fontFamily = body, fontWeight = FontWeight.Bold),
        titleSmall = base.titleSmall.copy(fontFamily = body, fontWeight = FontWeight.Bold),
        bodyLarge = base.bodyLarge.copy(fontFamily = body),
        bodyMedium = base.bodyMedium.copy(fontFamily = body),
        bodySmall = base.bodySmall.copy(fontFamily = body),
        labelLarge = base.labelLarge.copy(fontFamily = body, fontWeight = FontWeight.Bold),
        labelMedium = base.labelMedium.copy(fontFamily = body, fontWeight = FontWeight.Medium),
        labelSmall = base.labelSmall.copy(fontFamily = body, fontWeight = FontWeight.Medium),
    )
}
