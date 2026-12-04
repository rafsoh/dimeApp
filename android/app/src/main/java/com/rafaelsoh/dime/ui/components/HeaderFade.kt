package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.theme.Dime

/** Begins behind the controls and clears before the first resting row. */
@Composable
internal fun Modifier.headerFade(): Modifier {
    val background = Dime.colors.primaryBackground
    return drawWithCache {
        val fadeLength = 28.dp.toPx()
        val gradient = Brush.verticalGradient(
            0f to background,
            0.35f to background.copy(alpha = 0.94f),
            0.7f to background.copy(alpha = 0.32f),
            1f to background.copy(alpha = 0f),
            startY = (size.height - fadeLength).coerceAtLeast(0f),
            endY = size.height,
        )
        onDrawBehind { drawRect(gradient) }
    }.padding(bottom = 10.dp)
}
