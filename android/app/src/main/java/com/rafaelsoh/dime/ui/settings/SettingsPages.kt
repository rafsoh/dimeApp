package com.rafaelsoh.dime.ui.settings

import android.icu.text.MessageFormat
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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.GlassWindow
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Currencies
import com.rafaelsoh.dime.domain.LAST_DAY_OF_MONTH
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.currency.RateSource
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.GlassSegmentedPicker
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.AmountDisplay
import com.rafaelsoh.dime.ui.transaction.NumberPad
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.util.Locale

/** Runs a choice, then goes back after 0.4 seconds, so the checkmark is seen moving (as on iOS). */
@Composable
private fun choosing(back: () -> Unit): (() -> Unit) -> Unit {
    val scope = rememberCoroutineScope()
    return { choose ->
        choose()
        scope.launch {
            delay(400)
            back()
        }
    }
}

/** iOS `SettingsAppearanceView`. Android applies the theme at once, so iOS's "reload the app" footer is left out. */
@Composable
internal fun AppearancePage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val choose = choosing(back)
    SettingsPage(t("Appearance"), back) {
        Section {
            for ((raw, title) in SchemeTitles) {
                OptionRow(t(title), state.values[Keys.colourScheme] == raw, { choose { actions.set(Keys.colourScheme, raw) } }, divider = raw < 2)
            }
        }
    }
}

/** iOS `SettingsCurrencyView`, with a search field. Picking another currency asks how to change to it once there's data. */
@Composable
internal fun CurrencyPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val colors = Dime.colors
    val current = state.values[Keys.currency]
    val all = remember { Currencies.all(current) }
    val query = rememberTextFieldState()
    val shown = Currencies.search(all, query.text.toString())
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    // The current currency near the middle of the screen, as iOS scrolls to it.
    val list = rememberLazyListState(initialFirstVisibleItemIndex = (all.indexOfFirst { it.code == current } - 5).coerceAtLeast(0))

    PageHeader(topEdge + HeaderBar, { SheetHeader(t("Primary Currency"), back, back = true) }) {
        LazyColumn(
            state = list,
            contentPadding = PaddingValues(start = PageInset, end = PageInset, top = topEdge + HeaderBar + 12.dp, bottom = tabBarClearance()),
            modifier = Modifier.fillMaxSize().glassSource(),
        ) {
            item(key = "about") { SectionFooter(t("Main and every account without a currency of its own use your primary currency. Totals across accounts are shown in it too."), Modifier.padding(bottom = 14.dp)) }
            item(key = "search") { SearchField(query) }
            itemsIndexed(shown, key = { _, it -> it.code }) { index, currency ->
                val last = index == shown.lastIndex
                val shape = RoundedCornerShape(
                    topStart = if (index == 0) 22.dp else 0.dp, topEnd = if (index == 0) 22.dp else 0.dp,
                    bottomStart = if (last) 22.dp else 0.dp, bottomEnd = if (last) 22.dp else 0.dp,
                )
                Box(Modifier.background(colors.settings, shape).padding(horizontal = RowInset)) {
                    OptionRow(currency.name, currency.code == current, { if (!state.working) actions.changeCurrency(currency.code) }, divider = !last) {
                        Text(currency.code, style = appFont(17, FontWeight.SemiBold), color = colors.subtitleText, maxLines = 1, modifier = Modifier.width(45.dp))
                    }
                }
            }
            if (shown.isEmpty()) item(key = "none") { SectionFooter(t("Try a different search query!")) }
        }
    }
}

@Composable
private fun SearchField(query: TextFieldState) {
    val colors = Dime.colors
    val style = appFont(17)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.padding(bottom = 16.dp).fillMaxWidth().height(44.dp).glass(CircleShape).padding(horizontal = 14.dp),
    ) {
        Icon(painterResource(R.drawable.ic_search), contentDescription = null, tint = colors.subtitleText, modifier = Modifier.size(18.dp))
        BasicTextField(
            state = query,
            textStyle = style.copy(color = colors.primaryText),
            lineLimits = TextFieldLineLimits.SingleLine,
            cursorBrush = SolidColor(colors.primaryText),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            modifier = Modifier.weight(1f),
            decorator = { field ->
                Box {
                    if (query.text.isEmpty()) Text(t("Search"), style = style, color = colors.subtitleText)
                    field()
                }
            },
        )
    }
}

