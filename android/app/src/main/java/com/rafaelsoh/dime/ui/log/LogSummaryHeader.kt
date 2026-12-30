package com.rafaelsoh.dime.ui.log

import java.text.NumberFormat
import com.rafaelsoh.dime.ui.components.PopoverIcon
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.adjustsBalance
import com.rafaelsoh.dime.domain.LogBalances
import com.rafaelsoh.dime.data.db.Account
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.GlassCapsuleButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.math.BigDecimal
import java.math.RoundingMode

private val LogTimeFrame.title
    get() = when (this) {
        LogTimeFrame.Today -> t("today")
        LogTimeFrame.Week -> t("this week")
        LogTimeFrame.Month -> t("this month")
        LogTimeFrame.Year -> t("this year")
        LogTimeFrame.AllTime -> "all time"
    }

/** What an account's card offers (iOS `AccountBalanceCards.cardMenu`). */
internal class AccountCardActions(val adjust: (Account) -> Unit, val filter: (Account) -> Unit, val edit: (Account) -> Unit)

/**
 * iOS `LogInsightsView`: the net total, income or spending of the chosen time frame, or what's in the accounts, in
 * large type. A long press picks which; the net total adds income and spending under it, and Balances a card for each
 * account.
 */
@Composable
internal fun LogSummaryHeader(
    state: LogState,
    onTimeFrame: (LogTimeFrame) -> Unit,
    onTotal: (LogTotal) -> Unit,
    cards: AccountCardActions,
    modifier: Modifier = Modifier,
) {
    val summary = state.summary ?: return
    val options = state.options
    val colors = Dime.colors
    val shown = options.shownTotal
    val balances = state.balances
    val total = when (shown) {
        LogTotal.Net -> summary.net
        LogTotal.Income -> summary.income
        LogTotal.Spent -> summary.spent
        LogTotal.Balances -> balances?.netWorth ?: return
    }
    val showsCards = balances != null && state.accounts.size > 1
    val height = (if (showsCards) 290.dp else 225.dp) + (if (balances?.cash != null) 22.dp else 0.dp)
    var pickTimeFrame by remember { mutableStateOf(false) }
    var pickTotal by remember { mutableStateOf(false) }

    // Larger text can need more than iOS's height.
    Box(contentAlignment = Alignment.Center, modifier = modifier.fillMaxWidth().heightIn(min = height)) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy((-3).dp),
            modifier = Modifier.padding(bottom = 20.dp),
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier
                    .padding(horizontal = 20.dp)
                    .combinedClickable(
                        interactionSource = null,
                        indication = null,
                        onLongClickLabel = "Change total",
                        onLongClick = { pickTotal = true },
                        onClick = {},
                    )
                    .padding(7.dp),
            ) {
                val style = appFont(20, FontWeight.Medium)
                if (shown == LogTotal.Balances) {
                    Box(Modifier.heightIn(min = 36.dp), contentAlignment = Alignment.Center) {
                        Text(t("Net worth"), style = style, color = colors.subtitleText, maxLines = 1)
                    }
                } else Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    val heading = when (shown) {
                        LogTotal.Income -> t("Earned")
                        LogTotal.Spent -> t("Spent")
                        else -> t("Net total")
                    }
                    Text(heading, style = style, color = colors.subtitleText, maxLines = 1)
                    Box {
                        GlassCapsuleButton(options.timeFrame.title, R.drawable.ic_sf_chevron_up_chevron_down, { pickTimeFrame = true }, style = style)
                        if (pickTimeFrame) {
                            GlassPopoverMenu(onDismiss = { pickTimeFrame = false }) {
                                LogTimeFrame.entries.forEach { frame ->
                                    GlassPopoverRow(frame.title, selected = frame == options.timeFrame, onClick = {
                                        pickTimeFrame = false
                                        onTimeFrame(frame)
                                    })
                                }
                            }
                        }
                    }
                }

                BasicText(
                    buildAnnotatedString {
                        val layout = Money.layout(options.currency)
                        val sign = when {
                            shown == LogTotal.Net -> if (total.value.signum() >= 0) "+" else "-"
                            shown == LogTotal.Balances && total.value.isOwed -> "-"
                            else -> ""
                        }
                        withStyle(SpanStyle(color = colors.subtitleText)) { append(sign + layout.prefix) }
                        withStyle(SpanStyle(color = colors.primaryText)) { append(number(total.value.abs(), options.showCents && hasCents(total.value), grouped = false)) }
                        withStyle(SpanStyle(color = colors.subtitleText)) { append(layout.suffix) }
                    },
                    style = appFont(65),
                    maxLines = 1,
                    autoSize = TextAutoSize.StepBased(minFontSize = 24.sp, maxFontSize = 65.sp),
                )

                balances?.cash?.let { cash ->
                    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.semantics(mergeDescendants = true) {}) {
                        val small = appFont(15, FontWeight.Medium)
                        Text(t("Cash balance"), style = small, color = colors.subtitleText, maxLines = 1)
                        Text(balanceText(cash.value, options.currency, options.showCents), style = small, color = if (cash.value.isOwed) colors.alertRed else colors.primaryText, maxLines = 1)
                    }
                }

                ConversionNote(total.report)

                if (pickTotal) {
                    GlassPopoverMenu(onDismiss = { pickTotal = false }) {
                        listOf(
                            Triple(LogTotal.Spent, t("Total Spent"), R.drawable.ic_sf_minus),
                            Triple(LogTotal.Income, t("Total Income"), R.drawable.ic_sf_plus),
                            Triple(LogTotal.Net, t("Net Total"), R.drawable.ic_sf_plusminus),
                            Triple(LogTotal.Balances, t("Balances"), R.drawable.ic_sf_rectangle_stack),
                        )
                            .filter { (choice) -> options.incomeTracking || choice == LogTotal.Spent || choice == LogTotal.Balances }
                            .forEach { (choice, title, icon) ->
                                GlassPopoverRow(title, selected = choice == shown, icon = { PopoverIcon(icon) }, onClick = {
                                    pickTotal = false
                                    onTotal(choice)
                                })
                            }
                    }
                }
            }

            if (showsCards) AccountCards(state, balances, cards, Modifier.padding(top = 14.dp))

            if (shown == LogTotal.Net && summary.income.value.signum() != 0 && summary.spent.value.signum() != 0) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(start = 20.dp, end = 20.dp, bottom = 13.dp),
                ) {
                    val style = appFont(22, FontWeight.Medium)
                    val sizes = TextAutoSize.StepBased(minFontSize = 11.sp, maxFontSize = style.fontSize)
                    BasicText("+" + number(summary.income.value, options.showCents, RoundingMode.FLOOR), style = style.copy(color = colors.incomeGreen), maxLines = 1, autoSize = sizes, modifier = Modifier.weight(1f, fill = false))
                    Box(Modifier.size(1.7.dp, 15.dp).background(colors.outline, CircleShape))
                    BasicText("-" + number(summary.spent.value, options.showCents, RoundingMode.FLOOR), style = style.copy(color = colors.alertRed), maxLines = 1, autoSize = sizes, modifier = Modifier.weight(1f, fill = false))
                }
            }
        }
    }
}

