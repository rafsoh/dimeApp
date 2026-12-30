package com.rafaelsoh.dime.ui.budget

import com.rafaelsoh.dime.ui.components.DeleteTransactionSheet
import com.rafaelsoh.dime.domain.repeatRole
import android.text.format.DateFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.BudgetSnapshot
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.dayLabel
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.overallAmountWord
import com.rafaelsoh.dime.domain.rolloverSummary
import com.rafaelsoh.dime.domain.rolloverText
import com.rafaelsoh.dime.domain.signedText
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ArcRing
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.arcSegments
import com.rafaelsoh.dime.ui.components.DimePageSheet
import androidx.compose.foundation.layout.wrapContentWidth
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.DayHeader
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.GlassStepperCapsule
import com.rafaelsoh.dime.ui.components.RowAction
import com.rafaelsoh.dime.ui.components.SheetScrim
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.sheetBackground
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.plan.expandsFromHalf
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch
import com.rafaelsoh.dime.domain.BudgetChart
import com.rafaelsoh.dime.domain.CategoryTotal
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.chartLabel
import com.rafaelsoh.dime.ui.insights.IconRow
import com.rafaelsoh.dime.ui.insights.InsightsAmountText
import com.rafaelsoh.dime.ui.insights.InsightsBarChart
import com.rafaelsoh.dime.ui.theme.hexColor
import androidx.compose.foundation.layout.size
import java.math.BigDecimal
import java.util.Date
import java.util.TimeZone
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * iOS `BudgetDetailSheet`: a budget's ring, what rolled over, and the period's transactions, with a stepper back
 * through earlier periods. [onDelete] asks before deleting the budget.
 */
@Composable
internal fun BudgetDetailSheet(detail: BudgetDetail, state: BudgetState, actions: BudgetActions, onDelete: () -> Unit) {
    val colors = Dime.colors
    var deletion by remember { mutableStateOf<Transaction?>(null) }

    DimePageSheet(
        onDismiss = actions::closeDetail,
        expandable = expandsFromHalf(),
        containerColor = colors.sheetBackground,
        bottomBar = {
            val period = detail.card.budget.period.name.lowercase()
            GlassStepperCapsule(
                title = detail.title,
                previousLabel = "Previous $period",
                nextLabel = "Next $period",
                hasPrevious = detail.hasPrevious,
                hasNext = detail.hasNext,
                onStep = { actions.step(detail.offset - it) },
                modifier = Modifier.fillMaxWidth().wrapContentWidth().padding(top = 8.dp, bottom = 12.dp),
                backdrop = colors.sheetBackground,
            )
        },
    ) { close ->
        Column(Modifier.fillMaxSize()) {
            DetailHeader(detail.card.title, close, onEdit = { actions.edit(detail.card.budget) }, onDelete = onDelete)
            Column(
                verticalArrangement = Arrangement.spacedBy(32.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(top = 16.dp, bottom = 24.dp + 64.dp + WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()),
            ) {
                Summary(detail, state)
                val formatter = remember(state.options.currency, state.options.showCents) { InsightsFormatter(state.options.currency, state.options.showCents) }
                if (detail.breakdown.isNotEmpty()) Breakdown(detail.breakdown, state, formatter)
                detail.chart?.let { SpendingChart(it, detail, state, formatter) }
                Transactions(detail, state, actions, ask = { deletion = it })
            }
        }
    }

    deletion?.let { transaction ->
        DeleteTransactionSheet(
            title = t("Delete '%@'?", transaction.displayTitle(null)),
            role = transaction.repeatRole(state.repeating, state.now, state.zone),
            transfer = false,
            onAction = {
                deletion = null
                actions.deleteTransaction(transaction, it)
            },
            onDismiss = { deletion = null },
        )
    }
}

@Composable
private fun DetailHeader(title: String, onClose: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp).fillMaxWidth().height(44.dp)) {
        Row(Modifier.fillMaxWidth()) {
            GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose)
            Spacer(Modifier.weight(1f))
            Box {
                GlassIconButton(R.drawable.ic_sf_ellipsis, "More", { menu = true })
                if (menu) {
                    GlassPopoverMenu(onDismiss = { menu = false }, alignment = Alignment.End) {
                        GlassPopoverRow("Edit Budget", onClick = { menu = false; onEdit() })
                        GlassPopoverRow("Delete Budget", onClick = { menu = false; onDelete() })
                    }
                }
            }
        }
        Text(
            title,
            style = appFont(20, FontWeight.SemiBold),
            color = Dime.colors.primaryText,
            // Without the ellipsis, a name too long for the line wraps out of sight and leaves only its emoji.
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 56.dp).semantics { heading() },
        )
    }
}

