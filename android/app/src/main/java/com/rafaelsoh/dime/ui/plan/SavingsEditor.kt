package com.rafaelsoh.dime.ui.plan

import com.rafaelsoh.dime.ui.Problems
import kotlinx.coroutines.CancellationException
import android.Manifest
import android.os.Build
import android.text.format.DateFormat
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.maxLengthTrim
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.data.prefs.savingsReminderDays
import com.rafaelsoh.dime.domain.AccountIcons
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.debtProjection
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.ordinal
import com.rafaelsoh.dime.domain.sameAccountName
import com.rafaelsoh.dime.domain.savingsPerMonth
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.account.AccountIconGrid
import com.rafaelsoh.dime.ui.budget.CreateButton
import com.rafaelsoh.dime.ui.budget.DayGrid
import com.rafaelsoh.dime.ui.budget.SentenceFont
import com.rafaelsoh.dime.ui.budget.SentenceToken
import com.rafaelsoh.dime.ui.category.glassField
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.SheetConfirmButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.GlassDatePicker
import com.rafaelsoh.dime.ui.transaction.GlassToast
import com.rafaelsoh.dime.ui.transaction.NumberPad
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormatSymbols
import java.text.NumberFormat
import androidx.compose.material3.Icon
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.rounded
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.CurrencyPickerSheet
import java.time.Instant
import com.rafaelsoh.dime.ui.components.glassTint
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class Field { Amount, Saved, Rate, Payment, Deadline, Reminder }

private enum class Timing(val label: String) {
    AnyTime("with no deadline"), ByDate("by a date"), Monthly("every month"),
}

/** What the editor saves: the goal or debt, with its currency, and what goes with it. */
internal data class SavingsEdit(
    val account: Account,
    /** What was in a goal before Dime, or what a debt owes; null when what's owed wasn't touched. In the account's currency. */
    val openingOrOwed: BigDecimal?,
    /** The day of the month to be reminded on, or null for never. */
    val reminder: Int?,
    /** The amounts were converted to a new currency, so those kept for the account itself are too. */
    val convertsAmounts: Boolean = false,
)

