package com.rafaelsoh.dime.ui.budget

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.domain.BudgetLine
import com.rafaelsoh.dime.domain.BudgetMoney
import com.rafaelsoh.dime.domain.BudgetSegment
import com.rafaelsoh.dime.domain.overallAmountWord
import com.rafaelsoh.dime.domain.overallLine
import com.rafaelsoh.dime.domain.overallTrailing
import com.rafaelsoh.dime.domain.resultWord
import com.rafaelsoh.dime.domain.tileStatus
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import java.math.BigDecimal
import kotlin.math.sqrt

/** The Budget tab (iOS `BudgetView`). [onEdit] opens a transaction, by id, for editing. */
@Composable
fun BudgetScreen(onEdit: (String) -> Unit) {
    val app = dimeApp()
    val viewModel = viewModel { BudgetViewModel(app.dao, app.settings, app.exchangeRates) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val actions = remember(viewModel, onEdit) {
        object : BudgetActions by viewModel {
            override fun editTransaction(id: String) = onEdit(id)
        }
    }
    BudgetContent(state, actions)
}

/** The tab: the overall budget's card over a grid of category budgets, and the sheets they open. */
@Composable
fun BudgetContent(state: BudgetState, actions: BudgetActions) {
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = tabBarClearance()
    var deleting by remember { mutableStateOf<Budget?>(null) }

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        when {
            !state.loaded -> Unit
            state.isEmpty -> EmptyStateView(R.drawable.ic_sf_chart_bar, "No budgets yet", Modifier.padding(top = topEdge + HEADER_HEIGHT, bottom = bottom))
            else -> Column(
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxSize()
                    .glassSource()
                    .verticalScroll(rememberScrollState())
                    .padding(start = 16.dp, end = 16.dp, top = topEdge + HEADER_HEIGHT + 4.dp, bottom = bottom),
            ) {
                state.overall?.let { card ->
                    BudgetButton(onClick = { actions.open(card.budget) }, onEdit = { actions.edit(card.budget) }, onDelete = { deleting = card.budget }) {
                        OverallCard(card, state.money)
                    }
                }
                val columns = if (state.options.rows) 1 else 2
                state.budgets.chunked(columns).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        row.forEach { card ->
                            BudgetButton(
                                onClick = { actions.open(card.budget) },
                                onEdit = { actions.edit(card.budget) },
                                onDelete = { deleting = card.budget },
                                modifier = Modifier.weight(1f),
                            ) { CategoryTile(card, state.money) }
                        }
                        repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
                    }
                }
            }
        }

        // iOS `TabHeader`, over a fade into what scrolls under it.
        Column(Modifier.fillMaxWidth().headerFade()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = topEdge + 20.dp, start = 30.dp, end = 30.dp)
                    .heightIn(min = 44.dp),
            ) {
                Text(t("Budgets"), style = appFont(28, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.weight(1f).semantics { heading() })
                GlassIconButton(R.drawable.ic_sf_plus, t("New Budget"), actions::newBudget)
            }
        }
    }

    state.detail?.let { BudgetDetailSheet(it, state, actions, onDelete = { deleting = it.card.budget }) }
    state.editor?.let { BudgetEditorSheet(it, state.options, state.now, state.zone, actions) }
    deleting?.let { budget ->
        val name = budget.categoryId?.let { state.categories[it]?.name }
        ConfirmationSheet(
            title = if (name == null) t("Delete your overall budget?") else t("Delete the '%@' budget?", name),
            message = t("This action cannot be undone."),
            onConfirm = {
                deleting = null
                actions.delete(budget)
            },
            onDismiss = { deleting = null },
        )
    }
}

/** The header bar: 20 points below the status bar, 44 tall, and 12 above the list. */
private val HEADER_HEIGHT: Dp = 20.dp + 44.dp + 12.dp

