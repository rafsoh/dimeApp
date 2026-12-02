package com.rafaelsoh.dime.ui.insights

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.CategorySlice
import com.rafaelsoh.dime.domain.InsightsPeriod
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.domain.marking
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import java.math.BigDecimal
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** What the detail sheet shows (iOS `InsightsRoute`): a bar's day or month, of all spending or one category's, or a category. */
internal sealed interface InsightsRoute {
    data class Bucket(val day: LocalDate, val slice: CategorySlice? = null) : InsightsRoute
    data class Category(val slice: CategorySlice) : InsightsRoute
}

/** iOS `InsightsDetailSheet`, at the last route of [path]; back goes to the one before. */
@Composable
internal fun InsightsDetailSheet(
    path: List<InsightsRoute>,
    period: InsightsPeriod,
    state: InsightsState,
    onPath: (List<InsightsRoute>) -> Unit,
    onEdit: (String) -> Unit,
) {
    val route = path.lastOrNull() ?: return
    val title = when (route) {
        is InsightsRoute.Bucket -> bucketTitle(route.day, period.timeFrame)
        is InsightsRoute.Category -> state.category(route.slice.categoryId)?.name ?: t("No Category")
    }
    DimeSheet(onDismiss = { onPath(emptyList()) }) { dismiss ->
        SheetHeader(
            title,
            onClose = { if (path.size > 1) onPath(path.dropLast(1)) else dismiss() },
            Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp),
            back = path.size > 1,
        )
        Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 16.dp, bottom = 24.dp)) {
            when (route) {
                is InsightsRoute.Bucket -> BucketDetail(route, period, state, onEdit)
                is InsightsRoute.Category -> CategoryDetail(route.slice, period, state, onEdit) { onPath(path + InsightsRoute.Bucket(it, route.slice)) }
            }
        }
    }
}

/** "Tue 11 Feb", or "February 2025" for a month of a year. */
private fun bucketTitle(day: LocalDate, timeFrame: InsightsTimeFrame) =
    DateTimeFormatter.ofPattern(if (timeFrame == InsightsTimeFrame.Year) "MMMM yyyy" else "EEE d MMM", Locale.getDefault()).format(day)

@Composable
private fun BucketDetail(route: InsightsRoute.Bucket, period: InsightsPeriod, state: InsightsState, onEdit: (String) -> Unit) {
    val insights = state.insights ?: return
    val detail = remember(insights, period, route) { insights.bucketDetail(period, route.day, route.slice) }
    val context = LocalContext.current
    val time = remember(context, state.zone) { DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(state.zone) } }
    val average = if (period.timeFrame == InsightsTimeFrame.Year) "your monthly average" else "your daily average"

    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        SheetSummary(detail.total.value, state) {
            if (detail.ratio > 0) Caption(String.format(Locale.getDefault(), "%.1f×", detail.ratio) + " " + average)
        }
        TallyList(bucketTitle(route.day, period.timeFrame), detail.transactions, detail.total, "", state, onEdit) {
            if (period.timeFrame == InsightsTimeFrame.Year) dayMonth(it, state) else time.format(Date.from(it.date)).uppercase()
        }
    }
}

@Composable
private fun CategoryDetail(slice: CategorySlice, period: InsightsPeriod, state: InsightsState, onEdit: (String) -> Unit, onBucket: (LocalDate) -> Unit) {
    val insights = state.insights ?: return
    val detail = remember(insights, period, slice) { insights.categoryDetail(period, slice) }
    val category = state.category(slice.categoryId)

    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
            CategoryIcon(category, slice.income, huge = true)
            SheetSummary(detail.total.value, state) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Caption("${detail.percent}% " + t(if (slice.income) "of income" else "of spending"))
                    detail.change?.let {
                        Caption(" · ")
                        ChangeLabel(it, increaseIsGood = slice.income)
                    }
                }
            }
        }
        InsightsBarChart(
            detail.buckets,
            period.timeFrame,
            detail.average,
            state.formatter,
            Modifier.padding(horizontal = 20.dp),
            colour = hexColor(category?.colour ?: UNCATEGORISED_COLOUR),
            onSelect = { onBucket(it.start) },
        )
        TallyList(period.title(), detail.transactions, detail.total, if (slice.income) "+" else "", state, onEdit) { dayMonth(it, state) }
    }
}

/** iOS `InsightsSheetSummary`: a large total with a caption under it. */
@Composable
private fun SheetSummary(amount: BigDecimal, state: InsightsState, caption: @Composable () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
    ) {
        InsightsAmountText(amount, state.formatter, 28, FontWeight.SemiBold)
        caption()
    }
}

@Composable
private fun Caption(text: String) =
    Text(text, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, textAlign = TextAlign.Center)

/** iOS `InsightsTallyList`: a heading with the total over a rule, then the transactions. */
@Composable
private fun TallyList(
    title: String,
    transactions: List<Transaction>,
    total: MoneyTotal,
    sign: String,
    state: InsightsState,
    onEdit: (String) -> Unit,
    subtitle: (Transaction) -> String,
) {
    val colors = Dime.colors
    Column(Modifier.padding(horizontal = 10.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(start = 10.dp, end = 10.dp, bottom = 4.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val style = appFont(16, FontWeight.SemiBold)
                Text(title.uppercase(), style = style, color = colors.subtitleText, maxLines = 1, modifier = Modifier.weight(1f))
                Text(total.report.marking(sign + state.formatter.string(total.value)), style = style, color = colors.subtitleText, maxLines = 1)
            }
            // A 1.3-point rule at the top of the 10 points a SwiftUI shape takes up here.
            Box(Modifier.fillMaxWidth().height(10.dp)) {
                Box(Modifier.fillMaxWidth().height(1.3.dp).background(colors.outline))
            }
        }
        transactions.forEach { InsightsTransactionRow(it, subtitle(it), state, onEdit) }
    }
}
