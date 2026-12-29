package com.rafaelsoh.dime.ui.insights

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.domain.InsightsBucket
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.showsAverage
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.math.BigDecimal
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** A text size as a height that grows with the user's font size (iOS `@ScaledMetric`). */
@Composable
internal fun TextUnit.scaled(): Dp = with(LocalDensity.current) { toDp() }

/** 0 to 1 as a chart comes in, once for each [key]. Read it while drawing. */
@Composable
private fun rememberReveal(key: Any?): () -> Float {
    val reveal = remember(key) { Animatable(0f) }
    LaunchedEffect(reveal) { reveal.animateTo(1f, tween(500, easing = FastOutSlowInEasing)) }
    return { reveal.value }
}

private val ChartHeight = 150.dp

/**
 * iOS `InsightsBarChart`: a bar per day, week or month on a faint track, with a dashed average line behind them. A
 * [title] says what each bar is, with a [note] across from it; [showsValues] puts each bar's amount in or above it.
 * [emptyText] is said over the tracks when there's nothing. Tapping a bar with an amount calls [onSelect].
 */
@Composable
internal fun InsightsBarChart(
    buckets: List<InsightsBucket>,
    average: BigDecimal,
    formatter: InsightsFormatter,
    modifier: Modifier = Modifier,
    colour: Color = Dime.colors.primaryText,
    emptyText: String? = null,
    title: String? = null,
    note: String? = null,
    showsValues: Boolean = false,
    onSelect: ((InsightsBucket) -> Unit)? = null,
) {
    val colors = Dime.colors
    val count = buckets.size.coerceAtLeast(1)
    val spacing = if (count > 20) 3.dp else if (count > 8) 5.dp else if (count > 5) 8.dp else 10.dp
    val radius = if (count > 20) 3.dp else if (count > 8) 7.dp else if (count > 5) 12.dp else 14.dp
    val track = if (count > 20) 0.055f else 0.07f
    // Headroom keeps the tallest bar off the top of its track.
    val maxValue = (buckets.maxOfOrNull { it.value } ?: BigDecimal.ZERO).max(average).toDouble().let { if (it > 0) it * 1.12 else 1.0 }
    val filled = buckets.map { if (it.value.signum() > 0) maxOf(8.dp, ChartHeight * (it.value.toDouble() / maxValue).toFloat()) else 0.dp }
    val averageY = (ChartHeight * (1 - average.toDouble() / maxValue).toFloat()).takeIf { showsAverage(buckets, average) }
    val averageText = buildAnnotatedString {
        append(t("avg "))
        withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(formatter.compact(average)) }
    }
    val spokenAverage = t("Average") + " " + formatter.string(average)
    val labelHeight = 22.sp.scaled()
    val valueHeight = 16.sp.scaled()
    // An amount fits inside its bar once the bar is a line of text and its margins tall.
    val inside = filled.map { it >= valueHeight + 12.dp }
    // The average's label sits just above its line, or just below it when the line is near the top.
    val labelY = averageY?.let { y -> (y - 3.dp - labelHeight).takeIf { it >= 0.dp } ?: minOf(y + 3.dp, ChartHeight - labelHeight) }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val reveal = rememberReveal(buckets.firstOrNull()?.start to buckets.lastOrNull()?.start)

    BoxWithConstraints(modifier.fillMaxWidth()) {
        val barWidth = (maxWidth - spacing * (count - 1)) / count
        // Where the average's label would cover a bar's amount, it moves above the chart and its line stays.
        val movesUp = showsValues && title != null && labelY != null && run {
            val width = with(density) { measurer.measure(averageText, appFont(13, FontWeight.Medium), maxLines = 1).size.width.toDp() } + 12.dp
            buckets.indices.any { index ->
                if (filled[index] == 0.dp || buckets[index].isFuture) return@any false
                val right = (barWidth + spacing) * index + barWidth + 4.dp
                val top = if (inside[index]) ChartHeight - filled[index] + 7.dp else ChartHeight - filled[index] - 4.dp - valueHeight
                right > maxWidth - width && top < labelY + labelHeight + 2.dp && top + valueHeight > labelY - 2.dp
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (title != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(bottom = 6.dp)) {
                    CardTitle(title, Modifier.alignByBaseline())
                    Spacer(Modifier.weight(1f))
                    val style = appFont(15, FontWeight.Medium)
                    if (movesUp) {
                        Text(averageText, style = style, color = colors.subtitleText, maxLines = 1, modifier = Modifier.alignByBaseline().semantics { contentDescription = spokenAverage })
                    } else if (note != null) {
                        FitText(note, style, colors.subtitleText, Modifier.alignByBaseline())
                    }
                }
            }

            Box(Modifier.fillMaxWidth().height(ChartHeight)) {
                Canvas(Modifier.matchParentSize()) {
                    val gap = spacing.toPx()
                    val width = barWidth.toPx()
                    buckets.forEachIndexed { index, bucket ->
                        bar(colors.primaryText.copy(alpha = if (bucket.isFuture) track / 2 else track), index * (width + gap), width, size.height, radius.toPx())
                    }
                    if (averageY != null) {
                        val dash = 3.dp.toPx()
                        dashedLine(colors.subtitleText, averageY.toPx(), PathEffect.dashPathEffect(floatArrayOf(dash, dash)))
                    }
                    buckets.indices.forEach { index ->
                        val height = filled[index].toPx() * reveal()
                        if (height <= 0f) return@forEach
                        // On the card's colour, so a see-through one still hides the average's line behind it.
                        if (colour.alpha < 1f) bar(colors.settings, index * (width + gap), width, height, radius.toPx())
                        bar(colour, index * (width + gap), width, height, radius.toPx())
                    }
                }

                Columns(count, spacing, Modifier.matchParentSize()) { index ->
                    val bucket = buckets.getOrNull(index) ?: return@Columns
                    Box(
                        contentAlignment = Alignment.BottomCenter,
                        modifier = Modifier
                            .fillMaxSize()
                            .semantics { contentDescription = "${bucket.spoken}, ${formatter.string(bucket.value)}" }
                            .clickable(enabled = onSelect != null && bucket.value.signum() > 0 && !bucket.isFuture, role = Role.Button) { onSelect?.invoke(bucket) },
                    ) {
                        if (showsValues && filled[index] > 0.dp && !bucket.isFuture) {
                            BarValue(
                                formatter.bar(bucket.value),
                                inside[index],
                                track,
                                barWidth,
                                Modifier
                                    .padding(bottom = if (inside[index]) filled[index] - 7.dp - valueHeight else filled[index] + 4.dp)
                                    .graphicsLayer { alpha = ((reveal() - 0.5f) * 2).coerceIn(0f, 1f) },
                                valueHeight,
                            )
                        }
                    }
                }

                if (labelY != null && !movesUp) AverageLabel(averageText, spokenAverage, labelY, labelHeight)
                if (emptyText != null && buckets.none { it.value.signum() > 0 }) EmptyChartLabel(emptyText, Modifier.align(Alignment.Center))
            }

            ChartLabels(buckets, spacing)
        }
    }
}