/** iOS `InsightsCard` in a button: pressing shrinks and shades it, and a long press offers Edit and Delete. */
@Composable
private fun BudgetButton(onClick: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit, modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val colors = Dime.colors
    val haptics = LocalHapticFeedback.current
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.98f else 1f, tween(150))
    var menu by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(22.dp)

    Box(modifier) {
        Column(
            content = content,
            modifier = Modifier
                .fillMaxWidth()
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                }
                .clip(shape)
                .background(colors.settings)
                .background(colors.primaryText.copy(alpha = if (pressed) 0.05f else 0f))
                .combinedClickable(
                    interactionSource = interaction,
                    indication = null,
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        menu = true
                    },
                    onClick = onClick,
                ),
        )
        if (menu) {
            GlassPopoverMenu(onDismiss = { menu = false }) {
                GlassPopoverRow(t("Edit"), onClick = { menu = false; onEdit() })
                GlassPopoverRow(t("Delete"), onClick = { menu = false; onDelete() })
            }
        }
    }
}

/** iOS `BudgetOverallCard`. */
@Composable
private fun OverallCard(card: BudgetCard, money: BudgetMoney) {
    val colors = Dime.colors
    val snapshot = card.snapshot
    Column(Modifier.padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(t("Overall"), style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, modifier = Modifier.semantics { heading() })
            if (card.budget.rolloverEnabled) RolloverIcon()
            Spacer(Modifier.weight(1f).widthIn(min = 8.dp))
            Text(snapshot.overallTrailing, style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 1)
            if (snapshot.isOver) OverIcon()
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 6.dp)) {
            BudgetAmountText(snapshot.difference, money, 34, Modifier.alignByBaseline())
            AutoText(snapshot.overallAmountWord(money), 17, Modifier.alignByBaseline())
        }
        BudgetMeter(card.segments, snapshot.span.elapsed.takeIf { snapshot.showsTick }, Modifier.padding(top = 14.dp))
        LineText(snapshot.overallLine(money), Modifier.padding(top = 12.dp))
        ConversionNote(card.figures.spending.report, Modifier.padding(top = 4.dp))
    }
}

