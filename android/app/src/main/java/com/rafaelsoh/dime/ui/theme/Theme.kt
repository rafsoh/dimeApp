package com.rafaelsoh.dime.ui.theme

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import com.rafaelsoh.dime.ui.components.GlassWindow

/** Settings > Appearance (iOS `colourScheme`): 0 follows the system, 1 light, 2 dark. */
enum class ColourScheme(val raw: Int) {
    System(0), Light(1), Dark(2);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: System
    }
}

@Composable
fun DimeTheme(
    colourScheme: ColourScheme = ColourScheme.System,
    content: @Composable () -> Unit,
) {
    val dark = when (colourScheme) {
        ColourScheme.System -> isSystemInDarkTheme()
        ColourScheme.Light -> false
        ColourScheme.Dark -> true
    }
    val colors = if (dark) DarkDimeColors else LightDimeColors

    // Material components are only used for plumbing (text fields, dialogs); their colours follow Dime's.
    val material = if (dark) {
        darkColorScheme(
            primary = colors.primaryText,
            background = colors.primaryBackground,
            surface = colors.primaryBackground,
            onBackground = colors.primaryText,
            onSurface = colors.primaryText,
        )
    } else {
        lightColorScheme(
            primary = colors.primaryText,
            background = colors.primaryBackground,
            surface = colors.primaryBackground,
            onBackground = colors.primaryText,
            onSurface = colors.primaryText,
        )
    }

    CompositionLocalProvider(LocalDimeColors provides colors) {
        MaterialTheme(colorScheme = material) {
            // Inside MaterialTheme, which sets its own.
            CompositionLocalProvider(LocalIndication provides TapHighlight(colors.primaryText)) { GlassWindow(content) }
        }
    }
}

/** `Color.PrimaryText` and friends: `Dime.colors.primaryText`. */
object Dime {
    val colors: DimeColors
        @Composable @ReadOnlyComposable get() = LocalDimeColors.current
}