/** A bar of [height] standing on the bottom of the drawing, its corners no rounder than half its height. */
private fun DrawScope.bar(color: Color, x: Float, width: Float, height: Float, radius: Float) =
    drawRoundRect(color, Offset(x, size.height - height), Size(width, height), CornerRadius(min(radius, height / 2)))

private fun DrawScope.dashedLine(color: Color, y: Float, dashes: PathEffect) =
    drawLine(color, Offset(0f, y), Offset(size.width, y), strokeWidth = 1.dp.toPx(), cap = StrokeCap.Round, pathEffect = dashes)

/** A bar's amount. Above its bar, it breaks the average's line where they cross, in the track's own colour and no wider than it. */
@Composable
private fun BarValue(text: String, inside: Boolean, track: Float, barWidth: Dp, modifier: Modifier, height: Dp) {
    val colors = Dime.colors
    Text(
        text,
        style = appFont(12, FontWeight.SemiBold).copy(fontFeatureSettings = "tnum"),
        color = if (inside) colors.primaryBackground else colors.primaryText,
        maxLines = 1,
        softWrap = false,
        modifier = modifier
            .clearAndSetSemantics {}
            .height(height)
            .wrapContentWidth(unbounded = true)
            .drawBehind {
                if (inside) return@drawBehind
                val width = min(size.width, barWidth.toPx())
                val start = Offset((size.width - width) / 2, 0f)
                drawRect(colors.settings, start, Size(width, size.height))
                drawRect(colors.primaryText.copy(alpha = track), start, Size(width, size.height))
            }
            .wrapContentHeight(),
    )
}

