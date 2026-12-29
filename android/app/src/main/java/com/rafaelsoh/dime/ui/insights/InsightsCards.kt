package com.rafaelsoh.dime.ui.insights

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.AccountIcons
import com.rafaelsoh.dime.domain.AccountTotal
import com.rafaelsoh.dime.domain.BarUnit
import com.rafaelsoh.dime.domain.CategorySlice
import com.rafaelsoh.dime.domain.CategoryTotal
import com.rafaelsoh.dime.domain.InsightsDashboard
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsOverview
import com.rafaelsoh.dime.domain.InsightsSide
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.SetAsideItem
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.isNothing
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.theme.DarkDimeColors
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.LightDimeColors
import com.rafaelsoh.dime.ui.theme.LocalDimeColors
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import java.math.BigDecimal
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAccessor
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

// iOS InsightsDashboard's cards and their building blocks.

/** What a card's rows and bars open: a detail sheet's route, or a transaction to edit. */
internal class DashboardActions(
    val onRoute: (InsightsRoute) -> Unit,
    val onEdit: (String) -> Unit,
    /** Picks another card of the top row. */
    val onSide: (InsightsSide) -> Unit = {},
)

/**
 * iOS `InsightsDashboard`: the totals and the chart, then the cards of what the period is made of. Each card opens its
 * sheet, and its rows and bars open theirs. With room for it, they're in two columns that end at about the same height.
 */
@Composable
internal fun InsightsDashboardCards(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    BoxWithConstraints {
        if (maxWidth < TWO_COLUMNS) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Summary(dashboard, state, actions)
                Cards(dashboard, state, actions)
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.weight(1f)) {
                    Summary(dashboard, state, actions)
                    LeadingCards(dashboard, state, actions)
                }
                Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.weight(1f)) { TrailingCards(dashboard, state, actions) }
            }
        }
    }
}

/** 700 for the page, less its 16 at each side. */
private val TWO_COLUMNS = 668.dp

/** Without income tracking every account is spending alone: no top row. */
private val InsightsDashboard.hasTiles get() = income != null || account != null

private fun InsightsDashboard.figures(side: InsightsSide) = if (side == InsightsSide.Income) income ?: spent else spent

/** The totals and the chart, above the other cards. */
@Composable
private fun Summary(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    if (!dashboard.hasTiles) return SpentCard(dashboard, state.formatter, actions)
    BalanceCard(dashboard, state.formatter)
    dashboard.pace?.let { PaceCard(it, state.formatter) }
    Tiles(dashboard, state, actions)
    ChartCard(dashboard, dashboard.side(state.side), state.formatter, actions)
}

@Composable
private fun Cards(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    val side = dashboard.side(state.side)
    if (side == InsightsSide.Transfers) return TransfersCard(dashboard.overview, state)
    // Without the top row, goals and debts sit right under spending.
    if (!dashboard.hasTiles) SetAsideCard(dashboard, state)
    BreakdownCards(dashboard, side, state, actions)
    if (side == InsightsSide.Spent) {
        RecurringCard(dashboard, state, actions)
        if (dashboard.hasTiles) SetAsideCard(dashboard, state)
    }
}

/** On a wide screen, the shorter cards under the totals and the chart. */
@Composable
private fun LeadingCards(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    if (dashboard.side(state.side) != InsightsSide.Spent) return
    // Without the accounts card the other column is short, so recurring charges go there instead.
    if (dashboard.spent.accounts.size > 1) RecurringCard(dashboard, state, actions)
    SetAsideCard(dashboard, state)
}

/** On a wide screen, what the period is made of, beside the totals. */
@Composable
private fun TrailingCards(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    val side = dashboard.side(state.side)
    if (side == InsightsSide.Transfers) return TransfersCard(dashboard.overview, state)
    BreakdownCards(dashboard, side, state, actions)
    if (side == InsightsSide.Spent && dashboard.spent.accounts.size <= 1) RecurringCard(dashboard, state, actions)
}

/** What spending or income is made of: its categories, accounts and largest transactions. */
@Composable
private fun BreakdownCards(dashboard: InsightsDashboard, side: InsightsSide, state: InsightsState, actions: DashboardActions) {
    val figures = dashboard.figures(side)
    val income = side == InsightsSide.Income
    if (figures.categories.isNotEmpty()) CategoriesCard(figures.categories, income, state, actions)
    // Only worth a card once it's spread over more than one account.
    if (figures.accounts.size > 1) AccountsCard(figures.accounts, income, state, actions)
    if (figures.largest.isNotEmpty()) {
        InsightsCard(onClick = { actions.onRoute(InsightsRoute.Largest(income)) }) {
            CardTitle(t(if (income) "Largest income" else "Largest expenses"), Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 10.dp))
            figures.largest.forEach { InsightsTransactionRow(it, dayMonth(it, state), state, actions.onEdit, Modifier.padding(horizontal = 6.dp)) }
        }
    }
}