/** [balance] is in [previous]'s own currency; [converter] converts into the main one. */
@Composable
internal fun SavingsEditorSheet(
    kind: AccountKind,
    previous: Account?,
    accounts: List<Account>,
    settings: SettingValues,
    balance: BigDecimal?,
    today: LocalDate,
    zone: ZoneId,
    onDismiss: () -> Unit,
    converter: CurrencyConverter = CurrencyConverter(settings[Keys.currency], null),
    onSave: suspend (SavingsEdit) -> Boolean,
) {
    val debt = kind == AccountKind.Debt
    val mainCurrency = settings[Keys.currency].uppercase()
    val storedCurrency = previous?.currency(mainCurrency) ?: mainCurrency
    var currency by rememberSaveable { mutableStateOf(storedCurrency) }
    var convertsAmounts by rememberSaveable { mutableStateOf(false) }
    var showCurrencies by rememberSaveable { mutableStateOf(false) }
    // A currency picked while the sentence has amounts, waiting on whether to convert them to it.
    var pendingCurrency by rememberSaveable { mutableStateOf<String?>(null) }
    val digits = Money.fractionDigits(currency)
    val decimalPoint = settings[Keys.numberEntryType] == 2
    val name = rememberTextFieldState(previous?.name.orEmpty())
    var pickedSymbol by rememberSaveable { mutableStateOf(previous?.icon) }
    val symbol = pickedSymbol ?: AccountIcons.guess(name.text.toString()).let {
        if (it == AccountIcons.DEFAULT) (if (debt) "creditcard" else "star") else it
    }
    // Keep the opening debt stable while editing, even if the ledger refreshes in the background.
    var originalOwedText by rememberSaveable { mutableStateOf(
        balance?.negate()?.max(BigDecimal.ZERO)?.setScale(digits, RoundingMode.HALF_UP)?.toPlainString().orEmpty()
    ) }
    val originalOwed = originalOwedText.toBigDecimalOrNull()
    val amount = rememberAmount(if (debt) originalOwed else previous?.targetAmount, digits, decimalPoint)
    val saved = rememberAmount(previous?.startingBalance.takeUnless { debt }, digits, decimalPoint)
    val rate = rememberAmount(previous?.interestRate, 2, decimalPoint)
    val payment = rememberAmount(previous?.paymentAmount, digits, decimalPoint)
    val amounts = mapOf(Field.Amount to amount, Field.Saved to saved, Field.Rate to rate, Field.Payment to payment)

    fun convertAmounts(to: String) {
        val now = Instant.now()
        fun converted(amount: BigDecimal) = converter.rounded(amount, currency, to, now)
        listOf(amount, saved, payment).forEach { state ->
            val value = converted(state.value.amount) ?: return@forEach
            state.value = AmountEntry.of(value, Money.fractionDigits(to), decimalPoint)
        }
        originalOwed?.let { owed -> converted(owed)?.let { originalOwedText = it.toPlainString() } }
        currency = to
        convertsAmounts = to != storedCurrency
    }

    /** Takes up [to] with the amounts as they're typed, to the cents it has. */
    fun keepAmounts(to: String) {
        listOf(amount, saved, payment).forEach { state ->
            val places = Money.fractionDigits(to)
            state.value = AmountEntry.of(state.value.amount.setScale(places, RoundingMode.HALF_UP), places, decimalPoint)
        }
        currency = to
        // What's owed has to come out as the number that's kept, whatever its transactions convert to.
        originalOwedText = ""
        convertsAmounts = false
    }

    fun pickCurrency(code: String) {
        val hasAmounts = listOf(amount, saved, payment).any { it.value.amount.signum() != 0 }
        when {
            code == currency -> Unit
            hasAmounts && converter.rounded(BigDecimal.ONE, currency, code, Instant.now()) != null -> pendingCurrency = code
            else -> keepAmounts(code)
        }
    }

    var deadlineDay by rememberSaveable { mutableStateOf(previous?.targetDate?.atZone(zone)?.toLocalDate()?.toEpochDay() ?: today.plusYears(1).toEpochDay()) }
    val deadline = LocalDate.ofEpochDay(deadlineDay)
    // Keep the minimum steady while scrolling, including when an existing deadline has already passed.
    val earliestDeadline = rememberSaveable { minOf(today.plusDays(1), deadline).toEpochDay() }
    val deadlineRange = LocalDate.ofEpochDay(earliestDeadline)..maxOf(today.plusDays(1).plusYears(30), deadline)
    var timing by rememberSaveable {
        mutableStateOf(when {
            previous?.repeatsMonthly == true -> Timing.Monthly
            previous?.targetDate != null -> Timing.ByDate
            else -> Timing.AnyTime
        })
    }
    var reminder by rememberSaveable {
        mutableIntStateOf(savingsReminderDays(settings[Keys.savingsReminderDays])[previous?.id] ?: 0)
    }
    var details by rememberSaveable { mutableStateOf(previous != null) }
    var active by rememberSaveable { mutableStateOf<Field?>(null) }
    var showTiming by remember { mutableStateOf(false) }
    var calendarSheet by rememberSaveable { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var problemCount by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    val feedback = LocalHapticFeedback.current
    val haptics = settings[Keys.haptics]
    val haptic: (HapticFeedbackType) -> Unit = { if (haptics != 0) feedback.performHapticFeedback(it) }

    fun report(message: String) {
        haptic(HapticFeedbackType.Reject)
        problem = message
        problemCount++
    }

    fun validName(): Boolean {
        val text = name.text.toString().trim()
        val issue = when {
            text.isEmpty() -> t("Missing Name")
            accounts.any { it.id != previous?.id && it.name.sameAccountName(text) } -> t("Duplicate Name")
            else -> return true
        }
        report(issue)
        return false
    }

    fun showDetails() {
        if (!validName()) return
        problem = null
        keyboard?.hide()
        focus.clearFocus()
        details = true
        if (previous == null && amount.value.amount.signum() == 0) active = Field.Amount
    }

    fun showName() {
        active = null
        showTiming = false
        details = false
    }

    fun missingAmount() = amount.value.amount.signum() <= 0 && (previous == null || !debt)

    fun submit(close: () -> Unit) {
        if (saving || !validName()) return
        if (missingAmount()) {
            report(t("Missing Amount"))
            active = Field.Amount
            return
        }

        val named = name.text.toString().trim()
        val base = previous ?: Account(name = named)
        val draft = base.copy(
            name = named,
            symbol = symbol,
            kind = kind,
            // One without a currency of its own follows the main one, so it stays that way until another is picked.
            currencyCode = if (base.currencyCode == null && currency == mainCurrency) null else currency,
            targetAmount = if (debt) base.targetAmount else amount.value.amount,
            targetDate = deadline.takeIf { !debt && timing == Timing.ByDate }?.atStartOfDay(zone)?.toInstant(),
            repeatsMonthly = !debt && timing == Timing.Monthly,
            interestRate = if (debt) rate.value.amount else base.interestRate,
            paymentAmount = if (debt) payment.value.amount else base.paymentAmount,
        )
        val opening = if (debt) amount.value.amount.takeUnless { originalOwed?.compareTo(it) == 0 } else saved.value.amount
        val day = reminder.takeIf { it != 0 }

        saving = true
        scope.launch {
            try {
                if (onSave(SavingsEdit(draft, opening, day, convertsAmounts))) {
                    haptic(HapticFeedbackType.Confirm)
                    if (day != null && Build.VERSION.SDK_INT >= 33) {
                        permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    }
                    close()
                } else {
                    report(t("Some exchange rates are missing. Refresh them in Settings and try again."))
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Problems.reportSave(error)
            } finally {
                saving = false
            }
        }
    }

    // What's moved in or out of a goal since it began, in the currency picked.
    val movedSince = remember(currency, balance, previous) {
        (balance.orZero() - previous?.startingBalance.orZero()).let { converter.rounded(it, storedCurrency, currency, Instant.now()) ?: it }
    }

    LaunchedEffect(problemCount) {
        if (problem != null) {
            delay(2_000)
            problem = null
        }
    }

    val compact = LocalWindowInfo.current.containerDpSize.height < 750.dp
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val title = when {
        debt && previous == null -> t("New Debt")
        debt -> t("Edit Debt")
        previous == null -> t("New Goal")
        else -> t("Edit Goal")
    }

    fun openCalendar() {
        if (compact) calendarSheet = true else active = Field.Deadline
    }

    fun finishField(field: Field) {
        scope.launch {
            delay(300)
            if (active == field) active = null
        }
    }

    DimePageSheet(onDismiss, locked = saving) { close ->
        Column(Modifier.fillMaxSize().background(Dime.colors.primaryBackground).imePadding()) {
            val back = details == (previous == null)
            Box(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp).fillMaxWidth().height(44.dp),
                contentAlignment = Alignment.Center) {
                GlassIconButton(
                    if (back) R.drawable.ic_sf_chevron_left else R.drawable.ic_sf_xmark,
                    if (back) t("Back") else t("Close"),
                    {
                        if (!saving) when {
                            back && details -> showName()
                            back -> showDetails()
                            else -> close()
                        }
                    },
                    modifier = Modifier.align(Alignment.CenterStart),
                )
                if (problem != null) {
                    GlassToast(problem.orEmpty(), if (details) R.drawable.ic_sf_centsign_circle else R.drawable.ic_sf_character_cursor_ibeam, Dime.colors.alertRed)
                } else if (!details) {
                    Text(title, style = appFont(20, FontWeight.SemiBold), color = Dime.colors.primaryText)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.align(Alignment.CenterEnd)) {
                    if (problem == null) CurrencyToken(currency) { if (!saving) { active = null; showCurrencies = true } }
                    if (details && previous != null) {
                        GlassIconButton(R.drawable.ic_sf_pencil, "${t("Edit")}, ${t("Name")}", { if (!saving) showName() })
                    }
                }
            }

            AnimatedContent(
                targetState = details,
                modifier = Modifier.weight(1f).fillMaxWidth(),
                transitionSpec = {
                    val direction = if (targetState) 1 else -1
                    (slideInHorizontally { it * direction } + fadeIn()) togetherWith
                        (slideOutHorizontally { -it * direction } + fadeOut())
                },
                label = "savings editor step",
            ) { showingDetails ->
                if (!showingDetails) {
                    SavingsNamePage(name, symbol, debt, previous == null, bottomInset, { pickedSymbol = it }, ::showDetails)
                } else {
                    Column(Modifier.fillMaxSize()) {
                        Column(
                            modifier = Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())
                                .padding(horizontal = 20.dp, vertical = 20.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            SavingsSentence(
                                debt, currency, amounts.mapValues { it.value.value }, active,
                                amountError = problem != null && active == Field.Amount && missingAmount(),
                                timing, deadline, showTiming, reminder,
                                onToggle = { field -> active = if (active == field) null else field },
                                onTimingMenu = { active = null; showTiming = it },
                                onTiming = { selected ->
                                    haptic(HapticFeedbackType.SegmentTick)
                                    showTiming = false
                                    timing = selected
                                    if (selected == Timing.ByDate) openCalendar()
                                },
                                onClear = { field ->
                                    haptic(HapticFeedbackType.SegmentTick)
                                    if (field == Field.Reminder) reminder = 0
                                    else amounts.getValue(field).let { it.value = AmountEntry(it.value.fractionDigits, decimalPoint) }
                                },
                            )
                            savingsHint(debt, timing, today, deadline, currency, settings[Keys.showCents],
                                amount.value.amount, saved.value.amount + movedSince,
                                rate.value.amount, payment.value.amount,
                            )?.let { Text(it, style = appFont(17, FontWeight.Medium), color = Dime.colors.subtitleText) }
                        }

                        when (val field = active) {
                            null -> CreateButton(
                                if (previous != null) t("Save") else if (debt) t("Add Debt") else t("Add Goal"),
                                { submit(close) },
                                Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 8.dp + bottomInset),
                            )
                            Field.Deadline -> DeadlinePicker(deadline, today, deadlineRange, settings[Keys.firstWeekday],
                                Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 15.dp + bottomInset),
                            ) {
                                deadlineDay = it.toEpochDay()
                                haptic(HapticFeedbackType.SegmentTick)
                                finishField(Field.Deadline)
                            }
                            Field.Reminder -> DayGrid(
                                reminder, Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 15.dp + bottomInset),
                                dayTitle = ::reminderDayLabel,
                            ) {
                                reminder = it
                                haptic(HapticFeedbackType.SegmentTick)
                                finishField(Field.Reminder)
                            }
                            else -> {
                                val value = amounts.getValue(field)
                                Box(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = bottomInset)) {
                                    NumberPad(value.value, onEntryChange = { change ->
                                        val entry = value.value
                                        val editable = if (entry.amount.scale() > entry.fractionDigits)
                                            entry.copy(amount = entry.amount.setScale(entry.fractionDigits, RoundingMode.DOWN))
                                        else entry
                                        value.value = change(editable)
                                        problem = null
                                    }, onSubmit = {
                                        if (field == Field.Amount && missingAmount()) report(t("Missing Amount"))
                                        else {
                                            haptic(HapticFeedbackType.SegmentTick)
                                            active = null
                                        }
                                    }, haptic = haptic, keyHaptics = haptics == 2)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (showCurrencies) CurrencyPickerSheet(currency, listOf(mainCurrency), onSelect = ::pickCurrency, onDismiss = { showCurrencies = false })
    pendingCurrency?.takeUnless { showCurrencies }?.let { code ->
        ConfirmationSheet(t("Currency"), "$currency → $code", onDismiss = { pendingCurrency = null }) { dismiss ->
            CapsuleButton(t("Convert to %@", code), Dime.colors.lightIcon, Dime.colors.darkBackground) {
                convertAmounts(code)
                dismiss()
            }
            CapsuleButton(t("Keep the Same Amounts"), Dime.colors.primaryText, Dime.colors.glassTint) {
                keepAmounts(code)
                dismiss()
            }
            CapsuleButton(t("Cancel"), Dime.colors.primaryText, Dime.colors.glassTint, dismiss)
        }
    }
    if (calendarSheet) {
        DimeSheet(onDismiss = { calendarSheet = false }) { close ->
            Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
                SheetHeader(t("Deadline"), close) { SheetConfirmButton(t("Done"), close) }
                DeadlinePicker(deadline, today, deadlineRange, settings[Keys.firstWeekday], Modifier.padding(top = 8.dp)) {
                    deadlineDay = it.toEpochDay()
                    haptic(HapticFeedbackType.SegmentTick)
                    scope.launch { delay(300); close() }
                }
            }
        }
    }
}

/** The currency every amount in the sentence is in. */
@Composable
private fun CurrencyToken(currency: String, onClick: () -> Unit) = Row(
    verticalAlignment = Alignment.CenterVertically,
    horizontalArrangement = Arrangement.spacedBy(4.dp),
    modifier = Modifier
        .height(44.dp)
        .clip(CircleShape)
        .clickable(role = Role.Button, onClick = onClick)
        .clearAndSetSemantics { contentDescription = "${t("Currency")}, $currency" }
        .padding(horizontal = 8.dp),
) {
    Text(currency, style = appFont(17, FontWeight.SemiBold), color = Dime.colors.subtitleText)
    Icon(painterResource(R.drawable.ic_sf_chevron_up_chevron_down), null, tint = Dime.colors.subtitleText, modifier = Modifier.size(12.dp))
}

@Composable
private fun SavingsNamePage(
    name: TextFieldState,
    symbol: String,
    debt: Boolean,
    new: Boolean,
    bottomInset: Dp,
    onIcon: (String) -> Unit,
    onNext: () -> Unit,
) {
    val colors = Dime.colors
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val focus = remember { FocusRequester() }
    val density = LocalDensity.current
    val imeHeight = with(density) { WindowInsets.ime.exclude(WindowInsets.navigationBars).getBottom(density).toDp() }
    var keyboardHeight by remember { mutableStateOf(0.dp) }
    if (imeHeight > keyboardHeight) keyboardHeight = imeHeight
    var choosingIcon by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val nameStyle = appFont(17, FontWeight.Medium)

    LaunchedEffect(Unit) { if (!choosingIcon) focus.requestFocus() }
    BackHandler(enabled = choosingIcon) {
        choosingIcon = false
        focus.requestFocus()
        keyboard?.show()
    }

    Column(Modifier.fillMaxSize().padding(start = 20.dp, end = 20.dp, bottom = 16.dp + if (imeHeight == 0.dp) bottomInset else 0.dp)) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.verticalScroll(rememberScrollState()).padding(vertical = 16.dp)) {
                Box(Modifier.size(96.dp).glassField(RoundedCornerShape(28.dp), choosingIcon)
                    .clickable(role = Role.Button) {
                        focusManager.clearFocus()
                        keyboard?.hide()
                        choosingIcon = true
                    }
                    .semantics { contentDescription = t("Icon") },
                    contentAlignment = Alignment.Center,
                ) { AccountIcon(symbol, colors.primaryText, size = 38.dp) }
                Text(t(if (debt) "What are you paying off?" else "What are you saving for?"),
                    modifier = Modifier.padding(top = 16.dp), style = nameStyle, color = colors.subtitleText, textAlign = TextAlign.Center)
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            BasicTextField(
                state = name,
                inputTransformation = InputTransformation.maxLengthTrim(50),
                lineLimits = TextFieldLineLimits.SingleLine,
                textStyle = nameStyle.copy(color = colors.primaryText),
                cursorBrush = SolidColor(colors.primaryText),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = if (new) ImeAction.Next else ImeAction.Done),
                onKeyboardAction = { onNext() },
                modifier = Modifier.weight(1f).height(50.dp).glassField(CircleShape, !choosingIcon)
                    .padding(horizontal = 18.dp).focusRequester(focus).onFocusChanged { if (it.isFocused) choosingIcon = false },
                decorator = { field ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (name.text.isEmpty()) Text(t(if (debt) "Debt Name" else "Goal Name"),
                            style = nameStyle, color = colors.subtitleText.copy(alpha = 0.6f))
                        field()
                    }
                },
            )
            GlassIconButton(
                if (new) R.drawable.ic_sf_arrow_right else R.drawable.ic_sf_checkmark,
                t(if (new) "Next" else "Done"), onNext, Modifier.size(50.dp),
                foreground = colors.lightIcon, tint = colors.darkBackground, iconSize = 20.dp,
            )
        }
        if (choosingIcon) {
            val iconsHeight = if (keyboardHeight >= 200.dp) maxOf(240.dp, keyboardHeight) else 270.dp
            Box(Modifier.fillMaxWidth().heightIn(max = iconsHeight).verticalScroll(rememberScrollState())) {
                AccountIconGrid(symbol, onPick = {
                    onIcon(it)
                    scope.launch {
                        delay(250)
                        if (choosingIcon) {
                            choosingIcon = false
                            focus.requestFocus()
                            keyboard?.show()
                        }
                    }
                }, modifier = Modifier.padding(top = 24.dp, bottom = 4.dp))
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SavingsSentence(
    debt: Boolean,
    currency: String,
    amounts: Map<Field, AmountEntry>,
    active: Field?,
    amountError: Boolean,
    timing: Timing,
    deadline: LocalDate,
    showTiming: Boolean,
    reminder: Int,
    onToggle: (Field) -> Unit,
    onTimingMenu: (Boolean) -> Unit,
    onTiming: (Timing) -> Unit,
    onClear: (Field) -> Unit,
) {
    val colors = Dime.colors
    @Composable
    fun Word(text: String) = Text(text, style = SentenceFont, color = colors.primaryText)

    @Composable
    fun Token(field: Field, label: String) {
        val entry = amounts.getValue(field)
        val focused = active == field
        val empty = entry.amount.signum() == 0
        val text = when {
            field == Field.Rate && empty && !focused -> t("no interest")
            field == Field.Rate -> t("%@%% a year", entry.localizedText())
            focused || empty -> Money.layout(currency).string(entry.localizedText())
            else -> Money.format(entry.amount, currency, showCents = entry.amount.stripTrailingZeros().scale() > 0)
        }
        SentenceToken(text, if (empty && !focused) colors.subtitleText else colors.primaryText,
            "$label, $text", { onToggle(field) }, focused = focused, error = amountError && field == Field.Amount,
            onClear = if (focused && !entry.isEmpty) ({ onClear(field) }) else null)
    }

    // Each phrase wraps as a group, and can wrap within itself on narrow screens or in longer translations.
    @Composable
    fun Phrase(lead: String, trailing: @Composable () -> Unit) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), itemVerticalAlignment = Alignment.CenterVertically) {
            Word(lead)
            trailing()
        }
    }

    @Composable
    fun Punctuated(mark: String, token: @Composable () -> Unit) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f, fill = false)) { token() }
            Word(mark)
        }
    }

    FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp),
        itemVerticalAlignment = Alignment.CenterVertically) {
        if (debt) {
            Phrase(t("I owe")) { Token(Field.Amount, t("Owed")) }
            Phrase(t("at")) { Punctuated(",") { Token(Field.Rate, t("Interest")) } }
            Phrase(t("paying")) { Token(Field.Payment, t("Monthly payment")) }
            Word(t("a month."))
        } else {
            Phrase(t("goal-sentence-save")) { Token(Field.Amount, t("Amount")) }
            Punctuated(",") {
                val text = if (timing == Timing.ByDate) t("by %@", deadline.display("yMMMd")) else t(timing.label)
                Box {
                    SentenceToken(text, colors.primaryText, "${t("When")}, $text",
                        { onTimingMenu(!showTiming) }, focused = active == Field.Deadline)
                    if (showTiming) GlassPopoverMenu(onDismiss = { onTimingMenu(false) }) {
                        Timing.entries.forEach { option ->
                            GlassPopoverRow(t(option.label), onClick = { onTiming(option) }, selected = option == timing)
                        }
                    }
                }
            }
            Phrase(t("starting with")) { Punctuated(".") { Token(Field.Saved, t("Already saved")) } }
        }
        Phrase(t("Remind me")) {
            val text = if (reminder == 0) t("never") else t("on the %@", reminderDayLabel(reminder))
            val focused = active == Field.Reminder
            Punctuated(".") {
                SentenceToken(text, if (reminder == 0 && !focused) colors.subtitleText else colors.primaryText,
                    "${t("Remind me")}, $text", { onToggle(Field.Reminder) }, focused = focused,
                    onClear = if (reminder != 0 && focused) ({ onClear(Field.Reminder) }) else null,
                    clearLabel = t("Clear"))
            }
        }
    }
}