/** [count] equal columns, [spacing] apart, as the bars are laid out. */
@Composable
private fun Columns(count: Int, spacing: Dp, modifier: Modifier = Modifier, column: @Composable (Int) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(spacing), modifier = modifier.fillMaxWidth()) {
        repeat(count) { index ->
            Box(contentAlignment = Alignment.Center, modifier = Modifier.weight(1f)) { column(index) }
        }
    }
}

/** The name under each bar, which may run wider than it. The current one's stands out. Side by side, they shrink to stay apart. */
@Composable
private fun ChartLabels(buckets: List<InsightsBucket>, spacing: Dp) {
    val colors = Dime.colors
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    BoxWithConstraints(Modifier.fillMaxWidth().clearAndSetSemantics {}) {
        val count = buckets.size.coerceAtLeast(1)
        val slot = (maxWidth - spacing * (count - 1)) / count + spacing - 4.dp
        val touching = buckets.zipWithNext().any { (one, next) -> one.label.isNotEmpty() && next.label.isNotEmpty() }
        val widest = with(density) { buckets.maxOfOrNull { measurer.measure(it.label, appFont(13, FontWeight.SemiBold), maxLines = 1).size.width }?.toDp() } ?: 0.dp
        val size = 13.sp * if (touching && widest > slot) (slot / widest).coerceIn(0.5f, 1f) else 1f
        Columns(count, spacing) { index ->
            val bucket = buckets.getOrNull(index) ?: return@Columns
            Text(
                bucket.label,
                style = appFont(size, if (bucket.isCurrent) FontWeight.SemiBold else FontWeight.Medium),
                color = if (bucket.isCurrent) colors.primaryText else colors.subtitleText,
                maxLines = 1,
                softWrap = false,
                modifier = Modifier.wrapContentWidth(unbounded = true),
            )
        }
    }
}

/** The average's label over the bars, at [y]. Its card-coloured capsule masks those it crosses. */
@Composable
private fun BoxScope.AverageLabel(text: AnnotatedString, spoken: String, y: Dp, height: Dp) = Text(
    text,
    style = appFont(13, FontWeight.Medium),
    color = Dime.colors.subtitleText,
    maxLines = 1,
    modifier = Modifier
        .align(Alignment.TopEnd)
        .offset(y = y)
        .height(height)
        .background(Dime.colors.settings.copy(alpha = 0.9f), CircleShape)
        .padding(horizontal = 6.dp)
        .wrapContentHeight()
        .semantics { contentDescription = spoken },
)

/** iOS `InsightsEmptyChartLabel`: says a chart has nothing to show, on the card's colour over its empty tracks. */
@Composable
private fun EmptyChartLabel(text: String, modifier: Modifier) = Text(
    text,
    style = appFont(15, FontWeight.Medium),
    color = Dime.colors.subtitleText,
    maxLines = 1,
    overflow = TextOverflow.Ellipsis,
    modifier = modifier
        .background(Dime.colors.settings, CircleShape)
        .border(1.dp, Dime.colors.primaryText.copy(alpha = 0.05f), CircleShape)
        .padding(horizontal = 12.dp, vertical = 6.dp),
)