/**
 * iOS `InsightsCard`: a rounded card in the settings colour. The default [padding] is for a card of rows. With
 * [onClick] it's iOS's `InsightsTappableCard`: it dims and shrinks a little while pressed, and rows inside keep
 * their own taps.
 */
@Composable
internal fun InsightsCard(padding: PaddingValues = PaddingValues(bottom = 10.dp), onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.98f else 1f, tween(150), label = "card press")
    val pressTint = Dime.colors.primaryText.copy(alpha = 0.05f)
    Column(
        content = content,
        modifier = Modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .fillMaxWidth()
            .background(Dime.colors.settings, shape)
            .then(
                if (onClick == null) Modifier
                else Modifier
                    .clip(shape)
                    .clickable(interactionSource = interaction, indication = null, role = Role.Button, onClick = onClick)
                    .drawWithContent {
                        drawContent()
                        if (pressed) drawRect(pressTint)
                    },
            )
            .padding(padding),
    )
}

/** iOS `InsightsCardTitle`. */
@Composable
internal fun CardTitle(title: String, modifier: Modifier = Modifier) = Text(
    title,
    style = appFont(15, FontWeight.SemiBold),
    color = Dime.colors.subtitleText,
    maxLines = 1,
    overflow = TextOverflow.Ellipsis,
    modifier = modifier.semantics { heading() },
)

/** One line that shrinks to [least] of its size before it's cut short (iOS `minimumScaleFactor`). */
@Composable
internal fun FitText(text: String, style: TextStyle, color: Color, modifier: Modifier = Modifier, least: Float = 0.7f) = BasicText(
    text,
    style = style.copy(color = color),
    maxLines = 1,
    overflow = TextOverflow.Ellipsis,
    autoSize = TextAutoSize.StepBased(minFontSize = style.fontSize * least, maxFontSize = style.fontSize),
    modifier = modifier,
)

/** iOS `InsightsAmountText`: the number with its sign and currency symbol in grey, placed as the locale writes it. */
@Composable
internal fun InsightsAmountText(amount: BigDecimal, formatter: InsightsFormatter, size: Int, weight: FontWeight, modifier: Modifier = Modifier, sign: String = "") {
    val colors = Dime.colors
    BasicText(
        buildAnnotatedString {
            withStyle(SpanStyle(color = colors.subtitleText)) { append(sign + formatter.layout.prefix) }
            withStyle(SpanStyle(color = colors.primaryText)) { append(formatter.number(amount)) }
            withStyle(SpanStyle(color = colors.subtitleText)) { append(formatter.layout.suffix) }
        },
        style = appFont(size, weight),
        maxLines = 1,
        softWrap = false,
        autoSize = TextAutoSize.StepBased(minFontSize = (size * 0.45).sp, maxFontSize = size.sp),
        modifier = modifier.semantics { contentDescription = sign + formatter.string(amount) },
    )
}

/** iOS `InsightsChangeLabel`: an arrow and a percentage, red for more spending and green for less. */
@Composable
internal fun ChangeLabel(percent: Int, modifier: Modifier = Modifier, increaseIsGood: Boolean = false) {
    val tint = if ((percent > 0) == increaseIsGood) Dime.colors.incomeGreen else Dime.colors.alertRed
    Row(verticalAlignment = Alignment.CenterVertically, modifier = modifier) {
        Icon(
            painterResource(R.drawable.ic_sf_arrow_up),
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(11.dp, 13.dp).rotate(if (percent > 0) 0f else 180f),
        )
        Text(" ${abs(percent)}%", style = appFont(15, FontWeight.Medium), color = tint, maxLines = 1)
    }
}

/** iOS `topCard`: spending alone, with its chart, when there's nothing beside it to pick. */
@Composable
private fun SpentCard(dashboard: InsightsDashboard, formatter: InsightsFormatter, actions: DashboardActions) {
    InsightsCard(PaddingValues(16.dp)) {
        CardTitle(t("Spent"))
        InsightsAmountText(dashboard.spent.total.value, formatter, 34, FontWeight.SemiBold, Modifier.padding(top = 4.dp))
        ConversionNote(dashboard.spent.total.report)
        sidePill(dashboard, InsightsSide.Spent, compact = false)?.let { InsightsPill(it, Modifier.padding(top = 8.dp)) }
        SideBarChart(dashboard, InsightsSide.Spent, formatter, actions, Modifier.padding(top = 20.dp))
    }
}