@Composable
private fun DeadlinePicker(
    deadline: LocalDate, today: LocalDate, range: ClosedRange<LocalDate>, firstWeekday: Int,
    modifier: Modifier, onPick: (LocalDate) -> Unit,
) {
    GlassDatePicker(deadline.atStartOfDay(), today, firstWeekday, onSelect = { onPick(it.toLocalDate()) },
        onPick = {}, modifier = modifier, visibleWeeks = 5, days = range, showsTime = false, scrollBounds = range)
}

private fun savingsHint(
    debt: Boolean, timing: Timing, today: LocalDate, deadline: LocalDate, currency: String, showCents: Boolean,
    amount: BigDecimal, saved: BigDecimal, rate: BigDecimal, payment: BigDecimal,
): String? {
    fun estimate(value: BigDecimal) = Money.format(value, currency, showCents = showCents && value.abs() < BigDecimal.TEN)
    if (amount.signum() <= 0) return null
    if (debt) {
        if (payment.signum() <= 0) return null
        val projection = debtProjection(amount, rate, payment)
            ?: return t("That payment doesn't cover the interest, so this debt won't go down.")
        val date = projection.payoffDate(today).display("yMMMM")
        return if (projection.interest >= BigDecimal.ONE)
            t("Paid off around %@, with about %@ in interest.", date, estimate(projection.interest))
        else t("Paid off around %@.", date)
    }
    if (timing != Timing.ByDate) return null
    val remaining = amount - saved
    if (remaining < BigDecimal("0.005")) return t("Already saved.")
    return savingsPerMonth(remaining, today, deadline)?.let { t("≈ %@ a month", estimate(it)) }
}

