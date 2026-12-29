package com.rafaelsoh.dime.ui.theme

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.HoverInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/**
 * What a tap looks like everywhere: a soft fill with round corners, that fades in and out. Android's ripple fills the
 * control's rectangle, so anything not clipped to a shape flashed with sharp corners. A control that is clipped keeps
 * its own shape.
 *
 * [outset] is how far the fill reaches past the control's sides, for text that would otherwise touch its edges, or
 * how far it stays inside them when negative. [corner] is at most half the height, which makes a capsule.
 */
data class TapHighlight(val color: Color, val corner: Dp = 12.dp, val outset: Dp = 0.dp) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode = TapHighlightNode(this, interactionSource)
}

/** A capsule a little wider than its text, for a label that's a button. */
@Composable
fun labelHighlight(): TapHighlight = TapHighlight(Dime.colors.primaryText, corner = 24.dp, outset = 5.dp)

private class TapHighlightNode(private val look: TapHighlight, private val interactions: InteractionSource) : Modifier.Node(), DrawModifierNode {
    private val alpha = Animatable(0f)

    override fun onAttach() {
        coroutineScope.launch {
            var pressed = 0
            var focused = 0
            var hovered = 0
            // One at a time, so even the quickest tap is seen before it fades.
            interactions.interactions.collect {
                when (it) {
                    is PressInteraction.Press -> pressed++
                    is PressInteraction.Release, is PressInteraction.Cancel -> pressed--
                    is FocusInteraction.Focus -> focused++
                    is FocusInteraction.Unfocus -> focused--
                    is HoverInteraction.Enter -> hovered++
                    is HoverInteraction.Exit -> hovered--
                }
                when {
                    pressed > 0 -> alpha.animateTo(0.1f, tween(60))
                    // Moving through the app with a keyboard needs to show where it is.
                    focused > 0 -> alpha.animateTo(0.1f, tween(100))
                    hovered > 0 -> alpha.animateTo(0.06f, tween(100))
                    else -> launch { alpha.animateTo(0f, tween(250)) }
                }
            }
        }
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        if (alpha.value == 0f) return
        val outset = look.outset.toPx()
        val radius = look.corner.toPx().coerceAtMost(size.height / 2)
        // Held in from the top and bottom too when it's held in from the sides, but never reaching over a neighbour.
        val inset = (-outset).coerceAtLeast(0f).coerceAtMost(2.dp.toPx())
        drawRoundRect(look.color, Offset(-outset, inset), Size(size.width + 2 * outset, size.height - 2 * inset), CornerRadius(radius), alpha = alpha.value)
    }
}