/** Spending's or income's bars. */
@Composable
private fun SideBarChart(dashboard: InsightsDashboard, side: InsightsSide, formatter: InsightsFormatter, actions: DashboardActions, modifier: Modifier = Modifier) {
    val figures = dashboard.figures(side)
    val income = side == InsightsSide.Income
    InsightsBarChart(
        figures.bars,
        figures.average,
        formatter,
        modifier,
        emptyText = t(if (income) "No income this period" else if (dashboard.isCurrent) "Nothing spent yet" else "No spending in this period"),
        title = chartTitle(side, dashboard.period.barUnit),
        note = figures.projection?.let { t("~%@ forecasted", formatter.rounded(it)) },
        showsValues = dashboard.period.showsBarValues,
        onSelect = { actions.onRoute(InsightsRoute.Bucket(it.start, income)) },
    )
}

/** What each bar is, above the chart. */
private fun chartTitle(side: InsightsSide, unit: BarUnit) = when (side) {
    InsightsSide.Spent -> when (unit) {
        BarUnit.Day -> t("Spent each day")
        BarUnit.Week -> t("Spent each week")
        BarUnit.Month -> t("Spent each month")
        BarUnit.Year -> t("Spent each year")
    }
    InsightsSide.Income -> when (unit) {
        BarUnit.Day -> t("Income each day")
        BarUnit.Week -> t("Income each week")
        BarUnit.Month -> t("Income each month")
        BarUnit.Year -> t("Income each year")
    }
    InsightsSide.Transfers -> when (unit) {
        BarUnit.Day -> t("Transfers each day")
        BarUnit.Week -> t("Transfers each week")
        BarUnit.Month -> t("Transfers each month")
        BarUnit.Year -> t("Transfers each year")
    }
}

@Composable
private fun ChartCard(dashboard: InsightsDashboard, side: InsightsSide, formatter: InsightsFormatter, actions: DashboardActions) {
    InsightsCard(PaddingValues(16.dp)) {
        // Each side's chart comes in afresh.
        key(side) {
            if (side == InsightsSide.Transfers) {
                CardTitle(chartTitle(side, dashboard.period.barUnit), Modifier.padding(bottom = 14.dp))
                InsightsSplitChart(dashboard.overview.transfersIn, dashboard.overview.transfersOut, formatter, t("No transfers in this period"))
            } else {
                SideBarChart(dashboard, side, formatter, actions)
                ConversionNote(dashboard.figures(side).total.report, Modifier.padding(top = 4.dp))
            }
        }
    }
}

/**
 * iOS `netWorthRow` and `balanceRow`: one account's balance, or every account's together, with how it moved through the
 * period beside it.
 */
@Composable
private fun BalanceCard(dashboard: InsightsDashboard, formatter: InsightsFormatter) {
    val overview = dashboard.overview
    val slots = dashboard.period.dataDates.size + 1
    // Before a period's middle, its line starts halfway through the last one, so it isn't a stub at the left edge.
    val leads = dashboard.isCurrent && overview.previousLine.size > 2 && (overview.line.size - 1) * 2 < slots - 1
    val lead = if (leads) overview.previousLine.drop((overview.previousLine.size - 1) / 2) else emptyList()
    val pill = if (dashboard.account == null) netPill(dashboard, formatter) else balancePill(dashboard, formatter)

    InsightsCard(PaddingValues(16.dp)) {
        BesideText(
            text = {
                Column(Modifier.semantics(mergeDescendants = true) {}) {
                    CardTitle(t(if (dashboard.account == null) "Net worth" else "Balance"))
                    InsightsAmountText(overview.endBalance.abs(), formatter, 28, FontWeight.SemiBold, Modifier.padding(top = 4.dp), sign = signOf(overview.endBalance, plus = false))
                    pill?.let { InsightsPill(it, Modifier.padding(top = 8.dp)) }
                    // So the balance isn't read as this period's alone.
                    if (!overview.startBalance.isNothing()) {
                        FitText(
                            t("%@ carried over", signOf(overview.startBalance, plus = false) + formatter.string(overview.startBalance.abs())),
                            appFont(13, FontWeight.Medium),
                            Dime.colors.subtitleText,
                            Modifier.padding(top = 6.dp),
                        )
                    }
                }
            },
            chart = { InsightsLineChart(lead, dashboard.period.name(), overview.line, slots, Modifier.fillMaxSize()) },
        )
    }
}