private fun reminderDayLabel(day: Int): String =
    if (Locale.getDefault().language == "en") ordinal(day) else NumberFormat.getIntegerInstance().format(day)

private fun LocalDate.display(skeleton: String): String {
    val locale = Locale.getDefault()
    return format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, skeleton), locale))
}

private fun AmountEntry.localizedText(): String {
    val symbols = DecimalFormatSymbols.getInstance()
    return text.map {
        when (it) {
            '.' -> symbols.decimalSeparator
            in '0'..'9' -> symbols.zeroDigit + (it - '0')
            else -> it
        }
    }.joinToString("")
}

private fun BigDecimal?.orZero() = this ?: BigDecimal.ZERO

private val AmountEntrySaver = listSaver<AmountEntry, Any>(
    save = { listOf(it.fractionDigits, it.decimalPoint, it.amount.toPlainString(), it.editingDecimal, it.decimals) },
    restore = { AmountEntry(it[0] as Int, it[1] as Boolean, (it[2] as String).toBigDecimal(), it[3] as Boolean, it[4] as Int) },
)

@Composable
private fun rememberAmount(initial: BigDecimal?, digits: Int, decimalPoint: Boolean) =
    rememberSaveable(stateSaver = AmountEntrySaver) {
        val value = initial.orZero()
        mutableStateOf(AmountEntry.of(value, digits, decimalPoint).copy(amount = value))
    }
