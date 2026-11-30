package com.rafaelsoh.dime.ui.theme

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/**
 * The iOS asset catalog's named colours (app/dime/Assets.xcassets/Colors), light and dark.
 * Names match the Swift `Color.<Name>` extensions so screens can be ported line by line.
 */
@Immutable
data class DimeColors(
    val alert: Color,
    val alertRed: Color,
    val budgetBackground: Color,
    val budgetRed: Color,
    val darkBackground: Color,
    val darkIcon: Color,
    val evenLighterText: Color,
    val greyIcon: Color,
    val incomeGreen: Color,
    val lightIcon: Color,
    val outline: Color,
    val primaryBackground: Color,
    val primaryDarkBackground: Color,
    val primaryText: Color,
    val secondaryBackground: Color,
    val settings: Color,
    val subtitleText: Color,
    val tertiaryBackground: Color,
    val yellow: Color,
    val percentageGreen: Color,
    val percentageLightGreen: Color,
    val percentageLightRed: Color,
    val percentageRed: Color,
    val isDark: Boolean,
) {
    // Colours that are the same in both appearances.
    val alwaysDarkBackground = Color(0xFF131313)
    val alwaysDarkOutline = Color(0xFF2E2E2E)
    val alwaysDarkSecondaryBackground = Color(0xFF2D2D2D)
    val alwaysDarkText = Color(0xFF010101)
    val alwaysLightBackground = Color(0xFFFFFFFF)
    val alwaysLightOutline = Color(0xFFECF0F4)
    val alwaysLightSecondaryBackground = Color(0xFFF6F6F6)
}

val LightDimeColors = DimeColors(
    alert = Color(0xFFFDECED),
    alertRed = Color(0xFFFE473A),
    budgetBackground = Color(0xFFFBFBFB),
    budgetRed = Color(0xFFF17879),
    darkBackground = Color(0xFF3C3C3C),
    darkIcon = Color(0xFF3D3D3D),
    evenLighterText = Color(0xFFC7C7CC),
    greyIcon = Color(0xFFDADADA),
    incomeGreen = Color(0xFF03CD86),
    lightIcon = Color(0xFFFFFFFF),
    outline = Color(0xFFECF0F4),
    primaryBackground = Color(0xFFFFFFFF),
    primaryDarkBackground = Color(0xFF000000),
    primaryText = Color(0xFF010101),
    secondaryBackground = Color(0xFFF6F6F6),
    settings = Color(0xFFFBFBFB),
    subtitleText = Color(0xFFA6A6A6),
    tertiaryBackground = Color(0xFFA6A6A6),
    yellow = Color(0xFFFDCC41),
    percentageGreen = Color(0xFF34E15B),
    percentageLightGreen = Color(0xFFEEFDF3),
    percentageLightRed = Color(0xFFFFF2F0),
    percentageRed = Color(0xFFFE6940),
    isDark = false,
)

val DarkDimeColors = DimeColors(
    alert = Color(0xFFFDECED),
    alertRed = Color(0xFFFE473A),
    budgetBackground = Color(0xFF1C1C1E),
    budgetRed = Color(0xFFF17879),
    darkBackground = Color(0xFFFFFFFF),
    darkIcon = Color(0xFFFBFBFB),
    evenLighterText = Color(0xFF8E8E93),
    greyIcon = Color(0x8CDADADA),
    incomeGreen = Color(0xFF0FFFA9),
    lightIcon = Color(0xFF1C1C1E),
    outline = Color(0xFF38383A),
    primaryBackground = Color(0xFF000000),
    primaryDarkBackground = Color(0xFF000000),
    primaryText = Color(0xFFFFFFFF),
    secondaryBackground = Color(0xFF2C2C2E),
    settings = Color(0xFF1C1C1E),
    subtitleText = Color(0xFF8E8E93),
    tertiaryBackground = Color(0xFF1C1C1E),
    yellow = Color(0xFFFDCC41),
    percentageGreen = Color(0xFF76EC95),
    percentageLightGreen = Color(0xFF1D3021),
    percentageLightRed = Color(0xFFFFF2F0),
    percentageRed = Color(0xFFFE6940),
    isDark = true,
)

val LocalDimeColors = staticCompositionLocalOf { LightDimeColors }

/** Category colour palette (CategoryColors 1–25), in the iOS order. */
val CategoryPalette = listOf(
    0xFF279AF4, 0xFFFE724E, 0xFFB1638B, 0xFFD364FE, 0xFF6A7CF9, 0xFFFDBC3B, 0xFFFF78A3, 0xFFFDD011,
    0xFFF73C60, 0xFF23CAFF, 0xFF7B01FE, 0xFFFE6663, 0xFF77B6F1, 0xFF158AB1, 0xFFB0D7FE, 0xFFCD8A53,
    0xFF9DADFF, 0xFF6BB2AA, 0xFFFDD27D, 0xFF859977, 0xFFFEAB84, 0xFF244C7F, 0xFF3BB19F, 0xFFE3667E,
    0xFF9EC983,
).map { Color(it) }

/** The budget progress gradient (Gradient 0.0–1.0), as colour stops. */
val BudgetGradientStops = listOf(
    0.0f to Color(0xFFEB485D),
    0.2f to Color(0xFFFE8155),
    0.37f to Color(0xFFFDAE58),
    0.6f to Color(0xFF9DE862),
    0.8f to Color(0xFF51DC99),
    1.0f to Color(0xFF5EECD5),
)

/** Parses the "#RRGGBB" hex strings categories store (Category.colour). */
fun hexColor(hex: String?, fallback: Color = Color.White): Color {
    val value = hex?.trim()?.removePrefix("#") ?: return fallback
    return when (value.length) {
        6 -> value.toLongOrNull(16)?.let { Color(0xFF000000 or it) } ?: fallback
        8 -> value.toLongOrNull(16)?.let { Color(it) } ?: fallback
        else -> fallback
    }
}