/** [text] at its own width, up to leaving 96 for the [chart], which takes the rest of the row at the text's height. */
@Composable
private fun BesideText(text: @Composable () -> Unit, chart: @Composable () -> Unit) {
    Layout(contents = listOf(text, chart), modifier = Modifier.fillMaxWidth()) { (texts, charts), constraints ->
        val gap = 14.dp.roundToPx()
        val words = texts.first().measure(Constraints(maxWidth = (constraints.maxWidth - gap - 96.dp.roundToPx()).coerceAtLeast(0)))
        val line = charts.first().measure(Constraints.fixed((constraints.maxWidth - gap - words.width).coerceAtLeast(0), words.height))
        layout(constraints.maxWidth, words.height) {
            words.placeRelative(0, 0)
            line.placeRelative(constraints.maxWidth - line.width, 0)
        }
    }
}

private class Tile(val side: InsightsSide, val title: String, val amount: BigDecimal, val sign: String = "")

/** iOS `tileRow`: spending, income, and one account's transfers. The picked one is what the chart and cards below show. */
@Composable
private fun Tiles(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    val tiles = buildList {
        add(Tile(InsightsSide.Spent, t("Spent"), dashboard.spent.total.value))
        dashboard.income?.let { add(Tile(InsightsSide.Income, t("Income"), it.total.value)) }
        if (dashboard.overview.transfers.isNotEmpty()) {
            val moved = dashboard.overview.transfersNet
            add(Tile(InsightsSide.Transfers, t("Transfers"), moved.abs(), signOf(moved, plus = true)))
        }
    }
    // A lone Spent card picks nothing.
    if (tiles.size < 2) return
    val compact = tiles.size > 2
    val selected = dashboard.side(state.side)
    val haptics = LocalHapticFeedback.current
    // Three across has no room for cents.
    val formatter = if (compact) state.formatter(showCents = false) else state.formatter
    Row(
        horizontalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 12.dp),
        modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Max).selectableGroup(),
    ) {
        tiles.forEach { tile ->
            TileCard(tile, tile.side == selected, sidePill(dashboard, tile.side, compact), compact, formatter, Modifier.weight(1f).fillMaxHeight()) {
                if (tile.side != selected) {
                    haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    actions.onSide(tile.side)
                }
            }
        }
    }
}

/**
 * The picked tile is inverted: filled with the text colour, its contents drawn as in the other appearance, so its pill's
 * green or red still reads. Both looks are laid out, and picking a tile fades between them.
 */
@Composable
private fun TileCard(tile: Tile, selected: Boolean, pill: Pill?, compact: Boolean, formatter: InsightsFormatter, modifier: Modifier, onClick: () -> Unit) {
    val colors = Dime.colors
    val shape = RoundedCornerShape(if (compact) 20.dp else 22.dp)
    val fade by animateFloatAsState(if (selected) 1f else 0f, tween(200), label = "tile")
    val content: @Composable (Color, Color, Modifier) -> Unit = { background, title, look ->
        Column(look.fillMaxSize().background(background, shape).padding(if (compact) 12.dp else 16.dp)) {
            FitText(tile.title, appFont(15, FontWeight.SemiBold), title)
            InsightsAmountText(tile.amount, formatter, if (compact) 20 else 22, FontWeight.SemiBold, Modifier.padding(top = 2.dp), sign = tile.sign)
            if (pill != null) {
                Spacer(Modifier.weight(1f))
                InsightsPill(pill, Modifier.padding(top = 8.dp))
            }
        }
    }
    Box(
        modifier
            .clip(shape)
            .selectable(selected, interactionSource = null, indication = null, role = Role.Tab, onClick = onClick),
    ) {
        content(colors.settings, colors.subtitleText, Modifier)
        CompositionLocalProvider(LocalDimeColors provides if (colors.isDark) LightDimeColors else DarkDimeColors) {
            content(colors.primaryText, Dime.colors.primaryText, Modifier.graphicsLayer { alpha = fade }.clearAndSetSemantics {})
        }
    }
}

// Pills

internal enum class PillTone { Good, Bad, Neutral }

/** A pill's words, after an [icon], turned upside down when [flipped]. [spoken] is read in place of arrows and figures. */
internal class Pill(val text: String, val tone: PillTone, @param:DrawableRes val icon: Int? = null, val flipped: Boolean = false, val spoken: String = text)

