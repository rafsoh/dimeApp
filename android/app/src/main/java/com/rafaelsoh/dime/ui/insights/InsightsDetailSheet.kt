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
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.ArcRing
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.arcSegments
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import kotlin.math.roundToInt
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.sheetBackground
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

/**
 * What the detail sheet shows (iOS `InsightsRoute`): a bar's day or month, of all spending or one category's; a
 * category or account; every category or account; the largest expenses; cash flow; or repeating charges.
 */
internal sealed interface InsightsRoute {
    data class Bucket(val day: LocalDate, val slice: CategorySlice? = null) : InsightsRoute
    data class Category(val slice: CategorySlice) : InsightsRoute
    data object AllCategories : InsightsRoute
    data class Account(val id: String) : InsightsRoute
    data object AllAccounts : InsightsRoute
    data object Largest : InsightsRoute
    data object CashFlow : InsightsRoute
    data object Recurring : InsightsRoute
}

/**
 * iOS `InsightsDetailSheet`, at the last route of [path]: half the screen, dragging up to all of it. Rows, rings
 * and bars inside push another route; back goes to the one before.
 */
@Composable
internal fun InsightsDetailSheet(
    path: List<InsightsRoute>,
    period: InsightsPeriod,
    state: InsightsState,
    onPath: (List<InsightsRoute>) -> Unit,
    onEdit: (String) -> Unit,
) {
    val route = path.lastOrNull() ?: return
    val push: (InsightsRoute) -> Unit = { onPath(path + it) }
    val title = when (route) {
        is InsightsRoute.Bucket -> bucketTitle(route.day, period.timeFrame)
        is InsightsRoute.Category -> state.category(route.slice.categoryId)?.name ?: t("No Category")
        InsightsRoute.AllCategories -> t("Categories")
        is InsightsRoute.Account -> state.accountName(route.id)
        InsightsRoute.AllAccounts -> t("Accounts")
        InsightsRoute.Largest -> "Largest Expenses"
        InsightsRoute.CashFlow -> "Cash flow"
        InsightsRoute.Recurring -> "Recurring"
    }
    DimePageSheet(onDismiss = { onPath(emptyList()) }, expandable = true, containerColor = Dime.colors.sheetBackground) { dismiss ->
        Column {
            SheetHeader(
                title,
                onClose = { if (path.size > 1) onPath(path.dropLast(1)) else dismiss() },
                Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp),
                back = path.size > 1,
            )
            // Each route scrolls from its top.
            key(path.size) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(top = 16.dp, bottom = 24.dp)) {
                    when (route) {
                        is InsightsRoute.Bucket -> BucketDetail(route, period, state, onEdit)
                        is InsightsRoute.Category -> CategoryDetail(route.slice, period, state, onEdit) { push(InsightsRoute.Bucket(it, route.slice)) }
                        InsightsRoute.AllCategories -> AllCategories(period, state, push)
                        is InsightsRoute.Account -> AccountDetail(route.id, period, state, onEdit)
                        InsightsRoute.AllAccounts -> AllAccounts(period, state, push)
                        InsightsRoute.Largest -> Largest(period, state, onEdit)
                        InsightsRoute.CashFlow -> CashFlowDetail(period, state, onEdit)
                        InsightsRoute.Recurring -> Recurring(state, onEdit)
                    }
                }
            }
        }
    }
}

/** iOS's empty state in a sheet: "No transactions". */
@Composable
private fun NoTransactions() = EmptyStateView(R.drawable.ic_sf_tray, "No transactions", Modifier.height(320.dp))

