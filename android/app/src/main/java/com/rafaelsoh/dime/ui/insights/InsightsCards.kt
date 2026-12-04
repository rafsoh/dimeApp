package com.rafaelsoh.dime.ui.insights

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.AccountIcons
import com.rafaelsoh.dime.domain.AccountTotal
import com.rafaelsoh.dime.domain.CategorySlice
import com.rafaelsoh.dime.domain.CategoryTotal
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.ui.account.AccountIcon
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import com.rafaelsoh.dime.domain.InsightsDashboard
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import java.math.BigDecimal
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max

// iOS InsightsDashboard's cards and their building blocks.

/** What a card's rows and bars open: a detail sheet's route, or a transaction to edit. */
internal class DashboardActions(
    val onRoute: (InsightsRoute) -> Unit,
    val onEdit: (String) -> Unit,
)

/** iOS `InsightsDashboard`: each card opens its sheet, and its rows and bars open theirs. */
@Composable
internal fun InsightsDashboardCards(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SpentCard(dashboard, state.formatter, actions)
        if (dashboard.showsCashFlow) CashFlowCard(dashboard, state.formatter) { actions.onRoute(InsightsRoute.CashFlow) }
        if (dashboard.categories.isNotEmpty()) CategoriesCard(dashboard.categories, state, actions)
        // Only worth a card once spending is spread over more than one account.
        if (dashboard.accounts.size > 1) AccountsCard(dashboard.accounts, state, actions)
        if (dashboard.largest.isNotEmpty()) {
            InsightsCard(onClick = { actions.onRoute(InsightsRoute.Largest) }) {
                CardTitle(t("Largest expenses"), Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 10.dp))
                dashboard.largest.forEach { InsightsTransactionRow(it, dayMonth(it, state), state, actions.onEdit, Modifier.padding(horizontal = 6.dp)) }
            }
        }
        if (dashboard.recurring.isNotEmpty()) RecurringCard(dashboard, state, actions)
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
    modifier = modifier.semantics { heading() },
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
        autoSize = TextAutoSize.StepBased(minFontSize = (size * 0.6).sp, maxFontSize = size.sp),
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

/** Pace and comparison share a footer row; either one alone sits beside the title instead. */
@Composable
private fun SpentCard(dashboard: InsightsDashboard, formatter: InsightsFormatter, actions: DashboardActions) {
    val summary = dashboard.projection?.let { t("~%@ forecasted", formatter.rounded(it.amount)) }
        ?: t("No spending in this period").takeIf { dashboard.spent.value.signum() == 0 }
    val change = dashboard.changePercent
    val hasFooter = summary != null && change != null
    val labels: @Composable RowScope.() -> Unit = {
        if (summary != null) {
            Text(summary, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, maxLines = 1, modifier = Modifier.alignByBaseline())
        }
        if (hasFooter) Spacer(Modifier.weight(1f))
        if (change != null) ChangeLabel(change, Modifier.alignByBaseline())
    }

    InsightsCard(PaddingValues(16.dp)) {
        Column {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CardTitle(t("Spent"), Modifier.alignByBaseline())
                    Spacer(Modifier.weight(1f))
                    if (!hasFooter) labels()
                }
                InsightsAmountText(dashboard.spent.value, formatter, 34, FontWeight.SemiBold)
                ConversionNote(dashboard.spent.report)
            }
            InsightsBarChart(
                dashboard.buckets,
                dashboard.period.timeFrame,
                dashboard.average,
                formatter,
                Modifier.padding(top = 12.dp),
                onSelect = { actions.onRoute(InsightsRoute.Bucket(it.start)) },
            )
            if (hasFooter) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 14.dp), content = labels)
        }
    }
}

@Composable
private fun CashFlowCard(dashboard: InsightsDashboard, formatter: InsightsFormatter, onClick: () -> Unit) {
    val net = dashboard.net
    InsightsCard(PaddingValues(16.dp), onClick) {
        Column {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CashFlowFigure(t("Income"), dashboard.income, "", formatter)
                CashFlowFigure(t("Net"), net.abs(), if (net.signum() < 0) "−" else "+", formatter)
            }
            dashboard.cashFlow?.let { cashFlow ->
                InsightsCashFlowChart(cashFlow.points, if (cashFlow.usesPeriods) cashFlow.points.lastIndex else null, Modifier.padding(top = 12.dp))
            }
        }
    }
}