/** iOS `InsightsPill`: a change or a state under a total, in a capsule of its own colour. */
@Composable
internal fun InsightsPill(pill: Pill, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    val colour = when (pill.tone) {
        PillTone.Good -> colors.incomeGreen
        PillTone.Bad -> colors.alertRed
        PillTone.Neutral -> colors.subtitleText
    }
    val background = if (pill.tone == PillTone.Neutral) colors.primaryText.copy(alpha = if (colors.isDark) 0.1f else 0.06f) else colour.copy(alpha = if (colors.isDark) 0.16f else 0.12f)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        modifier = modifier
            .background(background, CircleShape)
            .heightIn(min = 26.dp)
            .padding(horizontal = 9.dp, vertical = 4.dp)
            .clearAndSetSemantics { contentDescription = pill.spoken },
    ) {
        pill.icon?.let { Icon(painterResource(it), contentDescription = null, tint = colour, modifier = Modifier.size(11.sp.scaled()).rotate(if (pill.flipped) 180f else 0f)) }
        BasicText(
            pill.text,
            style = appFont(13, FontWeight.SemiBold).copy(color = colour),
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(minFontSize = 9.sp, maxFontSize = 13.sp),
        )
    }
}

private fun signOf(amount: BigDecimal, plus: Boolean) = when {
    amount.isNothing() -> ""
    amount.signum() < 0 -> "−"
    else -> if (plus) "+" else ""
}

private fun InsightsFormatter.signed(amount: BigDecimal) = signOf(amount, plus = true) + string(amount.abs())

/** Up or down on the last period, coloured by whether that's good, or grey when it's neither; null with nothing to compare. */
private fun sidePill(dashboard: InsightsDashboard, side: InsightsSide, compact: Boolean): Pill? {
    val change = if (side == InsightsSide.Transfers) {
        val before = dashboard.overview.previousTransfersNet?.takeUnless { it.isNothing() } ?: return null
        val moved = dashboard.overview.transfersNet
        if (moved.isNothing()) return null
        ((moved - before).toDouble() / before.abs().toDouble())
    } else {
        dashboard.figures(side).change ?: return null
    }
    val percent = (change * 100).roundToInt()
    val previous = dashboard.period.shifted(-1).name()
    if (percent == 0) return Pill(if (compact) t("No change") else t("Same as %@", previous), PillTone.Neutral)
    val up = percent > 0
    val figure = "${abs(percent)}%"
    val comparison = t("vs %@", previous)
    return Pill(
        text = if (compact) figure else "$figure $comparison",
        // Moving money isn't good or bad.
        tone = if (side == InsightsSide.Transfers) PillTone.Neutral else if (up == (side == InsightsSide.Income)) PillTone.Good else PillTone.Bad,
        icon = R.drawable.ic_sf_arrow_up,
        flipped = !up,
        spoken = t(if (up) "up %lld percent" else "down %lld percent", abs(percent)) + " " + comparison,
    )
}

/** The period's income less its spending: green when more came in, red when more went out. */
private fun netPill(dashboard: InsightsDashboard, formatter: InsightsFormatter): Pill? {
    val nothing = dashboard.spent.total.value.isNothing() && dashboard.income?.total?.value?.isNothing() != false
    if (nothing) return null
    val net = dashboard.net
    if (net.isNothing()) return Pill(t("No change"), PillTone.Neutral)
    return Pill(periodChange(formatter.signed(net), dashboard), if (net.signum() > 0) PillTone.Good else PillTone.Bad)
}

/** What the balance moved by: green when it grew, plain when it fell, as spending is expected to. */
private fun balancePill(dashboard: InsightsDashboard, formatter: InsightsFormatter): Pill {
    val moved = dashboard.overview.endBalance - dashboard.overview.startBalance
    if (moved.isNothing()) return Pill(t("No change"), PillTone.Neutral)
    return Pill(periodChange(formatter.signed(moved), dashboard), if (moved.signum() > 0) PillTone.Good else PillTone.Neutral)
}

/** "+$120.00 this month", or "in Nov" for a period that's over. */
private fun periodChange(amount: String, dashboard: InsightsDashboard): String = when {
    dashboard.period.timeFrame == InsightsTimeFrame.Custom -> t("%@ in this range", amount)
    !dashboard.isCurrent -> t("%@ in %@", amount, dashboard.period.name())
    else -> when (dashboard.period.timeFrame) {
        InsightsTimeFrame.Week -> t("%@ this week", amount)
        InsightsTimeFrame.Quarter -> t("%@ this quarter", amount)
        InsightsTimeFrame.Year -> t("%@ this year", amount)
        else -> t("%@ this month", amount)
    }
}

// Goals, debts and transfers

