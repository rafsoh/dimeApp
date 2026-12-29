package com.rafaelsoh.dime.ui.account

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.newId
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.ledgerBalance
import com.rafaelsoh.dime.domain.ledgerConverter
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.Problems
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.saving
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.AmountDisplay
import com.rafaelsoh.dime.ui.transaction.DateButton
import com.rafaelsoh.dime.ui.transaction.DateTimePickerSheet
import com.rafaelsoh.dime.ui.transaction.GlassToast
import com.rafaelsoh.dime.ui.transaction.NumberPad
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/** What's typed on the Adjust Balance page (iOS `BalanceAdjustmentView`'s state). */
data class AdjustmentState(
    val accountName: String,
    val currency: String,
    val isMainCurrency: Boolean,
    val entry: AmountEntry,
    val date: Instant,
    val negative: Boolean = false,
    /** Whether anything has been typed: a new adjustment starts empty rather than at zero, which is a balance too. */
    val hasEntry: Boolean = false,
    /** The account's balance today; null until it's worked out. */
    val balance: BigDecimal? = null,
    /** The adjustment being edited: then the difference itself is typed, since later entries may have moved the balance. */
    val original: Transaction? = null,
) {
    private val signed get() = if (negative) entry.amount.negate() else entry.amount

    /** What gets logged: the typed balance less today's, or the typed difference. Null until there's something to compare. */
    val difference: BigDecimal?
        get() {
            if (!hasEntry) return null
            val raw = if (original != null) signed else signed - (balance ?: return null)
            return raw.setScale(Money.fractionDigits(currency), RoundingMode.HALF_UP).normalized()
        }

    val hasChanges get() = when (original) {
        null -> hasEntry
        else -> signed.compareTo(if (original.income) original.amount else original.amount.negate()) != 0 || date != original.date
    }

    fun type(change: (AmountEntry) -> AmountEntry) = copy(entry = change(entry), hasEntry = true)

    /** The adjustment to save, as iOS stores it: its transfer id is its own id. It never repeats and has no category. */
    fun transaction(accountId: String, now: Instant): Transaction {
        val difference = requireNotNull(difference?.takeIf { it.signum() != 0 })
        val id = original?.id ?: newId()
        return Transaction(
            id = id, transferId = id, amount = difference.abs(), currency = currency, income = difference.signum() > 0,
            date = minOf(date, now), note = original?.note.orEmpty(), accountId = accountId,
        )
    }
}

/**
 * iOS `BalanceAdjustmentView`: type the balance the bank or wallet shows, and Dime logs the difference as a balance
 * adjustment in [account]. It moves the account's balance and net worth, and is neither spending nor income. With
 * [editing], changes or deletes that adjustment.
 */
@Composable
fun BalanceAdjustmentSheet(account: Account, onDismiss: () -> Unit, editing: Transaction? = null) {
    val app = dimeApp()
    val scope = rememberCoroutineScope()
    val zone = ZoneId.systemDefault()
    var state by remember { mutableStateOf<AdjustmentState?>(null) }
    LaunchedEffect(Unit) {
        val main = app.settings.flow(Keys.currency).first()
        val currency = editing?.currency ?: account.currency(main)
        val decimalPoint = app.settings.flow(Keys.numberEntryType).first() == 2
        val digits = Money.fractionDigits(currency)
        val converter = CurrencyConverter(main, app.exchangeRates)
        val balance = account.ledgerBalance(app.dao.transactions().first(), account.ledgerConverter(converter), Instant.now())
        // An amount without a rate would be missing from the balance, and logged a second time as part of the difference.
        if (!balance.report.isComplete && editing == null) {
            Problems.report(t("Adjust Balance"), "Some entries in this account have no exchange rate yet, so its balance isn't complete. Connect to the internet, then try again.")
            onDismiss()
            return@LaunchedEffect
        }
        state = AdjustmentState(
            account.name, currency, currency.equals(main, ignoreCase = true),
            entry = editing?.let { AmountEntry.of(it.amount, digits, decimalPoint) } ?: AmountEntry(digits, decimalPoint),
            date = editing?.date ?: now(), negative = editing?.income == false, hasEntry = editing != null,
            balance = balance.value.takeIf { editing == null || balance.report.isComplete }, original = editing,
        )
    }
    val firstWeekday by remember { app.settings.flow(Keys.firstWeekday) }.collectAsStateWithLifecycle(1)
    val haptics by remember { app.settings.flow(Keys.haptics) }.collectAsStateWithLifecycle(1)
    val shown = state ?: return

    DimePageSheet(onDismiss, locked = shown.hasChanges) { close ->
        BalanceAdjustmentPage(
            shown, onChange = { state = it }, onClose = close, firstWeekday = firstWeekday, haptics = haptics, now = ZonedDateTime.now(zone),
            onSave = { scope.saving { app.dao.saveToAccount(shown.transaction(account.id, now())); close() } },
            onDelete = { scope.saving { editing?.let { app.dao.delete(it) }; close() } },
        )
    }
}