@Composable
private fun RowScope.CashFlowFigure(title: String, amount: BigDecimal, sign: String, formatter: InsightsFormatter) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
        CardTitle(title)
        InsightsAmountText(amount, formatter, 22, FontWeight.SemiBold, sign = sign)
    }
}

@Composable
private fun CategoriesCard(categories: List<CategoryTotal>, state: InsightsState, actions: DashboardActions) {
    InsightsCard(onClick = { actions.onRoute(InsightsRoute.AllCategories) }) {
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 13.dp),
        ) {
            CardTitle(t("Top categories"))
            ShareBar(categories.map { it.share to state.colour(it.slice) })
        }
        categories.take(3).forEach { total -> CategoryRow(total, state) { actions.onRoute(InsightsRoute.Category(total.slice)) } }
    }
}

/** Laid out like Top categories, in greys: the card opens the breakdown, a row opens that account. */
@Composable
private fun AccountsCard(accounts: List<AccountTotal>, state: InsightsState, actions: DashboardActions) {
    InsightsCard(onClick = { actions.onRoute(InsightsRoute.AllAccounts) }) {
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 13.dp),
        ) {
            CardTitle(t("Spending by account"))
            ShareBar(accounts.map { it.share to it.shade() })
        }
        accounts.take(3).forEach { total -> AccountRow(total, state) { actions.onRoute(InsightsRoute.Account(total.accountId)) } }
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
internal fun AccountTile(total: AccountTotal, state: InsightsState, large: Boolean = false) {
    val level = total.level(Dime.colors.isDark)
    val account = state.accounts.firstOrNull { it.id == total.accountId }
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(if (large) 50.dp else 41.dp).background(Color(level, level, level), RoundedCornerShape(if (large) 18.dp else 12.dp)),
    ) {
        AccountIcon(account?.icon ?: AccountIcons.DEFAULT, if (level > 0.55f) Color.Black else Color.White, size = if (large) 24.dp else 18.dp)
    }
}

/** iOS `InsightsAccountRow`: an account's spending, laid out like a category row with its grey for a tile. */
@Composable
internal fun AccountRow(total: AccountTotal, state: InsightsState, onClick: () -> Unit) {
    val colors = Dime.colors
    val name = state.accountName(total.accountId)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = "$name, ${state.formatter.string(total.amount)}, ${total.percent} percent of spending" }
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .defaultMinSize(minHeight = 52.dp),
    ) {
        AccountTile(total, state)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f)) {
            Text(name, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1)
            Text(t("%lld%% of spending", total.percent), style = appFont(15), color = colors.subtitleText, maxLines = 1)
        }
        InsightsAmountText(total.amount, state.formatter, 17, FontWeight.Medium, Modifier.widthIn(min = 8.dp))
    }
}

internal fun InsightsState.accountName(id: String) = accounts.firstOrNull { it.id == id }?.name ?: t("Main")

/** iOS `InsightsCategoryRow`: a category's tile, name, share of spending and total. */
@Composable
internal fun CategoryRow(total: CategoryTotal, state: InsightsState, onClick: () -> Unit) {
    val colors = Dime.colors
    val category = state.category(total.slice.categoryId)
    val name = category?.name ?: t("No Category")
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = t("%@, %@, %lld percent of spending", name, state.formatter.string(total.amount), total.percent) }
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .defaultMinSize(minHeight = 52.dp),
    ) {
        CategoryIcon(category, total.slice.income)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f)) {
            Text(name, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1)
            Text(if (total.slice.income) "${total.percent}% " + t("of income") else t("%lld%% of spending", total.percent), style = appFont(15), color = colors.subtitleText, maxLines = 1)
        }
        InsightsAmountText(total.amount, state.formatter, 17, FontWeight.Medium, Modifier.widthIn(min = 8.dp))
    }
}

@Composable
private fun RecurringCard(dashboard: InsightsDashboard, state: InsightsState, actions: DashboardActions) {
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
    DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()).format(transaction.date.atZone(state.zone)).uppercase()
