package com.rafaelsoh.dime.ui.log

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.dayLabel
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.signedText
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.RowAction
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** The Log tab (iOS `LogView`). [onEdit] opens a transaction, by id, for editing. */
@Composable
fun LogScreen(onEdit: (String) -> Unit) {
    val app = dimeApp()
    val viewModel = viewModel { LogViewModel(app.dao, app.settings, app.exchangeRates) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    LogContent(
        state = state,
        onEdit = onEdit,
        onDelete = { viewModel.delete(it) },
        onStopRepeating = { viewModel.stopRepeating(it) },
        onTimeFrame = { viewModel.setTimeFrame(it) },
        onTotal = { viewModel.setTotal(it) },
    )
}

/** A deletion waiting for the person to confirm it; [stopsRepeating] for an upcoming repeat that's already logged. */
internal data class Deletion(val transaction: Transaction, val title: String, val stopsRepeating: Boolean)

@Composable
fun LogContent(
    state: LogState,
    onEdit: (String) -> Unit,
    onDelete: (Transaction) -> Unit,
    onStopRepeating: (Transaction) -> Unit,
    onTimeFrame: (LogTimeFrame) -> Unit,
    onTotal: (LogTotal) -> Unit,
) {
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = tabBarClearance()

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        when {
            !state.loaded -> Unit
            state.isEmpty -> EmptyStateView(R.drawable.ic_sf_tray, "No logs yet", Modifier.padding(top = topEdge, bottom = bottom))
            else -> {
                var deletion by remember { mutableStateOf<Deletion?>(null) }
                val actions = remember(onEdit, onDelete, onStopRepeating) { RowActions(onEdit, onDelete, onStopRepeating, ask = { deletion = it }) }
                val today = state.now.atZone(state.zone).toLocalDate()
                val upcomingDay = remember { DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()) }
                val context = LocalContext.current
                val time = remember(context, state.zone) { DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(state.zone) } }

                LazyColumn(contentPadding = PaddingValues(top = topEdge + HEADER_HEIGHT, bottom = bottom), modifier = Modifier.fillMaxSize()) {
                    item(key = "summary") { LogSummaryHeader(state, onTimeFrame, onTotal, Modifier.padding(bottom = 8.dp)) }

                    if (state.upcoming.isNotEmpty()) {
                        item(key = "upcoming") {
                            SectionHeader("UPCOMING", state.upcomingTotal?.signedText(state.options.currency, state.options.showCents).orEmpty())
                        }
                        items(state.upcoming, key = { "upcoming-${it.transaction.id}" }) {
                            LogRow(it.transaction, state, actions, time, upcomingDay.format(it.day).uppercase())
                        }
                        item(key = "upcoming-end") { Spacer(Modifier.height(18.dp + 8.dp)) }
                    }

                    for (day in state.days) {
                        item(key = day.day.toString()) {
                            SectionHeader(
                                dayLabel(day.day, today).uppercase(),
                                day.total?.signedText(state.options.currency, state.options.showCents).orEmpty(),
                            )
                        }
                        items(day.transactions, key = { it.id }) { LogRow(it, state, actions, time) }
                        item(key = "${day.day}-end") { Spacer(Modifier.height(18.dp)) }
                    }
                }

                // iOS's header bar, where search and the filter (not ported yet) go, over a fade into the list.
                Column(Modifier.fillMaxWidth()) {
                    Spacer(Modifier.fillMaxWidth().height(topEdge + HEADER_HEIGHT).background(colors.primaryBackground))
                    Spacer(
                        Modifier
                            .fillMaxWidth()
                            .height(24.dp)
                            .background(Brush.verticalGradient(listOf(colors.primaryBackground, colors.primaryBackground.copy(alpha = 0f)))),
                    )
                }

                deletion?.let {
                    ConfirmationSheet(
                        title = if (it.stopsRepeating) "Stop Recurring?" else "Delete '${it.title}'?",
                        message = if (it.stopsRepeating) "The transaction will no longer be automatically logged." else "This action cannot be undone.",
                        destructiveTitle = if (it.stopsRepeating) "Confirm" else "Delete",
                        onConfirm = {
                            deletion = null
                            if (it.stopsRepeating) onStopRepeating(it.transaction) else onDelete(it.transaction)
                        },
                        onDismiss = { deletion = null },
                    )
                }
            }
        }
    }
}

