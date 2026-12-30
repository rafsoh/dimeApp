package com.rafaelsoh.dime.ui.log

import com.rafaelsoh.dime.domain.isNextPayment
import com.rafaelsoh.dime.domain.Recurrence
import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.isBalanceAdjustment
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.isTransferBetweenAccounts
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** iOS `TransactionDetailPane`: the picked transaction beside the log on a wide screen, or a prompt to pick one. */
@Composable
internal fun LogDetailPane(state: LogState, transaction: Transaction?, onEdit: (String) -> Unit, onDelete: (Deletion) -> Unit, modifier: Modifier = Modifier, upcoming: Boolean = false) {
    val colors = Dime.colors
    Box(modifier.fillMaxHeight().background(colors.primaryBackground)) {
        if (transaction == null) {
            EmptyStateView(R.drawable.ic_sf_list_bullet_rectangle_fill, t("Select a transaction"))
            return@Box
        }
        val options = state.options
        val route = transaction.transferId?.let { state.transferRoutes[it] }?.title(state.accountNames)
        val title = transaction.displayTitle(route)
        val category = transaction.categoryId?.let { state.categories[it] }
        val context = LocalContext.current
        val future = transaction.date > state.now
        val next = upcoming && transaction.isNextPayment(state.now)
        val shownDay = transaction.date.atZone(state.zone).toLocalDate().let { if (next) Recurrence.next(it, transaction.repeat!!) ?: it else it }
        val day = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(Locale.getDefault(), "EEEdMMMyyyy"), Locale.getDefault())
        val time = DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(state.zone) }

        Column(
            Modifier.verticalScroll(rememberScrollState())
                .padding(start = 24.dp, end = 24.dp, top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 28.dp, bottom = tabBarClearance()),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.semantics(mergeDescendants = true) {}) {
                CategoryIcon(category, transaction.income, transfer = transaction.isTransfer, adjustment = transaction.isBalanceAdjustment, future = future, huge = true)
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(title, style = appFont(22, FontWeight.SemiBold), color = colors.primaryText, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(
                        "${day.format(shownDay)} · ${time.format(Date.from(transaction.date))}",
                        style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 2,
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 24.dp)) {
                Column(Modifier.weight(1f)) {
                    BasicText(
                        transaction.amountText(options.showCents, showSign = true, neutral = transaction.isTransferBetweenAccounts),
                        style = appFont(44, FontWeight.Medium).copy(color = if (transaction.income && !transaction.isTransfer) colors.incomeGreen else colors.primaryText),
                        maxLines = 1,
                        autoSize = TextAutoSize.StepBased(minFontSize = 18.sp, maxFontSize = 44.sp),
                    )
                    transaction.convertedAmountText(state.converter, options.showCents)?.let {
                        Text(it, style = appFont(15, FontWeight.Medium), color = colors.subtitleText)
                    }
                }
                GlassIconButton(R.drawable.ic_sf_pencil, t("Edit"), { onEdit(transaction.id) })
                GlassIconButton(
                    R.drawable.ic_sf_trash_fill, t("delete transaction"),
                    { onDelete(Deletion(transaction, title, upcoming = next)) },
                    foreground = colors.alertRed, tint = colors.alertRed.copy(alpha = 0.2f),
                )
            }
            val rows = listOfNotNull(
                if (transaction.isTransfer) null else t("Category") to (category?.name ?: t("No Category")),
                t("Account") to (route ?: state.accountNames[transaction.accountId].orEmpty()),
                transaction.repeat?.let { t("Frequency") to it.cadence },
                transaction.note.trim().takeIf { it.isNotEmpty() }?.let { t("Note") to it },
            )
            rows.forEachIndexed { index, (name, value) ->
                if (index > 0) Box(Modifier.fillMaxWidth().height(1.dp).background(colors.outline))
                Row(
                    horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 13.dp).semantics(mergeDescendants = true) {},
                ) {
                    Text(name, style = appFont(17, FontWeight.Medium), color = colors.subtitleText)
                    Text(value, style = appFont(17, FontWeight.Medium), color = colors.primaryText, textAlign = TextAlign.End, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

/** How often it repeats, as Insights' recurring card says it. */
private val Repeat.cadence: String
    get() = when (unit) {
        RepeatUnit.Day -> if (every == 1) t("Daily") else t("Every %lld days", every)
        RepeatUnit.Week -> if (every == 1) t("Weekly") else t("Every %lld weeks", every)
        RepeatUnit.Month -> when (every) {
            12 -> t("Yearly")
            1 -> t("Monthly")
            else -> t("Every %lld months", every)
        }
    }