/** iOS `allCategoriesContent`: the ring of categories, then each one's row. */
@Composable
private fun AllCategories(period: InsightsPeriod, state: InsightsState, onRoute: (InsightsRoute) -> Unit) {
    val insights = state.insights ?: return
    val expenses = remember(insights, period) { insights.expenses(period) }
    val categories = remember(insights, expenses) { insights.categoryTotals(expenses) }
    if (categories.isEmpty()) return NoTransactions()
    val colours = categories.map { state.colour(it.slice) }
    val segments = arcSegments(categories.indices.toList(), { categories[it].share }, { it.toString() }, { colours[it] })
    Column(verticalArrangement = Arrangement.spacedBy(20.dp), horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        ArcRing(segments, onSelect = { onRoute(InsightsRoute.Category(categories[it.toInt()].slice)) }) {
            InsightsAmountText(categories.fold(BigDecimal.ZERO) { sum, it -> sum + it.amount }, state.formatter, 28, FontWeight.SemiBold)
            Caption("${categories.size} " + t(if (categories.size == 1) "category" else "categories"))
        }
        ConversionNote(insights.total(expenses).report)
        Column(Modifier.padding(horizontal = 4.dp)) {
            categories.forEach { total -> CategoryRow(total, state) { onRoute(InsightsRoute.Category(total.slice)) } }
        }
    }
}

/** iOS `allAccountsContent`: the ring of accounts in their greys, then each one's row. */
@Composable
private fun AllAccounts(period: InsightsPeriod, state: InsightsState, onRoute: (InsightsRoute) -> Unit) {
    val insights = state.insights ?: return
    val expenses = remember(insights, period) { insights.expenses(period) }
    val accounts = remember(insights, expenses) { insights.accountTotals(expenses) }
    if (accounts.isEmpty()) return NoTransactions()
    val colours = accounts.map { it.shade() }
    val segments = arcSegments(accounts.indices.toList(), { accounts[it].share }, { it.toString() }, { colours[it] })
    Column(verticalArrangement = Arrangement.spacedBy(20.dp), horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        ArcRing(segments, onSelect = { onRoute(InsightsRoute.Account(accounts[it.toInt()].accountId)) }) {
            InsightsAmountText(accounts.fold(BigDecimal.ZERO) { sum, it -> sum + it.amount }, state.formatter, 28, FontWeight.SemiBold)
            Caption("${accounts.size} " + if (accounts.size == 1) "account" else "accounts")
        }
        ConversionNote(insights.total(expenses).report)
        Column(Modifier.padding(horizontal = 4.dp)) {
            accounts.forEach { total -> AccountRow(total, state) { onRoute(InsightsRoute.Account(total.accountId)) } }
        }
    }
}

/** iOS `accountContent`: spending only, like the card it opens from, coloured with the account's grey. */
@Composable
private fun AccountDetail(id: String, period: InsightsPeriod, state: InsightsState, onEdit: (String) -> Unit) {
    val insights = state.insights ?: return
    val detail = remember(insights, period, id) { insights.accountDetail(period, id) }
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
            AccountTile(detail.total, state, large = true)
            SheetSummary(detail.total.amount, state) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Caption("${detail.total.percent}% " + t("of spending"))
                    detail.change?.let {
                        Caption(" · ")
                        ChangeLabel(it)
                    }
                }
            }
        }
        InsightsBarChart(detail.buckets, period.timeFrame, detail.average, state.formatter, Modifier.padding(horizontal = 20.dp), colour = detail.total.shade())
        TallyList(period.title(), detail.transactions, insights.total(detail.transactions), "", state, onEdit) { dayMonth(it, state) }
    }
}

/** iOS `largestContent`: the period's 25 largest expenses. */
@Composable
private fun Largest(period: InsightsPeriod, state: InsightsState, onEdit: (String) -> Unit) {
    val insights = state.insights ?: return
    val items = remember(insights, period) { insights.largest(period) }
    if (items.isEmpty()) return NoTransactions()
    Column(Modifier.padding(horizontal = 10.dp)) {
        items.forEach { InsightsTransactionRow(it, dayMonth(it, state), state, onEdit) }
    }
}