/** iOS `setAsideCard`: what went into goals and debts, as a share of income, then each one that moved forward. */
@Composable
private fun SetAsideCard(dashboard: InsightsDashboard, state: InsightsState) {
    val setAside = dashboard.setAside ?: return
    val income = dashboard.income?.total?.value ?: BigDecimal.ZERO
    InsightsCard {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 9.dp).semantics(mergeDescendants = true) {}) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CardTitle(setAside.title, Modifier.alignByBaseline())
                Spacer(Modifier.weight(1f))
                // Only beside income that covers it: a share of nothing, or of less than went in, says nothing.
                if (income.signum() > 0 && setAside.total <= income) {
                    Text(
                        t("%lld%% of income", (setAside.total.toDouble() / income.toDouble() * 100).roundToInt()),
                        style = appFont(15, FontWeight.Medium),
                        color = Dime.colors.subtitleText,
                        maxLines = 1,
                        modifier = Modifier.alignByBaseline(),
                    )
                }
            }
            InsightsAmountText(setAside.total, state.formatter, 22, FontWeight.SemiBold)
        }
        setAside.items.forEach { SavingsRow(it, state) }
    }
}

/** iOS `InsightsSavingsRow`: a goal's or debt's icon in a ring of how far along it got, where it stood, and what went in. */
@Composable
private fun SavingsRow(item: SetAsideItem, state: InsightsState) {
    val colors = Dime.colors
    // What's saved or owed is in its own currency; what moved this period is in the main one.
    val status = item.status(InsightsFormatter(item.account.currency(state.options.currency), state.options.showCents))
    IconRow(
        spoken = "${item.account.name}, ${state.formatter.string(item.amount)}, $status",
        icon = { side ->
            ProgressRing(item.progress.share, if (item.done || item.account.kind == AccountKind.Goal) colors.incomeGreen else colors.primaryText, side) {
                AccountIcon(item.account.icon, if (item.done) colors.incomeGreen else colors.primaryText, size = side * 0.4f)
            }
        },
        title = item.account.name,
        subtitle = status,
        subtitleStyle = if (item.done) appFont(15, FontWeight.SemiBold).copy(color = colors.incomeGreen) else null,
    ) { InsightsAmountText(item.amount, state.formatter, 17, FontWeight.Medium) }
}

/** iOS `InsightsProgressRing`: [ArcRing]'s open ring, small, around an icon. */
@Composable
private fun ProgressRing(share: Float, colour: Color, side: Dp, icon: @Composable () -> Unit) {
    val track = Dime.colors.primaryText.copy(alpha = 0.12f)
    Box(contentAlignment = Alignment.Center, modifier = Modifier.size(side)) {
        Canvas(Modifier.matchParentSize()) {
            val line = maxOf(3.dp.toPx(), size.width * 0.1f)
            val diameter = size.width - line
            val sweep = 360 * 0.7f
            val start = 90 + (360 - sweep) / 2
            // The round ends reach past the arc's own, so it stops short of them.
            val cap = (line / 2 / (Math.PI * diameter) * 360).toFloat()
            fun arc(color: Color, from: Float, length: Float, round: Boolean) = drawArc(
                color, from, length, useCenter = false, topLeft = Offset(line / 2, line / 2), size = Size(diameter, diameter),
                style = Stroke(line, cap = if (round) StrokeCap.Round else StrokeCap.Butt),
            )
            // Rounded only at the ring's two outer ends: each part is drawn whole and clipped to its stretch.
            val filled = share.coerceIn(0f, 1f) * sweep
            val gap = (1.5.dp.toPx() / (Math.PI * diameter) * 360).toFloat()
            fun stretch(from: Float, to: Float, color: Color) {
                val wedge = Path().apply {
                    moveTo(center.x, center.y)
                    arcTo(Rect(Offset.Zero, size).inflate(line), start + from, to - from, false)
                    close()
                }
                clipPath(wedge) { arc(color, start + cap, sweep - cap * 2, round = true) }
            }
            val full = filled >= sweep - 0.01f
            if (!full) stretch(if (filled > 0) filled + gap / 2 else 0f, sweep, track)
            if (filled > 0) stretch(0f, if (full) sweep else maxOf(0.1f, filled - gap / 2), colour)
        }
        icon()
    }
}