/** The ring, how the rollover adds up, and which accounts count. */
@Composable
private fun Summary(detail: BudgetDetail, state: BudgetState) {
    val colors = Dime.colors
    val snapshot = detail.card.snapshot
    val money = state.money
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp)) {
        // The budget's segments fill the arc as far as they've spent, over the track.
        val colours = detail.card.segments.map { it.color() }
        val segments = arcSegments(detail.card.segments.indices.toList(), { detail.card.segments[it].share }, { it.toString() }, { colours[it] }, minimum = 0.005, scale = false)
        ArcRing(segments, showsTrack = true, tick = snapshot.span.elapsed.takeIf { snapshot.showsTick }) {
            BudgetAmountText(snapshot.difference, money, 28)
            Text(snapshot.overallAmountWord(money), style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 1)
            RolloverChip(snapshot, state, Modifier.padding(top = 6.dp))
        }
        snapshot.rolloverSummary(money)?.let {
            Text(it, style = appFont(13, FontWeight.Medium).copy(fontFeatureSettings = "tnum"), color = colors.subtitleText, modifier = Modifier.padding(top = 10.dp))
        }
        ConversionNote(detail.card.figures.spending.report)
        detail.accounts?.let { Text(it, style = appFont(13, FontWeight.Medium), color = colors.subtitleText, modifier = Modifier.padding(top = 6.dp)) }
    }
}

@Composable
private fun Breakdown(totals: List<CategoryTotal>, state: BudgetState, formatter: InsightsFormatter) = Column(Modifier.padding(horizontal = 8.dp)) {
    totals.forEach { total ->
        val category = total.slice.categoryId?.let { state.categories[it] }
        val name = category?.name ?: t("No Category")
        IconRow(
            spoken = t("%@, %@, %lld percent of spending", name, formatter.string(total.amount), total.percent),
            icon = { CategoryIcon(category, income = false, modifier = Modifier.size(it)) },
            title = name,
            subtitle = t("%lld%% of spending", total.percent),
        ) { InsightsAmountText(total.amount, formatter, 17, FontWeight.Medium) }
    }
}

/** Spending by day, or by month for a yearly budget, under what's left a day and where it's heading. */
@Composable
private fun SpendingChart(chart: BudgetChart, detail: BudgetDetail, state: BudgetState, formatter: InsightsFormatter) {
    val snapshot = detail.card.snapshot
    InsightsBarChart(
        chart.bars, chart.average, formatter,
        modifier = Modifier.padding(horizontal = 24.dp),
        colour = detail.card.category?.let { hexColor(it.colour) } ?: Dime.colors.primaryText,
        title = snapshot.chartLabel(state.money).orEmpty(),
        note = if (snapshot.span.isCurrent && snapshot.projected > snapshot.spent) t("~%@ forecasted", state.money.approx(snapshot.projected)) else null,
    )
}

/** iOS `BudgetRolloverChip`: what rolled in, green for a surplus and red for an overspend. */
@Composable
private fun RolloverChip(snapshot: BudgetSnapshot, state: BudgetState, modifier: Modifier) {
    val text = snapshot.rolloverText(state.money) ?: return
    val carry = snapshot.carryIn ?: return
    val colors = Dime.colors
    val tint = when {
        carry >= BigDecimal("0.005") -> colors.incomeGreen
        carry <= BigDecimal("-0.005") -> colors.alertRed
        else -> colors.subtitleText
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier.background(tint.copy(alpha = 0.12f), CircleShape).padding(horizontal = 9.dp, vertical = 4.dp),
    ) {
        RolloverIcon(tint)
        BasicText(
            text,
            style = appFont(13, FontWeight.SemiBold).copy(color = tint),
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(minFontSize = 9.sp, maxFontSize = 13.sp, stepSize = 0.5.sp),
        )
    }
}

/** The period's expenses by day, as iOS's `ListView`, or "No transactions". */
@Composable
private fun Transactions(detail: BudgetDetail, state: BudgetState, actions: BudgetActions, ask: (Transaction) -> Unit) {
    if (detail.days.isEmpty()) {
        EmptyStateView(R.drawable.ic_sf_tray, "No transactions")
        return
    }
    val colors = Dime.colors
    val options = state.options
    val today = state.now.atZone(state.zone).toLocalDate()
    val context = LocalContext.current
    val time = remember(context, state.zone) { DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(state.zone) } }
    val showsAccounts = state.accountNames.size > 1

    Column(Modifier.padding(horizontal = 14.dp)) {
        detail.days.forEach { day ->
            DayHeader(dayLabel(day.day, today).uppercase(), day.total?.signedText(options.currency, options.showCents).orEmpty(), Modifier.padding(horizontal = 10.dp))
            day.transactions.forEach { transaction ->
                val category = transaction.categoryId?.let { state.categories[it] }
                val subtitle = (if (options.swapTimeLabel) category?.name ?: t("No Category") else time.format(Date.from(transaction.date))) +
                    if (showsAccounts) " · " + state.accountNames[transaction.accountId].orEmpty() else ""
                TransactionRow(
                    title = transaction.displayTitle(null),
                    subtitle = subtitle,
                    amount = transaction.amountText(options.showCents, options.showSign, neutral = false),
                    amountColor = colors.primaryText,
                    convertedAmount = transaction.convertedAmountText(state.converter, options.showCents),
                    icon = { CategoryIcon(category, income = false) },
                    repeating = transaction.repeat != null,
                    onClick = { actions.editTransaction(transaction.id) },
                    actions = listOf(RowAction(t("Edit")) { actions.editTransaction(transaction.id) }, RowAction(t("Delete")) { ask(transaction) }),
                    onSwipeDelete = { confirmed -> if (confirmed && transaction.repeat == null && !transaction.fromRepeat) actions.deleteTransaction(transaction) else ask(transaction) },
                )
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}
