package com.rafaelsoh.dime.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.unit.Constraints

/**
 * SwiftUI's `ViewThatFits(in: .horizontal)`: the first of [options] that fits the width at its natural size, or the
 * last one, centred horizontally.
 */
@Composable
fun FirstThatFits(modifier: Modifier = Modifier, vararg options: @Composable () -> Unit) {
    SubcomposeLayout(modifier) { constraints ->
        val natural = constraints.copy(minWidth = 0, maxWidth = Constraints.Infinity)
        var placeables: List<Placeable> = emptyList()
        for (index in options.indices) {
            val last = index == options.lastIndex
            placeables = subcompose(index, options[index]).map { it.measure(if (last) constraints.copy(minWidth = 0) else natural) }
            if (last || placeables.all { it.width <= constraints.maxWidth }) break
        }
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else placeables.maxOfOrNull { it.width } ?: 0
        layout(width, placeables.maxOfOrNull { it.height } ?: 0) {
            placeables.forEach { it.placeRelative((width - it.width) / 2, 0) }
        }
    }
}
