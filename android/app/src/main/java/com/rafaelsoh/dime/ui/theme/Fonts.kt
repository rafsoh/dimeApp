package com.rafaelsoh.dime.ui.theme

import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R

/** Android ships with one typeface, Allo. iOS lets people choose; its SF fonts can't ship on Android. */
val Allo = FontFamily(
    Font(R.font.allo_regular, FontWeight.Normal),
    Font(R.font.allo_medium, FontWeight.Medium),
    Font(R.font.allo_semibold, FontWeight.SemiBold),
    Font(R.font.allo_bold, FontWeight.Bold),
)

/**
 * iOS `Font.app(size:weight:)`. Points map 1:1 to sp, which follows the system font scale the way Dynamic
 * Type does.
 */
fun appFont(size: TextUnit, weight: FontWeight = FontWeight.Normal) =
    TextStyle(fontFamily = Allo, fontSize = size, fontWeight = weight)

fun appFont(size: Int, weight: FontWeight = FontWeight.Normal) = appFont(size.sp, weight)
