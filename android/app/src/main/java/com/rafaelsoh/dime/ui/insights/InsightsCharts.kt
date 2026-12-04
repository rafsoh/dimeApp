package com.rafaelsoh.dime.ui.insights

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.domain.CashFlowPoint
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import com.rafaelsoh.dime.domain.InsightsBucket
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.showsAverage
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.math.BigDecimal
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

private val AverageLabelHeight = 22.dp

/**
 * iOS `InsightsBarChart`: a bar per day (or month) on a faint track, with a dashed average line. While the
 * period runs, the other bars dim so today stands out. Tapping a bar with spending calls [onSelect].
 */
@Composable
internal fun InsightsBarChart(
    buckets: List<InsightsBucket>,
    timeFrame: InsightsTimeFrame,
    average: BigDecimal,
    formatter: InsightsFormatter,
    modifier: Modifier = Modifier,
    colour: Color = Dime.colors.primaryText,
    onSelect: ((InsightsBucket) -> Unit)? = null,
) {
    val colors = Dime.colors
    val count = buckets.size
    val spacing = if (count > 20) 3.dp else if (count > 8) 6.dp else 10.dp
    val radius = if (count > 20) 3.dp else if (count > 8) 6.dp else 8.dp
    val track = if (count > 20) 0.055f else 0.07f
    // Headroom keeps the tallest bar off the top of its track.
    val maxValue = (buckets.maxOfOrNull { it.value } ?: BigDecimal.ZERO).max(average).toDouble().let { if (it > 0) it * 1.1 else 1.0 }
    val dimsOthers = buckets.any { it.isCurrent }
    val averageY = (1 - average.toDouble() / maxValue).toFloat().takeIf { showsAverage(buckets, average) }
    val describe = DateTimeFormatter.ofPattern(if (timeFrame == InsightsTimeFrame.Year) "MMMM" else "EEEE d MMMM", Locale.getDefault())

    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = modifier) {
        Box(Modifier.fillMaxWidth().height(150.dp)) {
            Canvas(Modifier.matchParentSize()) {
                val gap = spacing.toPx()
                val width = (size.width - gap * (count - 1)) / count
                buckets.forEachIndexed { index, bucket ->
                    val x = index * (width + gap)
                    bar(colors.primaryText.copy(alpha = if (bucket.isFuture) track / 2 else track), x, width, size.height, radius.toPx())
                    if (bucket.value.signum() > 0) {
                        val height = max(6.dp.toPx(), size.height * (bucket.value.toDouble() / maxValue).toFloat())
                        bar(colour.copy(alpha = colour.alpha * if (dimsOthers && !bucket.isCurrent) 0.7f else 1f), x, width, height, radius.toPx())
                    }
                }
                if (averageY != null) {
                    val y = size.height * averageY
                    val dash = 3.dp.toPx()
                    drawLine(
                        colors.subtitleText,
                        Offset(0f, y),
                        Offset(size.width, y),
                        strokeWidth = 1.dp.toPx(),
                        cap = StrokeCap.Round,
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash, dash)),
                    )
                }
            }

            if (averageY != null) AverageLabel(formatter.compact(average), 150.dp * averageY)

            Columns(count, spacing, Modifier.matchParentSize()) { index ->
                val bucket = buckets[index]
                Box(
                    Modifier
                        .fillMaxSize()
                        .semantics { contentDescription = "${describe.format(bucket.start)}, ${formatter.string(bucket.value)}" }
                        .clickable(enabled = onSelect != null && bucket.value.signum() > 0 && !bucket.isFuture, role = Role.Button) {
                            onSelect?.invoke(bucket)
                        },
                )
            }
        }

        Columns(count, spacing) { index ->
            val bucket = buckets[index]
            ChartLabel(bucket.label(timeFrame, index), bucket.isCurrent)
        }
    }
}

/** A bar of [height] standing on the bottom of the drawing, its corners no rounder than half its height. */
private fun DrawScope.bar(color: Color, x: Float, width: Float, height: Float, radius: Float) =
    drawRoundRect(color, Offset(x, size.height - height), Size(width, height), CornerRadius(min(radius, height / 2)))