/** iOS `InsightsSplitChart`: transfers in above the line and out below it, softer, for each of the period's bars. */
@Composable
internal fun InsightsSplitChart(incoming: List<InsightsBucket>, outgoing: List<InsightsBucket>, formatter: InsightsFormatter, emptyText: String, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    val count = incoming.size.coerceAtLeast(1)
    val spacing = if (count > 20) 3.dp else if (count > 8) 6.dp else 10.dp
    val radius = if (count > 20) 2.dp else 4.dp
    val largest = (incoming + outgoing).maxOfOrNull { it.value.toDouble() } ?: 0.0
    val maxValue = if (largest > 0) largest * 1.05 else 1.0
    val reveal = rememberReveal(incoming.firstOrNull()?.start to incoming.lastOrNull()?.start)

    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = modifier) {
        Box(Modifier.fillMaxWidth().height(ChartHeight)) {
            Canvas(Modifier.matchParentSize()) {
                val gap = spacing.toPx()
                val width = (size.width - gap * (count - 1)) / count
                // Each half stands a point off the line between them.
                val half = size.height / 2 - 1.dp.toPx()
                fun height(value: BigDecimal) = if (value.signum() > 0) max(4.dp.toPx(), half * (value.toDouble() / maxValue).toFloat()) * reveal() else 0f
                fun rounding(height: Float) = CornerRadius(min(radius.toPx(), height / 2))
                incoming.indices.forEach { index ->
                    val x = index * (width + gap)
                    val above = height(incoming[index].value)
                    if (above > 0) drawRoundRect(colors.primaryText, Offset(x, half - above), Size(width, above), rounding(above))
                    val below = height(outgoing[index].value)
                    if (below > 0) drawRoundRect(colors.primaryText.copy(alpha = 0.35f), Offset(x, size.height - half), Size(width, below), rounding(below))
                }
                drawLine(colors.subtitleText.copy(alpha = 0.25f), Offset(0f, size.height / 2), Offset(size.width, size.height / 2), 1.dp.toPx())
            }
            Columns(count, spacing, Modifier.matchParentSize()) { index ->
                val bucket = incoming.getOrNull(index) ?: return@Columns
                val spoken = bucket.spoken + ", " + t("%@ in · %@ out", formatter.string(bucket.value), formatter.string(outgoing[index].value))
                Box(Modifier.fillMaxSize().semantics { contentDescription = spoken })
            }
            if (largest <= 0) EmptyChartLabel(emptyText, Modifier.align(Alignment.Center))
        }
        ChartLabels(incoming, spacing)
    }
}

/**
 * iOS `InsightsLineChart`: a balance as a line, ending on a dot. The first of [values] is the period's start and each
 * after it the end of a day or month; the whole period has [slots], so one in progress stops part of the way across.
 * Early on, the second half of the last period leads into it, faded, with [start] naming where this one begins.
 */