/** iOS `transfersCard`: each transfer in or out of the account, newest first, with the account on its other side. */
@Composable
private fun TransfersCard(overview: InsightsOverview, state: InsightsState) {
    val colors = Dime.colors
    InsightsCard {
        CardTitle(t("Transfers"), Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 6.dp))
        overview.transfers.take(20).forEach { transfer ->
            val other = state.accounts.firstOrNull { it.id == transfer.otherId }
            val title = if (other == null) t("Transfer") else t(if (transfer.amount.signum() > 0) "From %@" else "To %@", other.name)
            val amount = state.formatter.signed(transfer.amount)
            val day = dayMonth(transfer.day)
            IconRow(
                spoken = "$title, $day, $amount",
                icon = { side ->
                    Box(contentAlignment = Alignment.Center, modifier = Modifier.size(side).background(colors.primaryText.copy(alpha = 0.06f), RoundedCornerShape(12.dp))) {
                        if (other != null) AccountIcon(other.icon, colors.primaryText, size = side * 0.42f)
                        else Icon(painterResource(R.drawable.ic_sf_arrow_left_arrow_right), null, tint = colors.primaryText, modifier = Modifier.size(side * 0.42f))
                    }
                },
                title = title,
                subtitle = day,
            ) {
                Text(
                    amount,
                    style = appFont(17, FontWeight.Medium).copy(fontFeatureSettings = "tnum"),
                    color = if (transfer.amount.signum() > 0) colors.incomeGreen else colors.primaryText,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun CategoriesCard(categories: List<CategoryTotal>, income: Boolean, state: InsightsState, actions: DashboardActions) {
    InsightsCard(onClick = { actions.onRoute(InsightsRoute.AllCategories(income)) }) {
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 13.dp),
        ) {
            CardTitle(t(if (income) "Income by category" else "Spending by category"))
            ShareBar(categories.map { it.share to state.colour(it.slice) })
        }
        categories.take(3).forEach { total -> CategoryRow(total, state) { actions.onRoute(InsightsRoute.Category(total.slice)) } }
    }
}

/**
 * Laid out like the categories, in greys: the card opens the breakdown, a row opens that account. The breakdown is
 * spending's, so income's card doesn't open one.
 */
@Composable
private fun AccountsCard(accounts: List<AccountTotal>, income: Boolean, state: InsightsState, actions: DashboardActions) {
    InsightsCard(onClick = if (income) null else ({ actions.onRoute(InsightsRoute.AllAccounts) })) {
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 13.dp),
        ) {
            CardTitle(t(if (income) "Income by account" else "Spending by account"))
            ShareBar(accounts.map { it.share to it.shade() })
        }
        accounts.take(3).forEach { total -> AccountRow(total, state, income, if (income) null else ({ actions.onRoute(InsightsRoute.Account(total.accountId)) })) }
    }
}

/** A category's colour: green for income, grey without a category. */
@Composable
internal fun InsightsState.colour(slice: CategorySlice): Color = when {
    slice.income -> Dime.colors.incomeGreen
    else -> hexColor(category(slice.categoryId)?.colour ?: UNCATEGORISED_COLOUR)
}

/** iOS `InsightsAccountShade`: the account's grey. */
@Composable
internal fun AccountTotal.shade(): Color = level(Dime.colors.isDark).let { Color(it, it, it) }

/** iOS `InsightsShareBar`: each share of spending as a segment of one capsule. */
@Composable
private fun ShareBar(segments: List<Pair<Double, Color>>) {
    val shown = segments.filter { it.first >= 0.01 }
    val shownTotal = shown.sumOf { it.first }.coerceAtLeast(0.0001)
    Canvas(Modifier.fillMaxWidth().height(14.dp).clip(RoundedCornerShape(7.dp))) {
        val spacing = 2.dp.toPx()
        val available = size.width - spacing * (shown.size - 1).coerceAtLeast(0)
        var x = 0f
        shown.forEach { (share, colour) ->
            val width = max(6.dp.toPx(), available * (share / shownTotal).toFloat())
            drawRect(colour, Offset(x, 0f), Size(width, size.height))
            x += width + spacing
        }
    }
}

/** iOS `InsightsAccountTile`: the account's icon on its grey, the size and shape of a category's emoji tile. */
@Composable
internal fun AccountTile(total: AccountTotal, state: InsightsState, side: Dp, large: Boolean = false) {
    val level = total.level(Dime.colors.isDark)
    val account = state.accounts.firstOrNull { it.id == total.accountId }
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(side).background(Color(level, level, level), RoundedCornerShape(if (large) 18.dp else 12.dp)),
    ) {
        AccountIcon(account?.icon ?: AccountIcons.DEFAULT, if (level > 0.55f) Color.Black else Color.White, size = if (large) 24.dp else side * 0.42f)
    }
}

/**
 * iOS `InsightsIconRow`: an icon tile as tall as the two lines beside it, at any text size, then an amount. The row
 * reads as [spoken].
 */
@Composable
internal fun IconRow(
    spoken: String,
    icon: @Composable (Dp) -> Unit,
    title: String,
    subtitle: String,
    subtitleStyle: TextStyle? = null,
    onClick: (() -> Unit)? = null,
    trailing: @Composable () -> Unit,
) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .then(if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick))
            .semantics(mergeDescendants = true) { contentDescription = spoken }
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .defaultMinSize(minHeight = 44.dp),
    ) {
        icon(44.sp.scaled())
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f).clearAndSetSemantics {}) {
            FitText(title, appFont(17, FontWeight.Medium), colors.primaryText, least = 0.8f)
            FitText(subtitle, subtitleStyle ?: appFont(15), subtitleStyle?.color ?: colors.subtitleText, least = 0.75f)
        }
        Box(Modifier.clearAndSetSemantics {}) { trailing() }
    }
}

