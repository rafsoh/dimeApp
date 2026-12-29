package com.rafaelsoh.dime.ui.components

import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Keeps a page in a readable column, centred, on a tablet or an unfolded phone; on a phone it does nothing. After
 * `verticalScroll`, so the space beside the column scrolls the page too.
 */
fun Modifier.pageColumn(max: Dp = 640.dp) = layout { measurable, constraints ->
    if (!constraints.hasBoundedWidth) return@layout measurable.measure(constraints).run { layout(width, height) { place(0, 0) } }
    val width = minOf(constraints.maxWidth, max.roundToPx())
    val column = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
    layout(constraints.maxWidth, column.height) { column.place((constraints.maxWidth - width) / 2, 0) }
}
