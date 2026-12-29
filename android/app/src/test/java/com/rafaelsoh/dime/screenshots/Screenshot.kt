package com.rafaelsoh.dime.screenshots

import androidx.compose.runtime.Composable
import com.github.takahirom.roborazzi.captureRoboImage
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme

/**
 * Renders [content] to app/build/screenshots/<name>-light.png and -dark.png, at an iPhone 15's
 * 393 x 852 points so they line up with the iOS screenshots. Only with -Pscreenshots.
 */
fun screenshot(name: String, content: @Composable () -> Unit) {
    for (scheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
        captureRoboImage("build/screenshots/$name-${scheme.name.lowercase()}.png") {
            DimeTheme(colourScheme = scheme) { content() }
        }
    }
}

/** Robolectric device: iPhone 15 size in dp, at 3x like the iOS screenshots. */
const val PHONE = "w393dp-h852dp-xxhdpi"

/** A 10-inch tablet, on its side and upright. */
const val TABLET = "w1280dp-h800dp-land-xhdpi"
const val TABLET_UPRIGHT = "w800dp-h1280dp-port-xhdpi"

/** The same width, tall enough for a page of cards without scrolling. */
const val TALL_PHONE = "w393dp-h1900dp-xhdpi"

/** A small phone, where long amounts run out of room first. */
const val SMALL_PHONE = "w340dp-h1900dp-xhdpi"

/** A 10-inch tablet on its side. */
const val TALL_TABLET = "w1280dp-h1000dp-land-mdpi"

/** A small tablet, or an unfolded phone, upright. */
const val SMALL_TABLET = "w720dp-h1400dp-xhdpi"
