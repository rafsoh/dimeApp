package com.rafaelsoh.dime.ui.budget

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
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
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
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch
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
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BudgetDetailSheet(detail: BudgetDetail, state: BudgetState, actions: BudgetActions, onDelete: () -> Unit) {
    val colors = Dime.colors
    val sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { sheetState.hide() }.invokeOnCompletion { actions.closeDetail() } }
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    var deletion by remember { mutableStateOf<Transaction?>(null) }

    ModalBottomSheet(
        onDismissRequest = actions::closeDetail,
        sheetState = sheetState,
        shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
        containerColor = colors.sheetBackground,
        scrimColor = SheetScrim,
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        Box(Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize()) {
                DetailHeader(detail.card.title, detail.card.category != null, close, onEdit = { actions.edit(detail.card.budget) }, onDelete = onDelete)
                Column(
                    verticalArrangement = Arrangement.spacedBy(32.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .verticalScroll(rememberScrollState())
                        .padding(top = 16.dp, bottom = 24.dp + 64.dp + bottomInset),
                ) {
                    Summary(detail, state)
                    Transactions(detail, state, actions, ask = { deletion = it })
                }
            }
            val period = detail.card.budget.period.name.lowercase()
            GlassStepperCapsule(
                title = detail.title,
                previousLabel = "Previous $period",
                nextLabel = "Next $period",
                hasPrevious = detail.hasPrevious,
                hasNext = detail.hasNext,
                onStep = { actions.step(detail.offset - it) },
                modifier = Modifier.align(Alignment.BottomCenter).padding(top = 8.dp, bottom = 12.dp + bottomInset),
                backdrop = colors.sheetBackground,
            )
        }
    }

    deletion?.let { transaction ->
        ConfirmationSheet(
            title = t("Delete '%@'?", transaction.displayTitle(null)),
            message = t("This action cannot be undone."),
            onConfirm = {
                deletion = null
                actions.deleteTransaction(transaction)
            },
            onDismiss = { deletion = null },
        )
    }
}

@Composable
private fun DetailHeader(title: String, isCategory: Boolean, onClose: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit) {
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
            maxLines = 1,
            modifier = Modifier.padding(horizontal = if (isCategory) 108.dp else 56.dp).semantics { heading() },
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
        ArcRing(detail.card, snapshot.span.elapsed.takeIf { snapshot.showsTick }) {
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

/**
 * iOS `ArcRing` with its track: a ring open at the bottom, 70% of a circle, filled by the budget's segments with
 * hairline gaps, and the pace marker on its outer edge at [tick].
 */
@Composable
private fun ArcRing(card: BudgetCard, tick: Double?, content: @Composable ColumnScope.() -> Unit) {
    val track = Dime.colors.primaryText.copy(alpha = 0.12f)
    val marker = Dime.colors.primaryText
    // Each segment's start, end and colour, as fractions of the arc.
    var cursor = 0.0
    val segments = card.segments.filter { it.share >= 0.005 }.map {
        val start = cursor
        cursor = minOf(1.0, cursor + it.share)
        Triple(start.toFloat(), cursor.toFloat(), it.color())
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(RingSize)
            // The open bottom takes up less room than the circle.
            .layout { measurable, constraints ->
                val ring = measurable.measure(constraints)
                layout(ring.width, (ring.height * 0.84f).roundToInt()) { ring.place(0, 0) }
            },
    ) {
        Canvas(Modifier.matchParentSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }) {
            val line = RingLine.toPx()
            val circumference = PI.toFloat() * (size.width - line)
            val cap = line / 2 / circumference
            val halfGap = 1.dp.toPx() / circumference
            val arcSize = Size(size.width - line, size.height - line)
            fun arc(from: Float, to: Float, color: Color, strokeCap: StrokeCap = StrokeCap.Butt, blendMode: BlendMode = BlendMode.SrcOver) = drawArc(
                color, ROTATION + from * 360, (to - from) * 360, useCenter = false, topLeft = Offset(line / 2, line / 2), size = arcSize,
                style = Stroke(line, cap = strokeCap), blendMode = blendMode,
            )

            arc(0f, ARC, track)
            val filled = segments.lastOrNull()?.second ?: 0f
            segments.forEachIndexed { index, (start, end, color) ->
                val joinsNext = index < segments.lastIndex || filled < 0.999f
                val from = start * ARC + if (index == 0) 0f else halfGap
                arc(from, maxOf(from + 0.0001f, end * ARC - if (joinsNext) halfGap else 0f), color)
            }
            // Rounds the ring's two ends.
            arc(cap, ARC - cap, Color.Black, StrokeCap.Round, BlendMode.DstIn)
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
                    onSwipeDelete = { confirmed -> if (confirmed) actions.deleteTransaction(transaction) else ask(transaction) },
                )
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}