/** iOS `InsightsAccountRow`: an account's share of spending or income, laid out like a category row with its grey for a tile. */
@Composable
internal fun AccountRow(total: AccountTotal, state: InsightsState, income: Boolean = false, onClick: (() -> Unit)?) {
    val name = state.accountName(total.accountId)
    val amount = state.formatter.string(total.amount)
    IconRow(
        spoken = if (income) t("%@, %@, %lld percent of income", name, amount, total.percent) else t("%@, %@, %lld percent of spending", name, amount, total.percent),
        icon = { AccountTile(total, state, it) },
        title = name,
        subtitle = if (income) t("%lld%% of income", total.percent) else t("%lld%% of spending", total.percent),
        onClick = onClick,
    ) { InsightsAmountText(total.amount, state.formatter, 17, FontWeight.Medium) }
}

internal fun InsightsState.accountName(id: String) = accounts.firstOrNull { it.id == id }?.name ?: t("Main")

/** iOS `InsightsCategoryRow`: a category's tile, name, share of spending or income, and total. */
@Composable
internal fun CategoryRow(total: CategoryTotal, state: InsightsState, onClick: () -> Unit) {
    val category = state.category(total.slice.categoryId)
    val name = category?.name ?: t("No Category")
    val amount = state.formatter.string(total.amount)
    val income = total.slice.income
    IconRow(
        spoken = if (income) t("%@, %@, %lld percent of income", name, amount, total.percent) else t("%@, %@, %lld percent of spending", name, amount, total.percent),
        icon = { CategoryIcon(category, income, Modifier.size(it)) },
        title = name,
        subtitle = if (income) t("%lld%% of income", total.percent) else t("%lld%% of spending", total.percent),
        onClick = onClick,
    ) { InsightsAmountText(total.amount, state.formatter, 17, FontWeight.Medium) }
}

@Composable
private fun RecurringCard(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    if (dashboard.recurring.isEmpty()) return
    val colors = Dime.colors
    val formatter = state.formatter
    val monthly = dashboard.recurring.fold(BigDecimal.ZERO) { sum, charge -> sum + charge.monthly }
    InsightsCard(onClick = { actions.onRoute(InsightsRoute.Recurring) }) {
        Column(
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 10.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CardTitle(t("Recurring"), Modifier.alignByBaseline())
                Spacer(Modifier.weight(1f))
                Text(
                    t("%@/year", formatter.rounded(monthly * BigDecimal(12))),
                    style = appFont(15, FontWeight.Medium),
                    color = colors.subtitleText,
                    maxLines = 1,
                    modifier = Modifier.alignByBaseline(),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                InsightsAmountText(monthly, formatter, 22, FontWeight.SemiBold, Modifier.alignByBaseline())
                Text(t("/month"), style = appFont(17, FontWeight.Medium), color = colors.subtitleText, maxLines = 1, modifier = Modifier.alignByBaseline())
            }
            state.insights?.let { ConversionNote(it.report(dashboard.recurring)) }
        }
        dashboard.recurring.take(3).forEach { InsightsTransactionRow(it.transaction, it.due(state.today), state, actions.onEdit, Modifier.padding(horizontal = 6.dp)) }
    }
}

/** iOS `InsightsLogRow`: a transaction with a date or due day under it. Tapping it edits it. */
@Composable
internal fun InsightsTransactionRow(transaction: Transaction, subtitle: String, state: InsightsState, onEdit: (String) -> Unit, modifier: Modifier = Modifier) {
    val options = state.options
    TransactionRow(
        title = transaction.displayTitle(null),
        subtitle = subtitle,
        amount = transaction.amountText(options.showCents, options.showSign, neutral = false),
        amountColor = if (transaction.income) Dime.colors.incomeGreen else Dime.colors.primaryText,
        convertedAmount = transaction.convertedAmountText(state.converter, options.showCents),
        icon = { CategoryIcon(state.category(transaction.categoryId), transaction.income) },
        repeating = transaction.repeat != null,
        onClick = { onEdit(transaction.id) },
        modifier = modifier,
    )
}

internal fun InsightsState.category(id: String?) = id?.let { categories[it] }

/** iOS's "d MMM" subtitle, upper-cased: "26 NOV". */
internal fun dayMonth(transaction: Transaction, state: InsightsState): String =
    dayMonth(transaction.date.atZone(state.zone)).uppercase()

internal fun dayMonth(day: TemporalAccessor): String = DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()).format(day)