/** iOS `BudgetCategoryTile`. */
@Composable
private fun CategoryTile(card: BudgetCard, money: BudgetMoney) {
    val colors = Dime.colors
    val snapshot = card.snapshot
    val category = card.category ?: return
    Column(Modifier.padding(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(category.emoji, style = appFont(17))
            Text(category.name, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
            if (card.budget.rolloverEnabled) RolloverIcon()
            if (snapshot.isOver) {
                Spacer(Modifier.weight(1f).widthIn(min = 4.dp))
                OverIcon()
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(top = 10.dp)) {
            BudgetAmountText(snapshot.difference, money, 28, Modifier.alignByBaseline())
            Text(snapshot.resultWord, style = appFont(17, FontWeight.Medium), color = colors.subtitleText, maxLines = 1, modifier = Modifier.alignByBaseline())
        }
        ConversionNote(card.figures.spending.report)
        LineText(snapshot.tileStatus)
        BudgetMeter(card.segments, snapshot.span.elapsed.takeIf { snapshot.showsTick }, Modifier.padding(top = 12.dp))
    }
}

/** iOS `BudgetRolloverIcon`: marks a budget that rolls over. */
@Composable
internal fun RolloverIcon(tint: Color = Dime.colors.subtitleText) = Icon(
    painterResource(R.drawable.ic_sf_arrow_uturn_forward),
    contentDescription = t("Rolls over"),
    tint = tint,
)

/** iOS `BudgetOverIcon`, in place of the emoji's spot while a budget is over. */
@Composable
private fun OverIcon() = Image(
    painterResource(R.drawable.ic_sf_exclamationmark_circle_fill),
    contentDescription = "Over budget",
    modifier = Modifier.size(18.dp),
)

/** iOS `BudgetAmountText`: the amount with its symbol in grey, placed as the locale writes it, shrinking to fit. */
@Composable
internal fun BudgetAmountText(amount: BigDecimal, money: BudgetMoney, size: Int, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    BasicText(
        buildAnnotatedString {
            withStyle(SpanStyle(color = colors.subtitleText)) { append(money.layout.prefix) }
            append(money.number(amount))
            withStyle(SpanStyle(color = colors.subtitleText)) { append(money.layout.suffix) }
        },
        style = appFont(size, FontWeight.SemiBold).copy(color = colors.primaryText),
        maxLines = 1,
        autoSize = TextAutoSize.StepBased(minFontSize = (size / 2).sp, maxFontSize = size.sp),
        modifier = modifier,
    )
}

/** Medium grey text that shrinks to 80% before cutting short, as iOS's `minimumScaleFactor(0.8)`. */
@Composable
private fun AutoText(text: String, size: Int, modifier: Modifier = Modifier) = BasicText(
    text,
    style = appFont(size, FontWeight.Medium).copy(color = Dime.colors.subtitleText),
    maxLines = 1,
    autoSize = TextAutoSize.StepBased(minFontSize = (size * 0.8f).sp, maxFontSize = size.sp, stepSize = 0.5.sp),
    modifier = modifier,
)

/** A [BudgetLine] at subheadline size: its strong part semibold in the primary colour. */
@Composable
private fun LineText(line: BudgetLine, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    BasicText(
        buildAnnotatedString {
            withStyle(SpanStyle(color = colors.primaryText, fontWeight = FontWeight.SemiBold)) { append(line.strong) }
            append(line.text)
        },
        style = appFont(15, FontWeight.Medium).copy(color = colors.subtitleText),
        maxLines = 1,
        autoSize = TextAutoSize.StepBased(minFontSize = 12.sp, maxFontSize = 15.sp, stepSize = 0.5.sp),
        modifier = modifier,
    )
}

/** A segment's colour: its category's, or a grey for everything else. */
@Composable
internal fun BudgetSegment.color(): Color = colour?.let { hexColor(it) } ?: Dime.colors.primaryText.copy(alpha = 0.42f)

/**
 * iOS `BudgetMeter`: a capsule filled by [segments], 2 points apart when there are several, with the pace marker
 * hanging from its top edge at [tick] (0 to 1).
 */
@Composable
private fun BudgetMeter(segments: List<BudgetSegment>, tick: Double?, modifier: Modifier = Modifier, height: Dp = 14.dp) {
    val track = Dime.colors.primaryText.copy(alpha = 0.12f)
    val marker = Dime.colors.primaryText
    val colours = segments.map { it.color() }
    Box(modifier.fillMaxWidth().height(height)) {
        Canvas(Modifier.matchParentSize().clip(CircleShape)) {
            val visible = segments.indices.filter { segments[it].share * size.width >= 1 }
            val gap = if (visible.size > 1) 2.dp.toPx() else 0f
            var x = 0f
            for (index in visible) {
                val width = maxOf(0f, size.width * minOf(segments[index].share, 1.0).toFloat() - gap)
                drawRect(colours[index], Offset(x, 0f), Size(width, size.height))
                x += width + gap
            }
            drawRect(track, Offset(x, 0f), Size(maxOf(0f, size.width - x), size.height))
        }
        if (tick != null) {
            Canvas(Modifier.matchParentSize()) {
                val width = maxOf(10.dp.toPx(), size.height)
                val notch = width * 0.46f
                val inset = size.height / 2
                val centre = (size.width * tick.toFloat()).coerceIn(inset, size.width - inset)
                // It hangs from 3 points above the bar's top edge.
                roundedTriangle(Offset(centre - width / 2, -3.dp.toPx()), Size(width, notch), 1.3.dp.toPx(), marker)
            }
        }
    }
}

/**
 * iOS `RoundedTriangle`: pointing down from its top edge, with corners of [radius]. Drawn as the triangle inset by
 * the radius and stroked round, which rounds each corner by exactly that much.
 */
internal fun DrawScope.roundedTriangle(topLeft: Offset, size: Size, radius: Float, color: Color) {
    val (w, h) = size
    val leg = sqrt(w * w / 4 + h * h)
    val inradius = w * h / (w + 2 * leg)
    // Shrink towards the incentre so each side moves in by the radius.
    val scale = ((inradius - radius) / inradius).coerceAtLeast(0f)
    val centre = Offset(topLeft.x + w / 2, topLeft.y + inradius)
    fun point(x: Float, y: Float) = centre + (Offset(topLeft.x + x, topLeft.y + y) - centre) * scale
    val path = Path().apply {
        val a = point(0f, 0f)
        val b = point(w, 0f)
        val c = point(w / 2, h)
        moveTo(a.x, a.y)
        lineTo(b.x, b.y)
        lineTo(c.x, c.y)
        close()
    }
    drawPath(path, color)
    drawPath(path, color, style = Stroke(width = radius * 2, join = StrokeJoin.Round))
}