/** iOS `SettingsExchangeRatesView`. */
@Composable
internal fun ExchangeRatesPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val rates = state.rates
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }

    SettingsPage(t("Exchange Rates"), back) {
        Section {
            ValueRow(t("Source"), rates.source?.title ?: t("None yet"), divider = true)
            ValueRow(t("Last Updated"), rates.lastUpdated?.let { dateTimeText(it, state.zone) } ?: t("Never"), divider = true)
            ValueRow(t("Days Saved"), rates.days.toString(), divider = false)
        }
        SectionFooter(t("Rates come from fawazahmed0/exchange-api, and from Frankfurter (European Central Bank) for dates before March 2024. Each transaction is converted at the rate on its own date. Rates are kept on this device only and are never added to your data or iCloud."))

        Section(Modifier.padding(top = SectionSpacing)) {
            ButtonRow(t("Refresh Rates"), enabled = !refreshing, onClick = {
                scope.launch {
                    refreshing = true
                    // A refresh can finish almost at once, which would only flash the spinner.
                    val result = async { actions.refreshRates() }
                    delay(2_000)
                    failed = (result.await()?.failedRequests ?: 0) > 0
                    refreshing = false
                }
            }) { if (refreshing) Spinner() }
        }
        if (failed) SectionFooter(t("Some rates couldn't be downloaded. Dime will try again later, and amounts without a rate are left out of totals until then."))
    }
}

private val RateSource.title get() = when (this) {
    RateSource.CurrencyApi -> "fawazahmed0/exchange-api"
    RateSource.Frankfurter -> "Frankfurter (European Central Bank)"
}

@Composable
internal fun Spinner() = CircularProgressIndicator(Modifier.size(20.dp), color = Dime.colors.subtitleText, strokeWidth = 2.dp)

/** iOS `SettingsWeekStartView`. */
@Composable
internal fun TimeFramesPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val choose = choosing(back)
    val locale = Locale.getDefault()
    val ordinal = remember(locale) { MessageFormat("{0,ordinal}", locale) }

    SettingsPage(t("Time Frames"), back) {
        SectionHeader(t("Start of Week"))
        Section {
            for (weekday in 1..7) {
                // Standalone and capitalised, for languages like French that lowercase weekdays.
                val name = DayOfWeek.SUNDAY.plus(weekday - 1L).getDisplayName(TextStyle.FULL_STANDALONE, locale).replaceFirstChar { it.titlecase(locale) }
                OptionRow(name, state.values[Keys.firstWeekday] == weekday, { choose { actions.set(Keys.firstWeekday, weekday) } }, divider = weekday < 7)
            }
        }
        SectionHeader(t("Start of Month"), Modifier.padding(top = SectionSpacing))
        Section {
            // 1st to 28th, which every month has, then the last day, which months reach on different days.
            for (day in (1..28) + LAST_DAY_OF_MONTH) {
                val title = if (day == LAST_DAY_OF_MONTH) t("Last day of month") else t("%@ of month", ordinal.format(arrayOf(day)).replace(".", ""))
                OptionRow(title, state.values[Keys.firstDayOfMonth] == day, { choose { actions.set(Keys.firstDayOfMonth, day) } }, divider = day != LAST_DAY_OF_MONTH)
            }
        }
    }
}

/** iOS `SettingsUpcomingView`, without its list of what's coming up, which the log already shows. */
@Composable
internal fun UpcomingPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    SettingsPage(t("Upcoming Logs"), back) {
        Section {
            ToggleRow(t("Display on Log Page"), state.values[Keys.showUpcomingTransactions], { on ->
                actions.set(Keys.showUpcomingTransactions, on)
                if (!on) actions.set(Keys.showUpcomingTransactionsWhenUpcoming, false)
            }, modifier = Modifier.divider())
            ToggleRow(t("Limit to 14-Day Outlook"), state.values[Keys.showUpcomingTransactionsWhenUpcoming], { actions.set(Keys.showUpcomingTransactionsWhenUpcoming, it) })
        }
        SectionFooter(t("Don't worry, even if you do hide them there, you will aways be able to find all upcoming transactions right here."))
    }
}