/** The header bar: 20 points below the status bar, 44 tall, and 12 above the list. */
private val HEADER_HEIGHT: Dp = 20.dp + 44.dp + 12.dp

/** iOS `ListView`'s day header and `FutureListView`'s "UPCOMING": a title, a total and a rule under them. */
@Composable
private fun SectionHeader(title: String, total: String) {
    val colors = Dime.colors
    Column(
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.padding(horizontal = 30.dp).padding(top = 10.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val style = appFont(16, FontWeight.SemiBold)
            Text(title, style = style, color = colors.subtitleText, maxLines = 1, modifier = Modifier.weight(1f))
            Text(total, style = style, color = colors.subtitleText, maxLines = 1)
        }
        // A 1.3-point rule at the top of the 10 points a SwiftUI shape takes up here.
        Box(Modifier.fillMaxWidth().height(10.dp)) {
            Box(Modifier.fillMaxWidth().height(1.3.dp).background(colors.outline))
        }
    }
}

/** What a row's long press, swipe and confirmation do. */
private class RowActions(
    val onEdit: (String) -> Unit,
    val onDelete: (Transaction) -> Unit,
    val onStopRepeating: (Transaction) -> Unit,
    val ask: (Deletion) -> Unit,
)

/** A transaction in the log; [upcomingDay] for one in the upcoming section, which shows its next day. */
@Composable
private fun LazyItemScope.LogRow(
    transaction: Transaction,
    state: LogState,
    actions: RowActions,
    time: java.text.DateFormat,
    upcomingDay: String? = null,
) {
    val options = state.options
    val colors = Dime.colors
    val future = upcomingDay != null
    val category = transaction.categoryId?.let { state.categories[it] }
    val transferTitle = transaction.transferId?.let { state.transferRoutes[it] }?.title(state.accountNames)
    val title = transaction.displayTitle(transferTitle)

    val subtitle = when {
        future -> upcomingDay
        options.swapTimeLabel -> if (transaction.isTransfer) "Transfer" else category?.name ?: "No Category"
        else -> time.format(Date.from(transaction.date))
    } + when {
        // A transfer without a note is already titled with its accounts.
        transaction.isTransfer -> if (transaction.note.isNotBlank() && transferTitle != null) " · $transferTitle" else ""
        state.showsAccountNames -> " · " + state.accountNames[transaction.accountId].orEmpty()
        else -> ""
    }

    // An upcoming repeat whose last occurrence is already logged stops repeating rather than being deleted.
    val stopsRepeating = future && transaction.repeat != null && transaction.date < state.now
    val delete = { actions.ask(Deletion(transaction, title, stopsRepeating)) }

    TransactionRow(
        title = title,
        subtitle = subtitle,
        // In a list of every account a transfer is neither spending nor income, so it has no sign or colour.
        amount = transaction.amountText(options.showCents, options.showSign, neutral = transaction.isTransfer),
        amountColor = if (transaction.income && !transaction.isTransfer) colors.incomeGreen else colors.primaryText,
        convertedAmount = transaction.convertedAmountText(state.converter, options.showCents),
        icon = { CategoryIcon(category, transaction.income, transfer = transaction.isTransfer, future = future) },
        future = future,
        repeating = transaction.repeat != null,
        onClick = { actions.onEdit(transaction.id) },
        actions = buildList {
            if (transaction.repeat != null) add(RowAction("Stop Recurring") { actions.onStopRepeating(transaction) })
            add(RowAction("Edit") { actions.onEdit(transaction.id) })
            if (!stopsRepeating) add(RowAction("Delete", delete))
        },
        onSwipeDelete = { confirmed ->
            when {
                !confirmed -> delete()
                stopsRepeating -> actions.onStopRepeating(transaction)
                else -> actions.onDelete(transaction)
            }
        },
        modifier = Modifier.animateItem().padding(horizontal = 20.dp),
    )
}