@Composable
internal fun InsightsLineChart(lead: List<BigDecimal>, start: String, values: List<BigDecimal>, slots: Int, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    val before = lead.map { it.toDouble() }
    val line = values.map { it.toDouble() }
    val hasLead = before.size > 1
    val measurer = rememberTextMeasurer()
    val name = measurer.measure(start, appFont(11, FontWeight.SemiBold).copy(color = colors.subtitleText), maxLines = 1)
    val nameHeight = 18.sp.scaled()
    val reveal = rememberReveal(start)

    Canvas(modifier) {
        val all = before + line
        val rawHigh = all.maxOrNull() ?: 0.0
        val rawLow = all.minOrNull() ?: 0.0
        // The line spans at least a third of its size, so a small move isn't drawn as a cliff; a flat one sits in the middle.
        val least = max(abs(rawHigh), abs(rawLow)) / 3
        val widen = max(least - (rawHigh - rawLow), if (rawHigh > rawLow) 0.0 else 2.0) / 2
        val high = rawHigh + widen
        val low = rawLow - widen
        val offset = max(before.size - 1, 0)
        val count = max(offset + max(slots, line.size), 2)
        val inset = 7.dp.toPx()
        val pad = 8.dp.toPx()
        // The period's name takes the top, so the line keeps clear of it.
        val top = if (hasLead) nameHeight.toPx() + 6.dp.toPx() else pad

        fun x(index: Int) = inset + index / (count - 1f) * (size.width - inset * 2)
        fun y(value: Double) = top + ((high - value) / (high - low)).toFloat() * (size.height - top - pad)
        fun polyline(series: List<Double>, from: Int) = Path().apply {
            series.forEachIndexed { index, value -> if (index == 0) moveTo(x(from), y(value)) else lineTo(x(from + index), y(value)) }
        }

        val showsZero = low < 0 && high > 0
        val zeroY = y(0.0).coerceIn(0f, size.height)
        // Red below zero, only where zero is drawn: a balance that's always below it isn't alarming.
        val redFrom = if (showsZero) min(zeroY + 1.5f.dp.toPx(), size.height) else size.height
        if (showsZero) {
            val dash = 3.dp.toPx()
            dashedLine(colors.subtitleText.copy(alpha = 0.6f), zeroY, PathEffect.dashPathEffect(floatArrayOf(dash, dash)))
        }

        if (hasLead) {
            val height = nameHeight.toPx()
            drawLine(
                colors.subtitleText.copy(alpha = 0.45f),
                Offset(x(offset), height + 2.dp.toPx()),
                Offset(x(offset), size.height),
                strokeWidth = 1.dp.toPx(),
                cap = StrokeCap.Round,
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())),
            )
            // The lead runs on to where this period's line starts.
            val path = polyline(before, 0).apply { line.firstOrNull()?.let { lineTo(x(offset), y(it)) } }
            drawPath(path, colors.primaryText.copy(alpha = 0.22f), style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            val width = name.size.width + 14.dp.toPx()
            val left = (x(offset) - width / 2).coerceIn(0f, max(0f, size.width - width))
            drawRoundRect(colors.primaryText.copy(alpha = 0.06f), Offset(left, 0f), Size(width, height), CornerRadius(height / 2))
            drawText(name, topLeft = Offset(left + 7.dp.toPx(), (height - name.size.height) / 2))
        }

        val end = Offset(x(offset + max(line.size - 1, 0)), y(line.lastOrNull() ?: 0.0))
        if (line.size > 1) {
            val path = polyline(line, offset)
            val floor = if (showsZero) zeroY else size.height
            // The line draws itself from the left.
            clipRect(right = x(offset) + (size.width - x(offset)) * reveal()) {
                val fill = Path().apply {
                    addPath(path)
                    lineTo(end.x, floor)
                    lineTo(x(offset), floor)
                    close()
                }
                clipRect(bottom = floor) {
                    drawPath(fill, Brush.verticalGradient(listOf(colors.primaryText.copy(alpha = 0.12f), colors.primaryText.copy(alpha = 0f))))
                }
                val stroke = Stroke(2.5f.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
                clipRect(bottom = redFrom) { drawPath(path, colors.primaryText, style = stroke) }
                if (redFrom < size.height) clipRect(top = redFrom) { drawPath(path, colors.alertRed, style = stroke) }
            }
        }
        if (line.isNotEmpty()) {
            val shown = ((reveal() - 0.7f) / 0.3f).coerceIn(0f, 1f)
            drawCircle(colors.settings, 5.75f.dp.toPx(), end, alpha = shown)
            drawCircle(if (line.last() < -0.005 && showsZero) colors.alertRed else colors.primaryText, 3.25f.dp.toPx(), end, alpha = shown)
        }
    }
}
