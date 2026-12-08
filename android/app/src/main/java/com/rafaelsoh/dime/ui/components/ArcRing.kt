package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.withSaveLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.budget.roundedTriangle
import com.rafaelsoh.dime.ui.theme.Dime
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

/** A segment of an [ArcRing]: where it starts and ends, as fractions of the whole arc. */
data class ArcSegment(val id: String, val start: Float, val end: Float, val colour: Color)

/** Segments one after another, each [shares] long (fractions of the arc), skipping slivers under [minimum]. */
fun <T> arcSegments(items: List<T>, share: (T) -> Double, id: (T) -> String, colour: (T) -> Color, minimum: Double = 0.01, scale: Boolean = true): List<ArcSegment> {
    val shown = items.filter { share(it) >= minimum }
    val total = if (scale) shown.sumOf(share).takeIf { it > 0 } ?: return emptyList() else 1.0
    var cursor = 0.0
    return shown.map {
        val start = cursor
        cursor = minOf(1.0, cursor + share(it) / total)
        ArcSegment(id(it), start.toFloat(), cursor.toFloat(), colour(it))
    }
}

/**
 * iOS `ArcRing`: a 70% ring open at the bottom, flat-ended segments with hairline gaps and rounded outer ends, an
 * optional track behind them and pace marker at [tick] on the outer edge. Tapping a segment [onSelect]s it.
 */
@Composable
fun ArcRing(
    segments: List<ArcSegment>,
    modifier: Modifier = Modifier,
    showsTrack: Boolean = false,
    tick: Double? = null,
    onSelect: ((String) -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val track = Dime.colors.primaryText.copy(alpha = 0.12f)
    val marker = Dime.colors.primaryText

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .size(RingSize)
            // The open bottom takes up less room than the circle.
            .layout { measurable, constraints ->
                val ring = measurable.measure(constraints)
                layout(ring.width, (ring.height * 0.84f).roundToInt()) { ring.place(0, 0) }
            },
    ) {
        Canvas(
            Modifier
                .matchParentSize()
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                .then(
                    if (onSelect == null) Modifier else Modifier.pointerInput(segments) {
                        detectTapGestures { at ->
                            val line = RingLine.toPx()
                            val centre = Offset(size.width / 2f, size.height / 2f)
                            val radius = hypot(at.x - centre.x, at.y - centre.y)
                            // The stroke, and 6 points either side of it.
                            if (radius < size.width / 2f - line - 6.dp.toPx() || radius > size.width / 2f + 6.dp.toPx()) return@detectTapGestures
                            val degrees = (Math.toDegrees(atan2((at.y - centre.y).toDouble(), (at.x - centre.x).toDouble())) - ROTATION + 720) % 360
                            val fraction = (degrees / 360 / ARC).toFloat()
                            segments.firstOrNull { fraction >= it.start && fraction <= it.end }?.let { onSelect(it.id) }
                        }
                    },
                ),
        ) {
            val line = RingLine.toPx()
            val circumference = PI.toFloat() * (size.width - line)
            val cap = line / 2 / circumference
            val halfGap = 1.dp.toPx() / circumference
            val arcSize = Size(size.width - line, size.height - line)
            fun arc(from: Float, to: Float, color: Color, strokeCap: StrokeCap = StrokeCap.Butt) = drawArc(
                color, ROTATION + from * 360, (to - from) * 360, useCenter = false, topLeft = Offset(line / 2, line / 2), size = arcSize,
                style = Stroke(line, cap = strokeCap),
            )

            if (showsTrack) arc(0f, ARC, track)
            val filled = segments.lastOrNull()?.end ?: 0f
            segments.forEachIndexed { index, segment ->
                val joinsNext = index < segments.lastIndex || (showsTrack && filled < 0.999f)
                val from = segment.start * ARC + if (index == 0) 0f else halfGap
                arc(from, maxOf(from + 0.0001f, segment.end * ARC - if (joinsNext) halfGap else 0f), segment.colour)
            }
            // Blend the entire mask, including the transparent pixels outside the rounded ends.
            drawIntoCanvas { canvas ->
                canvas.withSaveLayer(Rect(Offset.Zero, size), Paint().apply { blendMode = BlendMode.DstIn }) {
                    arc(cap, ARC - cap, Color.Black, StrokeCap.Round)
                }
            }
        }
        if (tick != null) {
            Canvas(Modifier.matchParentSize()) {
                val angle = ROTATION + tick.toFloat().coerceIn(0f, 1f) * ARC * 360
                val radius = size.width / 2 + 1.dp.toPx()
                val radians = angle * PI.toFloat() / 180
                val at = center + Offset(radius * cos(radians), radius * sin(radians))
                val triangle = Size(14.dp.toPx(), 6.5.dp.toPx())
                rotate(angle + 90, pivot = at) {
                    roundedTriangle(at - Offset(triangle.width / 2, triangle.height / 2), triangle, 1.3.dp.toPx(), marker)
                }
            }
        }
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.padding(horizontal = RingLine + 12.dp),
            content = content,
        )
    }
}

private val RingSize = 220.dp
private val RingLine = 16.dp
private const val ARC = 0.7f
/** Where the arc starts: the open part is centred at the bottom. */
private const val ROTATION = 90 + (1 - ARC) * 180