/** iOS `recurringContent`: what repeating expenses come to a month, then each with when it's next due. */
@Composable
private fun Recurring(state: InsightsState, onEdit: (String) -> Unit) {
    val insights = state.insights ?: return
    val charges = remember(insights) { insights.recurring() }
    if (charges.isEmpty()) return EmptyStateView(R.drawable.ic_sf_repeat, "No recurring transactions", Modifier.height(320.dp))
    val monthly = charges.fold(BigDecimal.ZERO) { sum, charge -> sum + charge.monthly }
    Column(verticalArrangement = Arrangement.spacedBy(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        SheetSummary(monthly, state) { Caption("/month") }
        ConversionNote(insights.report(charges))
        Column(Modifier.padding(horizontal = 10.dp)) {
            charges.forEach { InsightsTransactionRow(it.transaction, it.subtitle(state.today), state, onEdit) }
        }
    }
}

/**
 * iOS `InsightsCashFlowDetail`: twelve slots ending with the period, opening on the whole period's total. Tapping a
 * slot focuses it, and tapping it again goes back.
 */
@Composable
private fun CashFlowDetail(period: InsightsPeriod, state: InsightsState, onEdit: (String) -> Unit) {
    val insights = state.insights ?: return
    val colors = Dime.colors
    val cashFlow = remember(insights, period) { insights.cashFlow(period, 12) }
    var selected by remember(cashFlow) { mutableStateOf(if (cashFlow.usesPeriods && cashFlow.points.isNotEmpty()) cashFlow.points.lastIndex else null) }
    val point = selected?.let { cashFlow.points.getOrNull(it) }
    val income = point?.income ?: cashFlow.income
    val spent = point?.spent ?: cashFlow.spent
    val net = income - spent
    val from = point?.start ?: period.start
    val to = point?.end ?: period.end
    val items = remember(insights, from, to) { insights.income(from, to) }

    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
        SheetSummary(net.abs(), state, sign = if (net.signum() < 0) "−" else "+") { SavingsCaption(income, spent) }
        Column(verticalArrangement = Arrangement.spacedBy(16.dp), modifier = Modifier.padding(horizontal = 20.dp)) {
            InsightsCashFlowChart(cashFlow.points, selected, height = 150.dp, onSelect = { index ->
                selected = if (!cashFlow.usesPeriods && selected == index) null else index
            })
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterHorizontally), modifier = Modifier.fillMaxWidth()) {
                Legend(t("Income"), state.formatter.string(income), colors.incomeGreen)
                Legend(t("Spent"), state.formatter.string(spent), colors.primaryText)
            }
        }
        TallyList(point?.label ?: period.title(), items, insights.total(items), "+", state, onEdit, Modifier.padding(top = 8.dp)) { dayMonth(it, state) }
    }
}

@Composable
private fun Legend(title: String, amount: String, colour: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(8.dp).background(colour, CircleShape))
        Text(
            buildAnnotatedString {
                append("$title ")
                withStyle(SpanStyle(color = Dime.colors.primaryText)) { append(amount) }
            },
            style = appFont(15, FontWeight.Medium),
            color = Dime.colors.subtitleText,
            maxLines = 1,
        )
    }
}

/** iOS `InsightsSavingsText`: how much of the income was kept, or how much more was spent. */
@Composable
private fun SavingsCaption(income: BigDecimal, spent: BigDecimal) {
    val colors = Dime.colors
    if (income.signum() <= 0) return Caption("No income this period")
    val kept = (income - spent).divide(income, java.math.MathContext.DECIMAL64).toDouble()
    val percent = (kotlin.math.abs(kept) * 100).roundToInt()
    Text(
        buildAnnotatedString {
            if (kept >= 0) {
                append("You kept ")
                withStyle(SpanStyle(color = colors.incomeGreen, fontWeight = FontWeight.SemiBold)) { append("$percent%") }
                append(" of income")
            } else {
                append("You spent ")
                withStyle(SpanStyle(color = colors.alertRed, fontWeight = FontWeight.SemiBold)) { append("$percent% more") }
                append(" than you earned")
            }
        },
        style = appFont(15, FontWeight.Medium),
        color = colors.subtitleText,
        textAlign = TextAlign.Center,
    )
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
private fun SheetSummary(amount: BigDecimal, state: InsightsState, sign: String = "", caption: @Composable () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
    ) {
        InsightsAmountText(amount, state.formatter, 28, FontWeight.SemiBold, sign = sign)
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
    modifier: Modifier = Modifier,
    subtitle: (Transaction) -> String,
) {
    val colors = Dime.colors
    Column(modifier.padding(horizontal = 10.dp)) {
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
