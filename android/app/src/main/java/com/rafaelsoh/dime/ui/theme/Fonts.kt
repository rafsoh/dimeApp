package com.rafaelsoh.dime.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R

/**
 * The typeface chosen in Settings > Font (iOS `AppFont`). Raw values match iOS, which stores them.
 *
 * SF Pro and SF Pro Rounded are Apple's and can't ship on Android. Google Sans Flex (OFL) stands in for
 * both: its roundness axis at 100 for SF Pro Rounded, at 0 for SF Pro.
 */
enum class AppFont(val raw: Int, val displayName: String) {
    SfProRounded(0, "SF Pro Rounded"),
    SfPro(2, "SF Pro"),
    Allo(1, "Allo"),
    Atkinson(3, "Atkinson Hyperlegible"),
    Fraunces(4, "Fraunces"),
    GeistPixel(5, "Geist Pixel");

    val family: FontFamily by lazy { familyFor(this) }

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: SfProRounded
    }
}

@OptIn(ExperimentalTextApi::class)
private fun flex(weight: FontWeight, round: Float) = Font(
    R.font.google_sans_flex,
    weight = weight,
    variationSettings = FontVariation.Settings(
        FontVariation.weight(weight.weight),
        FontVariation.Setting("ROND", round),
        // Optical size follows the text size on iOS; a mid value reads closest to SF at UI sizes.
        FontVariation.Setting("opsz", 17f),
    ),
)

private fun flexFamily(round: Float) = FontFamily(
    listOf(FontWeight.Light, FontWeight.Normal, FontWeight.Medium, FontWeight.SemiBold, FontWeight.Bold, FontWeight.Black)
        .map { flex(it, round) },
)

private fun familyFor(font: AppFont): FontFamily = when (font) {
    AppFont.SfProRounded -> flexFamily(100f)
    AppFont.SfPro -> flexFamily(0f)
    AppFont.Allo -> FontFamily(
        Font(R.font.allo_regular, FontWeight.Normal),
        Font(R.font.allo_medium, FontWeight.Medium),
        Font(R.font.allo_semibold, FontWeight.SemiBold),
        Font(R.font.allo_bold, FontWeight.Bold),
    )
    AppFont.Atkinson -> FontFamily(
        Font(R.font.atkinson_regular, FontWeight.Normal),
        Font(R.font.atkinson_medium, FontWeight.Medium),
        Font(R.font.atkinson_semibold, FontWeight.SemiBold),
        Font(R.font.atkinson_bold, FontWeight.Bold),
    )
    AppFont.Fraunces -> FontFamily(
        Font(R.font.fraunces_regular, FontWeight.Normal),
        Font(R.font.fraunces_medium, FontWeight.Medium),
        Font(R.font.fraunces_semibold, FontWeight.SemiBold),
        Font(R.font.fraunces_bold, FontWeight.Bold),
    )
    // Geist Pixel has a single weight.
    AppFont.GeistPixel -> FontFamily(Font(R.font.geist_pixel_square, FontWeight.Normal))
}

val LocalAppFont = staticCompositionLocalOf { AppFont.SfProRounded }

/** iOS text style point sizes at the default Dynamic Type size (AppFont.baseSize). */
enum class TextStyleSize(val size: TextUnit) {
    LargeTitle(34.sp), Title(28.sp), Title2(22.sp), Title3(20.sp), Headline(17.sp), Body(17.sp),
    Callout(16.sp), Subheadline(15.sp), Footnote(13.sp), Caption(12.sp), Caption2(11.sp),
}

/**
 * `Font.app(size:weight:)`: the app's font at a fixed size. iOS points map 1:1 to sp, which also
 * follows the system font scale like Dynamic Type.
 */
@Composable
@ReadOnlyComposable
fun appFont(size: TextUnit, weight: FontWeight = FontWeight.Normal): TextStyle =
    TextStyle(fontFamily = LocalAppFont.current.family, fontSize = size, fontWeight = weight)

@Composable
@ReadOnlyComposable
fun appFont(size: Int, weight: FontWeight = FontWeight.Normal): TextStyle = appFont(size.sp, weight)

/** `Font.app(_ style:weight:)`. Headline defaults to semibold, as on iOS. */
@Composable
@ReadOnlyComposable
fun appFont(style: TextStyleSize, weight: FontWeight? = null): TextStyle =
    appFont(style.size, weight ?: if (style == TextStyleSize.Headline) FontWeight.SemiBold else FontWeight.Normal)