/** [count] equal columns, [spacing] apart, as the bars are laid out. */
@Composable
private fun Columns(count: Int, spacing: Dp, modifier: Modifier = Modifier, column: @Composable (Int) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(spacing), modifier = modifier.fillMaxWidth()) {
        repeat(count) { index ->
            Box(contentAlignment = Alignment.Center, modifier = Modifier.weight(1f)) { column(index) }
        }
    }
}

/** A label under a chart's column, which may run wider than the column. */
@Composable
private fun ChartLabel(text: String, emphasised: Boolean) = Text(
    text,
    style = appFont(13, FontWeight.Medium),
    color = if (emphasised) Dime.colors.primaryText else Dime.colors.subtitleText,
    maxLines = 1,
    softWrap = false,
    modifier = Modifier.wrapContentWidth(unbounded = true),
)

/**
 * The average's label, just above its line at [lineY], or just below it when the line is near the top. Its
 * card-coloured capsule masks the bars it crosses.
 */
@Composable
private fun BoxScope.AverageLabel(amount: String, lineY: Dp) {
    val colors = Dime.colors
    val gap = 3.dp
    val above = lineY - gap - AverageLabelHeight
    val y = if (above >= 0.dp) above else minOf(lineY + gap, 150.dp - AverageLabelHeight)
    Text(
        buildAnnotatedString {
            append("avg ")
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(amount) }
        },
        style = appFont(13, FontWeight.Medium),
        color = colors.subtitleText,
        maxLines = 1,
        modifier = Modifier
            .align(Alignment.TopEnd)
            .offset(y = y)
            .height(AverageLabelHeight)
            .background(colors.settings.copy(alpha = 0.9f), CircleShape)
            .padding(horizontal = 6.dp)
            .wrapContentHeight(),
    )
}

/**
 * iOS `InsightsCashFlowChart`: income and spending side by side in each slot. The [selected] slot, or with
 * none the slots inside the period, are in focus.
 */
@Composable
internal fun InsightsCashFlowChart(points: List<CashFlowPoint>, selected: Int?, modifier: Modifier = Modifier, height: Dp = 64.dp, onSelect: ((Int) -> Unit)? = null) {
    val colors = Dime.colors
    val count = points.size
    val maxValue = points.maxOfOrNull { it.income.max(it.spent) }?.toDouble()?.takeIf { it > 0 }?.times(1.1) ?: 1.0
    val barWidth = if (count > 9) 8.dp else if (count > 6) 10.dp else 12.dp

    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = modifier) {
        Canvas(
            Modifier.fillMaxWidth().height(height).then(
                if (onSelect == null) Modifier else Modifier.pointerInput(count) {
                    detectTapGestures { onSelect((it.x / (size.width.toFloat() / count)).toInt().coerceIn(0, count - 1)) }
                },
            ),
        ) {
            val slot = size.width / count
            val width = barWidth.toPx()
            val gap = 3.dp.toPx()
            points.forEachIndexed { index, point ->
                if (!point.hasData) return@forEachIndexed
                val focused = selected?.let { it == index } ?: point.inPeriod
                val centre = slot * (index + 0.5f)
                listOf(point.income to colors.incomeGreen, point.spent to colors.primaryText).forEachIndexed { side, (value, colour) ->
                    val height = if (value.signum() > 0) max(4.dp.toPx(), size.height * (value.toDouble() / maxValue).toFloat()) else 4.dp.toPx()
                    val alpha = (if (value.signum() > 0) 1f else 0.3f) * (if (focused) 1f else 0.45f)
                    val x = if (side == 0) centre - gap / 2 - width else centre + gap / 2
                    bar(colour.copy(alpha = colour.alpha * alpha), x, width, height, min(4.dp.toPx(), width / 2))
                }
            }
        }

        // Past seven slots the labels would collide, so every other one is labelled, always including the latest.
        Columns(count, 0.dp) { index ->
            ChartLabel(if (count <= 7 || (count - 1 - index) % 2 == 0) points[index].label else "", selected == index)
        }
    }
}