/** iOS `AccountBalanceCards`: centred when they all fit, scrolling from under the screen's edges when they don't. */
@Composable
private fun AccountCards(state: LogState, balances: LogBalances, actions: AccountCardActions, modifier: Modifier) =
    BoxWithConstraints(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            modifier = Modifier.horizontalScroll(rememberScrollState()).widthIn(min = maxWidth).padding(horizontal = 16.dp),
        ) {
            state.accounts.forEach { account -> AccountCard(account, balances.byAccount[account.id]?.value ?: BigDecimal.ZERO, state.options, actions) }
        }
    }

/** An account's balance in its own currency. A tap offers to adjust it, to show only its logs, or to edit it. */
@Composable
private fun AccountCard(account: Account, balance: BigDecimal, options: LogOptions, actions: AccountCardActions) {
    val colors = Dime.colors
    var menu by remember { mutableStateOf(false) }
    val amount = balanceText(balance, account.currency(options.currency), options.showCents)
    Box {
        Column(
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier
                .width(132.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(colors.secondaryBackground)
                .clickable(role = Role.Button) { menu = true }
                .clearAndSetSemantics { contentDescription = "${account.name}, $amount" }
                .padding(horizontal = 14.dp, vertical = 12.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                AccountIcon(account.icon, colors.subtitleText, size = 14.dp)
                Text(account.name, style = appFont(13, FontWeight.SemiBold), color = colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            val style = appFont(20, FontWeight.SemiBold)
            BasicText(
                amount,
                style = style.copy(color = if (balance.isOwed) colors.alertRed else colors.primaryText),
                maxLines = 1,
                autoSize = TextAutoSize.StepBased(minFontSize = 12.sp, maxFontSize = style.fontSize),
            )
        }
        if (menu) GlassPopoverMenu(onDismiss = { menu = false }) {
            val pick = { action: (Account) -> Unit -> menu = false; action(account) }
            // Goals and debts keep their own starting amounts and editor.
            if (account.adjustsBalance) GlassPopoverRow(t("Adjust Balance"), { pick(actions.adjust) }, icon = { PopoverIcon(R.drawable.ic_sf_plusminus) })
            GlassPopoverRow(t("Filter Log"), { pick(actions.filter) }, icon = { PopoverIcon(R.drawable.ic_account_wallet_bifold) })
            if (account.adjustsBalance) GlassPopoverRow(t("Edit Account"), { pick(actions.edit) }, icon = { PopoverIcon(R.drawable.ic_sf_pencil) })
        }
    }
}

private val OWED = BigDecimal("-0.005")

/** Below zero by at least half a cent. */
private val BigDecimal.isOwed get() = this <= OWED

private fun balanceText(value: BigDecimal, currency: String, cents: Boolean) =
    (if (value.isOwed) "-" else "") + Money.format(value.abs(), currency, cents)

/** Whether [value] has cents worth showing; whole amounts drop them. */
private fun hasCents(value: BigDecimal) = value.movePointRight(2).setScale(0, RoundingMode.HALF_UP).remainder(BigDecimal(100)).signum() != 0

/** [value] in the locale's digits, or whole without [cents], rounded with [noCents]. */
private fun number(value: BigDecimal, cents: Boolean, noCents: RoundingMode = RoundingMode.HALF_UP, grouped: Boolean = true): String =
    NumberFormat.getNumberInstance().apply {
        isGroupingUsed = grouped
        minimumFractionDigits = if (cents) 2 else 0
        maximumFractionDigits = minimumFractionDigits
        roundingMode = if (cents) RoundingMode.HALF_UP else noCents
    }.format(value)