/** iOS `SettingsHapticsView`: choosing a level plays it. */
@Composable
internal fun HapticsPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    SettingsPage(t("Haptic Feedback"), back) {
        Section {
            HapticTitles.forEachIndexed { level, title ->
                OptionRow(t(title), state.values[Keys.haptics] == level, {
                    actions.set(Keys.haptics, level)
                    if (level > 0) haptics.performHapticFeedback(if (level == 2) HapticFeedbackType.LongPress else HapticFeedbackType.SegmentTick)
                }, divider = level < HapticTitles.lastIndex)
            }
        }
        SectionFooter(t("The 'Excessive' mode makes the entire numpad haptic."))
    }
}

/** iOS `SettingsGoofyView`, with the experiments Android has. */
@Composable
internal fun FeatureLabPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    SettingsPage(t("Feature Lab"), back) {
        Section { ToggleRow(t("Budget Rows"), state.values[Keys.budgetViewStyle], { actions.set(Keys.budgetViewStyle, it) }) }
        SectionFooter(t("Experimental features - proceed with caution."))
        Section(Modifier.padding(top = SectionSpacing)) {
            ToggleRow(t("Replace Time Label"), state.values[Keys.swapTimeLabel], { actions.set(Keys.swapTimeLabel, it) })
        }
        SectionFooter(t("Swaps the time label of each transaction with its category name. However, if you do not manually input a note for each transaction - in which case the note is the category name by default - duplicate text will appear."))
    }
}

/** iOS `SettingsNumberEntryView`: the two ways of typing amounts, with a number pad to try them. It covers the tab bar. */
@Composable
internal fun NumberEntryPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    Dialog(onDismissRequest = back, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        GlassWindow {
            NumberEntryContent(state, actions, back)
        }
    }
}

@Composable
internal fun NumberEntryContent(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val colors = Dime.colors
    val type = state.values[Keys.numberEntryType]
    val currency = state.values[Keys.currency]
    val haptics = LocalHapticFeedback.current
    val level = state.values[Keys.haptics]
    var entry by remember(type, currency) { mutableStateOf(AmountEntry(Money.fractionDigits(currency), decimalPoint = type == 2)) }

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier.fillMaxSize().background(colors.primaryBackground).statusBarsPadding().navigationBarsPadding(),
    ) {
        SheetHeader(t("Number Entry Method"), back, Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp), back = true)
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.weight(1f).padding(start = PageInset, end = PageInset, top = 8.dp, bottom = 20.dp),
        ) {
            Box(Modifier.padding(25.dp)) {
                GlassSegmentedPicker(type, listOf(1 to t("Type 1"), 2 to t("Type 2")), { actions.set(Keys.numberEntryType, it) })
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(horizontal = 25.dp)) {
                Text(t(if (type == 1) "\"Pre-dotted\"" else "\"Cent-less\""), style = appFont(22, FontWeight.SemiBold), color = colors.primaryText)
                Text(
                    t(if (type == 1) "If you're too lazy to add a decimal point, I gotchu covered." else "If your transactions usually amount to whole numbers - this one is for you."),
                    style = appFont(15, FontWeight.Medium),
                    color = colors.subtitleText,
                    textAlign = TextAlign.Center,
                )
            }
            Spacer(Modifier.weight(1f))
            AmountDisplay(entry, currency) { entry = it(entry) }
            Spacer(Modifier.weight(1f))
            NumberPad(
                entry = entry,
                onEntryChange = { entry = it(entry) },
                onSubmit = {
                    if (level > 0) haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                    entry = AmountEntry(entry.fractionDigits, entry.decimalPoint)
                },
                haptic = { if (level > 0) haptics.performHapticFeedback(it) },
                keyHaptics = level == 2,
            )
        }
    }
}