@Composable
internal fun BalanceAdjustmentPage(
    state: AdjustmentState,
    onChange: (AdjustmentState) -> Unit,
    onSave: () -> Unit,
    onDelete: () -> Unit,
    onClose: () -> Unit,
    now: ZonedDateTime,
    firstWeekday: Int = 1,
    haptics: Int = 1,
) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    val haptic: (HapticFeedbackType) -> Unit = { if (haptics != 0) feedback.performHapticFeedback(it) }
    val difference = state.difference
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    var pickingDate by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var saved by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var problems by remember { mutableIntStateOf(0) }
    LaunchedEffect(problems) {
        delay(2_000)
        problem = null
    }
    fun money(value: BigDecimal, sign: Boolean = false) = when {
        value.signum() < 0 -> "−"
        sign -> "+"
        else -> ""
    } + Money.format(value.abs(), state.currency)

    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxSize()
            .background(colors.primaryBackground)
            .padding(start = 17.dp, end = 17.dp, top = 17.dp, bottom = max(17.dp, bottomInset)),
    ) {
        // Close, the account and what it holds today, and the sign.
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(top = 3.dp).fillMaxWidth().height(44.dp)) {
            val shown = problem
            if (shown != null) GlassToast(shown, R.drawable.ic_sf_centsign_circle, colors.alertRed)
            else Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.padding(horizontal = 54.dp).semantics(mergeDescendants = true) { heading() },
            ) {
                Text(state.accountName, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val balance = state.balance?.let { money(it) + if (state.isMainCurrency) "" else " " + state.currency }
                Text(
                    if (balance != null) t("Current balance: %@", balance) else "",
                    style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
            GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
            GlassIconButton(
                R.drawable.ic_sf_plusminus, t("Negative Amount"),
                onClick = { haptic(HapticFeedbackType.SegmentTick); onChange(state.copy(negative = !state.negative)) },
                modifier = Modifier.align(Alignment.CenterEnd).semantics { selected = state.negative },
                foreground = if (state.negative) colors.lightIcon else colors.primaryText,
                tint = if (state.negative) colors.darkBackground else colors.glassTint,
            )
        }

        Box(contentAlignment = Alignment.Center, modifier = Modifier.weight(1f).fillMaxWidth()) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.alpha(if (state.hasEntry) 1f else 0.4f)) {
                    AmountDisplay(state.entry, state.currency, negative = state.negative) { onChange(state.type(it)) }
                }
                val prompt = when {
                    difference == null -> t("Type the balance you see in your bank or wallet")
                    difference.signum() != 0 -> t("Adjustment: %@", money(difference, sign = true))
                    state.original != null -> t("Missing Amount")
                    else -> t("No change, balance already matches")
                }
                Box(contentAlignment = Alignment.Center, modifier = Modifier.heightIn(min = 44.dp).padding(horizontal = 24.dp)) {
                    Text(
                        prompt,
                        style = appFont(17, FontWeight.Medium),
                        color = when {
                            difference == null -> colors.subtitleText.copy(alpha = 0.6f)
                            difference.signum() == 0 -> colors.subtitleText
                            else -> colors.primaryText
                        },
                        textAlign = TextAlign.Center,
                        maxLines = 2,
                    )
                }
            }
            if (state.original != null) GlassIconButton(
                R.drawable.ic_sf_trash_fill, t("Delete"), onClick = { deleting = true },
                foreground = colors.alertRed, tint = colors.alertRed.copy(alpha = 0.2f),
                modifier = Modifier.align(Alignment.TopEnd).padding(top = 2.dp),
            )
        }

        Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
            DateButton(state.date, now) { pickingDate = true }
        }

        NumberPad(
            entry = state.entry,
            onEntryChange = { onChange(state.type(it)) },
            onSubmit = {
                when {
                    saved -> Unit
                    difference == null || difference.signum() == 0 -> {
                        // With something typed but no difference yet, today's balance is still being worked out.
                        if (difference != null || !state.hasEntry) {
                            haptic(HapticFeedbackType.Reject)
                            problem = t(if (state.original == null && difference != null) "Balance Already Matches" else "Missing Amount")
                            problems++
                        }
                    }
                    else -> {
                        saved = true
                        haptic(HapticFeedbackType.Confirm)
                        onSave()
                    }
                }
            },
            haptic = haptic,
            keyHaptics = haptics == 2,
        )
    }

    if (pickingDate) DateTimePickerSheet(
        date = state.date.atZone(now.zone).toLocalDateTime(),
        today = now.toLocalDate(),
        firstWeekday = firstWeekday,
        onDateChange = { onChange(state.copy(date = it.atZone(now.zone).toInstant())) },
        haptic = haptic,
        onDismiss = { pickingDate = false },
        // A balance is reconciled as it is today or was before, never ahead of time.
        days = LocalDate.EPOCH.minusYears(70)..now.toLocalDate(),
    )
    if (deleting) ConfirmationSheet(
        title = t("Delete Adjustment?"),
        message = t("The balance goes back to what it was without it. This action cannot be undone."),
        onConfirm = { deleting = false; onDelete() },
        onDismiss = { deleting = false },
    )
}
