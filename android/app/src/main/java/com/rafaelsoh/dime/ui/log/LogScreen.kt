package com.rafaelsoh.dime.ui.log

import com.rafaelsoh.dime.ui.components.DeleteTransactionSheet
import com.rafaelsoh.dime.domain.repeatRole
import com.rafaelsoh.dime.domain.paymentsLeft
import com.rafaelsoh.dime.domain.isNextPayment
import com.rafaelsoh.dime.domain.RepeatNote
import com.rafaelsoh.dime.domain.DeleteAction
import com.rafaelsoh.dime.ui.components.FirstThatFits
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.account.BalanceAdjustmentSheet
import com.rafaelsoh.dime.domain.rounded
import com.rafaelsoh.dime.ui.account.AccountBalances
import com.rafaelsoh.dime.ui.account.AccountEditor
import com.rafaelsoh.dime.domain.isTransferBetweenAccounts
import com.rafaelsoh.dime.domain.isBalanceAdjustment
import com.rafaelsoh.dime.domain.adjustsBalance
import androidx.compose.ui.unit.sp
import androidx.compose.ui.draw.rotate
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.BoxWithConstraints
import android.text.format.DateFormat
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.CategorySlice
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.dayLabel
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.signedText
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.account.AccountPickerSheet
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.DayHeader
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.GlassSegmentedPicker
import com.rafaelsoh.dime.domain.Periods
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.ui.components.DatePeriodBar
import com.rafaelsoh.dime.ui.components.DatePeriodMenu
import com.rafaelsoh.dime.ui.components.PopoverIcon
import com.rafaelsoh.dime.ui.components.RowAction
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import com.rafaelsoh.dime.ui.transaction.CategoryPickerSheet
import com.rafaelsoh.dime.ui.transaction.GlassDatePicker
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** The Log tab (iOS `LogView`). [onEdit] opens a transaction, by id, for editing. */
@Composable
fun LogScreen(onEdit: (String) -> Unit, onEditNext: (String) -> Unit = onEdit, startsSearching: Boolean = false) {
    val app = dimeApp()
    val viewModel = viewModel { LogViewModel(app.dao, app.settings, app.exchangeRates) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    LogContent(
        state = state,
        onEdit = onEdit,
        onEditNext = onEditNext,
        onDelete = viewModel::delete,
        onTimeFrame = { viewModel.setTimeFrame(it) },
        onTotal = { viewModel.setTotal(it) },
        onSearch = viewModel::search,
        onFilter = viewModel::setFilter,
        onSaveAccount = { viewModel.save(it) },
        startsSearching = startsSearching,
    )
}

/**
 * A deletion waiting for the person to confirm it. [upcoming] for the next payment of a repeat, after [transaction],
 * which is logged already. [stopsOnly] for Stop Recurring, which deletes nothing.
 */
internal data class Deletion(val transaction: Transaction, val title: String, val upcoming: Boolean, val stopsOnly: Boolean = false)

/**
 * The log under iOS's header: search, the filter's tag, and the filter menu. Searching swaps the list for the search's
 * results, starting from a prompt; a filter other than all entries swaps the totals for its list, with its controls
 * floating over the tab bar.
 */
@Composable
fun LogContent(
    state: LogState,
    onEdit: (String) -> Unit,
    onDelete: (Transaction, DeleteAction, upcoming: Boolean) -> Unit,
    onTimeFrame: (LogTimeFrame) -> Unit,
    onTotal: (LogTotal) -> Unit,
    /** Edits the payment after one that's logged already, from the upcoming section. */
    onEditNext: (String) -> Unit = onEdit,
    onSearch: (String) -> Unit = {},
    onFilter: ((LogFilter) -> LogFilter) -> Unit = {},
    onSaveAccount: (Account) -> Unit = {},
    startsSearching: Boolean = false,
) {
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    // Picked in the upcoming section, where a row is the payment after one that's logged already.
    var selectedNext by rememberSaveable { mutableStateOf(false) }
    var deletion by remember { mutableStateOf<Deletion?>(null) }
    BoxWithConstraints(Modifier.fillMaxSize().background(Dime.colors.primaryBackground)) {
        // iOS `LogSplitView`: on a wide screen a tap shows a transaction beside the log rather than opening it.
        val split = maxWidth >= 700.dp && state.loaded && !state.isEmpty
        Row {
            Box(Modifier.weight(1f)) {
                LogPane(
                    state,
                    { id, next -> if (split) { selected = id; selectedNext = next } else if (next) onEditNext(id) else onEdit(id) },
                    { id, next -> if (next) onEditNext(id) else onEdit(id) },
                    selected.takeIf { split }, { deletion = it },
                    { onDelete(it, DeleteAction.Delete, false) }, onTimeFrame, onTotal, onSearch, onFilter, onSaveAccount, startsSearching,
                )
            }
            if (split) {
                Box(Modifier.fillMaxHeight().width(1.dp).background(Dime.colors.outline))
                LogDetailPane(state, selected?.let(state::transaction), if (selectedNext) onEditNext else onEdit, { deletion = it }, upcoming = selectedNext, modifier = Modifier.width(if (this@BoxWithConstraints.maxWidth >= 900.dp) 400.dp else 320.dp))
            }
        }
    }
    deletion?.let {
        val act = { action: DeleteAction ->
            deletion = null
            onDelete(it.transaction, action, it.upcoming)
        }
        if (it.stopsOnly) ConfirmationSheet(
            title = t("Stop Recurring?"), message = RepeatNote.laterPaymentsStop, destructiveTitle = t("Stop Recurring"),
            onConfirm = { act(DeleteAction.StopRepeat) }, onDismiss = { deletion = null },
        ) else DeleteTransactionSheet(
            title = t("Delete '%@'?", it.title),
            role = it.transaction.repeatRole(state.repeating, state.now, state.zone, it.upcoming),
            transfer = it.transaction.isTransfer,
            upcoming = it.upcoming,
            onAction = act,
            onDismiss = { deletion = null },
        )
    }
}

/** The log itself. [onOpen] is a tap on a row and [onEdit] its menu's Edit; [selected] is the row shown beside it. */
@Composable
private fun LogPane(
    state: LogState,
    onOpen: (String, Boolean) -> Unit,
    onEdit: (String, Boolean) -> Unit,
    selected: String?,
    onAskDelete: (Deletion) -> Unit,
    onDelete: (Transaction) -> Unit,
    onTimeFrame: (LogTimeFrame) -> Unit,
    onTotal: (LogTotal) -> Unit,
    onSearch: (String) -> Unit,
    onFilter: ((LogFilter) -> LogFilter) -> Unit,
    onSaveAccount: (Account) -> Unit,
    startsSearching: Boolean,
) {
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = tabBarClearance()
    var searching by rememberSaveable { mutableStateOf(startsSearching || state.query.isNotEmpty()) }
    LaunchedEffect(startsSearching) { if (startsSearching) searching = true }
    val keyboard = LocalSoftwareKeyboardController.current
    val field = rememberTextFieldState(state.query)
    LaunchedEffect(field) { snapshotFlow { field.text.toString() }.collect(onSearch) }
    val closeSearch = {
        keyboard?.hide()
        searching = false
        field.clearText()
    }
    BackHandler(enabled = searching, onBack = closeSearch)
    val filter = state.filter.type
    val pull = rememberPullToSearch { searching = true }
    var adjusting by remember { mutableStateOf<Account?>(null) }
    var editingAccount by remember { mutableStateOf<Account?>(null) }

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        // No logs at all: iOS shows only the empty state, without the header.
        if (state.loaded && state.days.isEmpty() && state.upcoming.isEmpty() && !searching && filter == LogFilterType.All) {
            EmptyStateView(R.drawable.ic_sf_tray, "No logs yet", Modifier.padding(top = topEdge, bottom = bottom))
            return@Box
        }
        if (!state.loaded) return@Box

        // The tap changes with the width, so it isn't remembered.
        val actions = RowActions(onOpen, onEdit, onDelete, onAskDelete, selected)
        val cards = AccountCardActions(
            adjust = { adjusting = it },
            filter = { account -> onFilter { it.copy(type = LogFilterType.Account, accountId = account.id) } },
            edit = { editingAccount = it },
        )
        val headerBottom = topEdge + HEADER_HEIGHT
        val top = headerBottom + 12.dp
        // The filter's bar floats over the tab bar, so the list scrolls clear of it too.
        val listBottom = bottom + if (filter in BarFilters) 56.dp else 0.dp

        if (searching && (state.query.isBlank() || state.days.isEmpty())) {
            val searchInsets = WindowInsets.ime.union(WindowInsets(bottom = bottom))
            val title = if (state.query.isBlank()) {
                t("Search by note, category, amount or date")
            } else {
                "No results for “${state.query.trim()}”"
            }
            EmptyStateView(
                R.drawable.ic_search,
                title,
                Modifier.padding(top = headerBottom).windowInsetsPadding(searchInsets).glassSource(),
            )
        } else LazyColumn(
            contentPadding = PaddingValues(top = top, bottom = listBottom),
            modifier = Modifier.fillMaxSize().then(if (searching) Modifier else Modifier.pullToSearch(pull)).imePadding().glassSource(),
        ) {
            if (searching) {
                logDays(state, actions)
                return@LazyColumn
            }

            if (filter == LogFilterType.All) {
                item(key = "summary") { LogSummaryHeader(state, onTimeFrame, onTotal, cards, Modifier.padding(bottom = 8.dp)) }
            }
            if (state.upcoming.isNotEmpty()) {
                item(key = "upcoming") {
                    DayHeader(t("UPCOMING"), state.upcomingTotal?.signedText(state.options.currency, state.options.showCents).orEmpty(), Modifier.padding(horizontal = 30.dp))
                }
                upcomingRows(state, actions)
                item(key = "upcoming-end") { Spacer(Modifier.height(18.dp + 8.dp)) }
            }
            if (state.days.isEmpty() && state.upcoming.isEmpty()) {
                item(key = "filter-empty") {
                    val (icon, title) = filterEmptyState(state)
                    EmptyStateView(icon, title, Modifier.fillParentMaxSize().padding(bottom = top))
                }
            } else {
                // A single day needs no heading: the stepper names it.
                logDays(state, actions, headings = filter != LogFilterType.Date || state.filter.dateFrame != TimeFrame.Day)
            }
        }

        LogHeader(state, searching, field, pull, onStartSearch = { searching = true }, onCloseSearch = closeSearch, onFilter = onFilter, modifier = Modifier.padding(top = topEdge))

        // iOS `floatingAboveTabBar`: the filter's own controls, 12 above the tab bar.
        AnimatedVisibility(
            visible = !searching && filter in BarFilters,
            enter = fadeIn() + slideInVertically { it },
            exit = fadeOut() + slideOutVertically { it },
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = bottom - 24.dp + 12.dp),
        ) {
            FilterBar(state, onFilter, onAdjust = { adjusting = it })
        }
    }
    adjusting?.let { BalanceAdjustmentSheet(it, onDismiss = { adjusting = null }) }
    editingAccount?.let { account ->
        DimeSheet(onDismiss = { editingAccount = null }) { close ->
            AccountEditor(account, state.accounts, onSave = {
                onSaveAccount(it)
                close()
            }, onClose = close, balances = AccountBalances(
                mainCurrency = state.options.currency,
                values = state.balances?.byAccount.orEmpty().mapValues { it.value.value },
                showCents = state.options.showCents,
                convert = { amount, from, to -> state.converter.rounded(amount, from, to, state.now) },
            ), onAdjust = {
                editingAccount = null
                adjusting = it
            })
        }
    }
}

/** The filters with controls over the tab bar. */
private val BarFilters = setOf(LogFilterType.Type, LogFilterType.Date, LogFilterType.Category, LogFilterType.Account)

/** What a filter's menu row and header tag say, by iOS's keys. */
private val LogFilterType.menuTitle
    get() = when (this) {
        LogFilterType.All -> t("all entries")
        LogFilterType.Type -> t("by type")
        LogFilterType.Date -> t("by date")
        LogFilterType.Category -> t("by category")
        LogFilterType.Account -> t("by account")
        LogFilterType.Recurring -> t("recurring")
        LogFilterType.Upcoming -> "upcoming"
    }

private val LogFilterType.tag
    get() = when (this) {
        LogFilterType.All -> ""
        LogFilterType.Type -> t("filter-tag-type")
        LogFilterType.Date -> t("by date")
        LogFilterType.Category -> t("filter-tag-category")
        LogFilterType.Account -> t("filter-tag-account")
        LogFilterType.Recurring -> t("filter-tag-recurring")
        LogFilterType.Upcoming -> t("filter-tag-upcoming")
    }

/** iOS `FilterType.imageDictionary`. */
@Composable
private fun FilterIcon(type: LogFilterType) = when (type) {
    LogFilterType.All -> PopoverIcon(R.drawable.ic_sf_square_text_square_fill)
    LogFilterType.Type -> PopoverIcon(R.drawable.ic_sf_centsign_circle)
    LogFilterType.Date -> PopoverIcon(R.drawable.ic_sf_calendar)
    LogFilterType.Category -> PopoverIcon(R.drawable.ic_sf_circle_grid_2x2_fill)
    LogFilterType.Account -> PopoverIcon(R.drawable.ic_account_wallet_bifold_fill)
    LogFilterType.Recurring -> Box(Modifier.size(19.dp).background(Dime.colors.subtitleText, CircleShape), contentAlignment = Alignment.Center) {
        Icon(painterResource(R.drawable.ic_sf_repeat), null, tint = Dime.colors.primaryBackground, modifier = Modifier.size(11.dp))
    }
    LogFilterType.Upcoming -> PopoverIcon(R.drawable.ic_sf_sun_min_fill)
}

/** iOS's empty state for a filter that shows nothing. */
private fun filterEmptyState(state: LogState): Pair<Int, String> = when (state.filter.type) {
    LogFilterType.Type -> R.drawable.ic_sf_tray to when (state.filter.kind) {
        EntryKind.Expense -> "No expense logs"
        EntryKind.Income -> "No income logs"
        EntryKind.Transfer -> "No transfer logs"
    }
    LogFilterType.Date -> R.drawable.ic_sf_calendar to when (state.filter.dateFrame) {
        TimeFrame.Day -> t("No logs on this day")
        TimeFrame.Week -> t("No logs this week")
        TimeFrame.Month -> t("No logs this month")
        TimeFrame.Year -> t("No logs this year")
        null -> t("No logs yet")
    }
    LogFilterType.Category -> R.drawable.ic_sf_square_grid_2x2 to "No logs in this category"
    LogFilterType.Account -> R.drawable.ic_sf_tray to t("No logs in this account")
    LogFilterType.Recurring -> R.drawable.ic_sf_repeat to "No recurring logs"
    LogFilterType.Upcoming -> R.drawable.ic_sf_calendar to "No upcoming logs"
    LogFilterType.All -> R.drawable.ic_sf_tray to "No logs yet"
}

/**
 * iOS `LogView.headerRow`: the search capsule, which grows into the search field, the filter's tag in the middle,
 * and the filter button, which closes the search while searching.
 */
@Composable
private fun LogHeader(
    state: LogState,
    searching: Boolean,
    field: androidx.compose.foundation.text.input.TextFieldState,
    pull: PullToSearch,
    onStartSearch: () -> Unit,
    onCloseSearch: () -> Unit,
    onFilter: ((LogFilter) -> LogFilter) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Dime.colors
    val filter = state.filter.type
    var menu by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val style = appFont(17)

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = modifier
            .fillMaxWidth()
            .headerFade()
            .padding(start = 30.dp, end = 30.dp, top = 20.dp)
            .height(44.dp),
    ) {
        // The capsule: a magnifying glass, then the field while searching.
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .pullToSearchScale(pull)
                .then(if (searching) Modifier.weight(1f) else Modifier.widthIn(min = 44.dp))
                .height(44.dp)
                .glass(CircleShape)
                .clip(CircleShape)
                .then(if (searching) Modifier else Modifier.clickable(role = Role.Button, onClick = onStartSearch).semantics { contentDescription = t("Search") })
                .animateContentSize(),
        ) {
            Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) {
                Icon(painterResource(R.drawable.ic_search), null, tint = colors.primaryText, modifier = Modifier.size(20.dp))
            }
            if (searching) {
                BasicTextField(
                    state = field,
                    textStyle = style.copy(color = colors.primaryText),
                    lineLimits = TextFieldLineLimits.SingleLine,
                    cursorBrush = SolidColor(colors.primaryText),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false),
                    onKeyboardAction = { keyboard?.hide() },
                    modifier = Modifier.weight(1f).focusRequester(focus).semantics { contentDescription = t("Search") },
                    decorator = { inner ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (field.text.isEmpty()) Text(t("Search"), style = style, color = colors.subtitleText, maxLines = 1)
                            inner()
                        }
                    },
                )
                if (field.text.isNotEmpty()) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(40.dp, 44.dp)
                            .clickable(interactionSource = null, indication = null, role = Role.Button) { field.clearText() }
                            .semantics { contentDescription = "Clear search" },
                    ) {
                        Icon(painterResource(R.drawable.ic_sf_xmark_circle_fill), null, tint = colors.subtitleText, modifier = Modifier.size(17.dp))
                    }
                } else {
                    Spacer(Modifier.size(16.dp, 1.dp))
                }
                LaunchedEffect(Unit) {
                    // iOS waits for the capsule to settle before bringing up the keyboard.
                    delay(150)
                    focus.requestFocus()
                    keyboard?.show()
                }
            }
        }

        if (!searching) {
            Spacer(Modifier.weight(1f))
            if (filter != LogFilterType.All) FilterTag(filter.tag) { onFilter { it.copy(type = LogFilterType.All) } }
            Spacer(Modifier.weight(1f))
        }

        Box {
            GlassIconButton(
                if (searching) R.drawable.ic_sf_xmark else R.drawable.ic_filter,
                if (searching) "Close search" else t("Filter"),
                { if (searching) onCloseSearch() else menu = true },
                tint = if (!searching && filter != LogFilterType.All) colors.primaryText.copy(alpha = 0.25f) else colors.glassTint,
            )
            if (menu) FilterMenu(filter, onSelect = { selected -> onFilter { it.copy(type = selected) } }, onDismiss = { menu = false })
        }
    }
}

/** iOS `GlassCapsuleTag`: the filter's name, with a cross that clears it. */
@Composable
private fun FilterTag(title: String, onClear: () -> Unit) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.height(44.dp).glass(CircleShape).padding(start = 16.dp, end = 4.dp),
    ) {
        Text(title, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(40.dp, 44.dp)
                .clickable(interactionSource = null, indication = null, role = Role.Button, onClick = onClear)
                .semantics { contentDescription = "remove filter" },
        ) {
            Icon(painterResource(R.drawable.ic_sf_xmark), null, tint = colors.subtitleText, modifier = Modifier.size(12.dp))
        }
    }
}

/** iOS `FilterPickerView`: every filter, the current one ticked. Picking another ticks it, then closes. */
@Composable
private fun FilterMenu(current: LogFilterType, onSelect: (LogFilterType) -> Unit, onDismiss: () -> Unit) {
    var picked by remember { mutableStateOf(current) }
    val scope = rememberCoroutineScope()
    GlassPopoverMenu(onDismiss = onDismiss, alignment = Alignment.End) {
        LogFilterType.entries.forEach { type ->
            GlassPopoverRow(type.menuTitle, selected = picked == type, icon = { FilterIcon(type) }, onClick = {
                if (type == picked) {
                    onDismiss()
                } else {
                    picked = type
                    onSelect(type)
                    scope.launch {
                        delay(500)
                        onDismiss()
                    }
                }
            })
        }
    }
}

private val logDateFrames = TimeFrame.entries + listOf(null)

@Composable
internal fun CustomDatePicker(
    dates: ClosedRange<LocalDate>,
    allowedDays: ClosedRange<LocalDate>,
    firstWeekday: Int,
    onSelect: (ClosedRange<LocalDate>) -> Unit,
    modifier: Modifier = Modifier,
) {
    var expanded by remember { mutableStateOf(false) }
    var firstPick by remember { mutableStateOf<LocalDate?>(null) }
    val close = {
        expanded = false
        firstPick = null
    }
    BackHandler(enabled = expanded, onBack = close)
    val colors = Dime.colors
    val shape = RoundedCornerShape(if (expanded) 28.dp else 22.dp)
    val fullFormat = DateTimeFormatter.ofPattern("d MMM yyyy", Locale.getDefault())
    val end = dates.endInclusive.format(fullFormat)
    val startFormat = if (dates.start.year == dates.endInclusive.year) DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()) else fullFormat
    val title = if (dates.start == dates.endInclusive) end else t("%@ – %@", dates.start.format(startFormat), end)

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = modifier
            .widthIn(max = if (expanded) 326.dp else 288.dp)
            .background(colors.primaryBackground, shape)
            .glass(shape),
    ) {
        if (expanded) {
            GlassDatePicker(
                selection = (firstPick ?: dates.endInclusive).atStartOfDay(),
                today = allowedDays.endInclusive,
                firstWeekday = firstWeekday,
                onSelect = { selected ->
                    val date = selected.toLocalDate()
                    val first = firstPick
                    if (first == null) {
                        firstPick = date
                    } else {
                        onSelect(minOf(first, date)..maxOf(first, date))
                        close()
                    }
                },
                onPick = {},
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 12.dp),
                visibleWeeks = if (LocalConfiguration.current.screenHeightDp < 450) 2 else 4,
                days = allowedDays,
                showsTime = false,
                highlightedRange = firstPick?.let { it..it } ?: dates,
            )
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.fillMaxWidth().height(44.dp).clip(shape)
                .clickable(role = Role.Button) {
                    if (expanded) close() else expanded = true
                }
                .padding(horizontal = 12.dp),
        ) {
            // The chevron points where the calendar opens, and turns over to close it.
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                BasicText(
                    title,
                    style = appFont(17, FontWeight.SemiBold).copy(color = colors.primaryText),
                    maxLines = 1,
                    autoSize = TextAutoSize.StepBased(minFontSize = 12.75.sp, maxFontSize = 17.sp),
                    modifier = Modifier.weight(1f, fill = false),
                )
                Icon(painterResource(R.drawable.ic_sf_chevron_down), null, tint = colors.primaryText, modifier = Modifier.size(12.dp, 8.dp).rotate(if (expanded) 0f else 180f))
            }
        }
    }
}

/** The filter's own controls, over the tab bar: iOS's `supplementalFilterRow`. */
@Composable
private fun FilterBar(state: LogState, onFilter: ((LogFilter) -> LogFilter) -> Unit, onAdjust: (Account) -> Unit) {
    val colors = Dime.colors
    val filter = state.filter
    var picking by remember { mutableStateOf(false) }
    val horizontalPadding = if (filter.type == LogFilterType.Date) 0.dp else 16.dp
    Box(Modifier.fillMaxWidth().padding(horizontal = horizontalPadding), contentAlignment = Alignment.Center) {
        when (filter.type) {
            LogFilterType.Type -> {
                val kinds = listOfNotNull(EntryKind.Expense to t("Expense"), (EntryKind.Income to t("filter-picker-income")).takeIf { state.options.incomeTracking }, EntryKind.Transfer to t("Transfer"))
                val select = { kind: EntryKind -> onFilter { it.copy(kind = kind) } }
                // Longer languages and larger text get a menu instead.
                FirstThatFits(
                    options = arrayOf(
                        {
                            GlassSegmentedPicker(filter.kind, kinds, onSelect = select, modifier = Modifier.background(colors.primaryBackground, CircleShape), segmentPadding = 12.dp)
                        },
                        {
                            Box {
                                FilterCapsule({}, kinds.first { it.first == filter.kind }.second, colors.glassTint, LogFilterType.Type.menuTitle, onClick = { picking = true })
                                if (picking) GlassPopoverMenu(onDismiss = { picking = false }, above = true) {
                                    kinds.forEach { (kind, title) ->
                                        GlassPopoverRow(title, selected = kind == filter.kind, onClick = {
                                            picking = false
                                            select(kind)
                                        })
                                    }
                                }
                            }
                        },
                    ),
                )
            }
            LogFilterType.Date -> state.step?.let { step ->
                val dateFrame = filter.dateFrame
                val changeFrame: (TimeFrame?) -> Unit = { frame ->
                    if (frame != dateFrame) onFilter { it.copy(dateFrame = frame, dateStart = null) }
                }
                if (dateFrame != null) {
                    DatePeriodBar(
                        selection = dateFrame,
                        options = logDateFrames,
                        title = step.period.title(dateFrame),
                        hasPrevious = step.hasPrevious,
                        hasNext = step.hasNext,
                        onStep = { offset ->
                            val start = Periods.shifted(step.period, dateFrame, offset.toLong()).start
                            onFilter { it.copy(dateStart = start) }
                        },
                        onTimeFrame = changeFrame,
                    )
                } else {
                    val dates = step.period.start..step.period.end.minusDays(1)
                    val allowedDays = requireNotNull(state.datePickerDays)
                    Row(
                        verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                    ) {
                        DatePeriodMenu(null, logDateFrames, changeFrame)
                        CustomDatePicker(
                            dates = dates,
                            allowedDays = allowedDays,
                            firstWeekday = state.options.periods.firstWeekday,
                            onSelect = { onFilter { filter -> filter.copy(customDates = it) } },
                            modifier = Modifier.weight(1f, fill = false),
                        )
                    }
                }
            }
            LogFilterType.Category -> {
                val slice = state.categorySlice ?: CategorySlice(null, false)
                val category = slice.categoryId?.let { state.categories[it] }
                val tint = when {
                    slice.income -> colors.incomeGreen
                    category != null -> hexColor(category.colour)
                    else -> hexColor(UNCATEGORISED_COLOUR)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (state.options.incomeTracking) GlassSegmentedPicker(
                        slice.income,
                        listOf(false to t("Expense"), true to t("filter-picker-income")),
                        onSelect = { income ->
                            if (income != slice.income) onFilter { f ->
                                f.copy(category = CategorySlice(state.categories.values.firstOrNull { it.income == income }?.id, income))
                            }
                        },
                        modifier = Modifier.background(colors.primaryBackground, CircleShape),
                    )
                    FilterCapsule(
                        leading = {
                            if (category != null) Text(category.emoji, style = appFont(17))
                            else Icon(painterResource(if (slice.income) R.drawable.ic_sf_arrow_down_left else R.drawable.ic_sf_arrow_up_right), null, tint = hexColor(UNCATEGORISED_COLOUR), modifier = Modifier.size(15.dp))
                        },
                        title = category?.name ?: t("No Category"),
                        tint = tint.copy(alpha = 0.25f),
                        description = "Category filter",
                        onClick = { picking = true },
                    )
                }
                if (picking) CategoryPickerSheet(
                    categories = state.categories.values.filter { it.income == slice.income },
                    selected = category,
                    income = slice.income,
                    onSelect = { picked -> onFilter { it.copy(category = CategorySlice(picked?.id, slice.income)) } },
                    onDismiss = { picking = false },
                    allowsEditing = false,
                )
            }
            LogFilterType.Account -> {
                val account = state.filteredAccount
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    FilterCapsule(
                    leading = { AccountIcon(account?.icon ?: "", colors.subtitleText) },
                    title = account?.name ?: t("Main"),
                    tint = colors.glassTint,
                    description = t("Account filter"),
                    onClick = { picking = true },
                    modifier = Modifier.weight(1f, fill = false),
                )
                    if (account?.adjustsBalance == true) {
                        GlassIconButton(R.drawable.ic_sf_plusminus, t("Adjust Balance"), { onAdjust(account) }, Modifier.background(colors.primaryBackground, CircleShape))
                    }
                }
                if (picking) AccountPickerSheet(t("Account"), state.accounts, account?.id, onSelect = { id -> onFilter { it.copy(accountId = id ?: Account.MAIN_ID) } }, onDismiss = { picking = false })
            }
            else -> Unit
        }
    }
}

/** The category and account filters' capsule: what's picked, and a chevron to pick another. */
@Composable
private fun FilterCapsule(leading: @Composable () -> Unit, title: String, tint: androidx.compose.ui.graphics.Color, description: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = modifier
            .height(44.dp)
            .background(colors.primaryBackground, CircleShape)
            .glass(CircleShape, tint)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = "$description, $title" }
            .padding(horizontal = 16.dp),
    ) {
        leading()
        Text(title, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        Icon(painterResource(R.drawable.ic_sf_chevron_down), null, tint = colors.subtitleText, modifier = Modifier.size(10.dp, 7.dp))
    }
}

/** The days and their transactions. */
private fun LazyListScope.logDays(state: LogState, actions: RowActions, headings: Boolean = true) {
    for (day in state.days) {
        if (headings) item(key = day.day.toString()) {
            val today = state.now.atZone(state.zone).toLocalDate()
            DayHeader(
                dayLabel(day.day, today).uppercase(),
                day.total?.signedText(state.options.currency, state.options.showCents).orEmpty(),
                Modifier.padding(horizontal = 30.dp),
            )
        }
        items(day.transactions, key = { it.id }) { LogRow(it, state, actions) }
        item(key = "${day.day}-end") { Spacer(Modifier.height(18.dp)) }
    }
}

private fun LazyListScope.upcomingRows(state: LogState, actions: RowActions) {
    items(state.upcoming, key = { "upcoming-${it.transaction.id}" }) {
        LogRow(it.transaction, state, actions, DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()).format(it.day).uppercase())
    }
}

/** The header bar: 20 points below the status bar and 44 tall. */
private val HEADER_HEIGHT: Dp = 20.dp + 44.dp

/** What a row's long press, swipe and confirmation do. */
private class RowActions(
    /** With whether it's for the payment after this one. */
    val onOpen: (String, Boolean) -> Unit,
    val onEdit: (String, Boolean) -> Unit,
    val onDelete: (Transaction) -> Unit,
    val ask: (Deletion) -> Unit,
    val selected: String?,
)

/** A transaction in the log; [upcomingDay] for one in the upcoming section, which shows its next day. */
@Composable
private fun LazyItemScope.LogRow(
    transaction: Transaction,
    state: LogState,
    actions: RowActions,
    upcomingDay: String? = null,
) {
    val context = LocalContext.current
    val time = remember(context, state.zone) { DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(state.zone) } }
    // An account's own list shows its side of a transfer: money in or out.
    val neutral = transaction.isTransferBetweenAccounts && state.filter.type != LogFilterType.Account
    val options = state.options
    val colors = Dime.colors
    val future = upcomingDay != null
    val category = transaction.categoryId?.let { state.categories[it] }
    val transferTitle = transaction.transferId?.let { state.transferRoutes[it] }?.title(state.accountNames)
    val title = transaction.displayTitle(transferTitle)

    val subtitle = when {
        future -> upcomingDay
        options.swapTimeLabel -> if (transaction.isBalanceAdjustment) t("Balance adjustment") else if (transaction.isTransfer) t("Transfer") else category?.name ?: t("No Category")
        else -> time.format(Date.from(transaction.date))
    } + when {
        transaction.isBalanceAdjustment ->
            (if (transaction.note.isNotBlank() && !options.swapTimeLabel) " · " + t("Balance adjustment") else "") +
                (if (state.showsAccountNames && state.filter.type != LogFilterType.Account) " · " + state.accountNames[transaction.accountId].orEmpty() else "")
        // A transfer without a note is already titled with its accounts.
        transaction.isTransfer -> if (transaction.note.isNotBlank() && transferTitle != null) " · $transferTitle" else ""
        state.showsAccountNames -> " · " + state.accountNames[transaction.accountId].orEmpty()
        else -> ""
    } + if (!future) "" else when (val left = transaction.paymentsLeft(state.now, state.zone)) {
        null -> ""
        0, 1 -> " · " + t("Last payment")
        else -> " · " + t("%lld left", left)
    }

    // An upcoming repeat whose last occurrence is already logged: changes are for the next one, and that one stays.
    val next = future && transaction.isNextPayment(state.now)
    val delete = { actions.ask(Deletion(transaction, title, next)) }

    TransactionRow(
        title = title,
        subtitle = subtitle,
        // In a list of every account a transfer is neither spending nor income, so it has no sign or colour.
        amount = transaction.amountText(options.showCents, options.showSign, neutral = neutral),
        amountColor = when {
            // A correction rather than money coming in or out.
            transaction.isBalanceAdjustment -> colors.subtitleText
            transaction.income && !neutral -> colors.incomeGreen
            else -> colors.primaryText
        },
        convertedAmount = transaction.convertedAmountText(state.converter, options.showCents),
        icon = { CategoryIcon(category, transaction.income, transfer = transaction.isTransfer, adjustment = transaction.isBalanceAdjustment, future = future) },
        future = future,
        repeating = transaction.repeat != null,
        onClick = { actions.onOpen(transaction.id, next) },
        actions = buildList {
            // One that's still to come is deleted instead, which asks whether to stop.
            if (transaction.isNextPayment(state.now)) add(RowAction(t("Stop Recurring")) { actions.ask(Deletion(transaction, title, next, stopsOnly = true)) })
            add(RowAction(t("Edit")) { actions.onEdit(transaction.id, next) })
            add(RowAction(t("Delete"), delete))
        },
        onSwipeDelete = { confirmed ->
            // Any payment of a repeat asks first, or says what happens to the others.
            if (confirmed && transaction.repeat == null && !transaction.fromRepeat) actions.onDelete(transaction) else delete()
        },
        modifier = Modifier.animateItem().padding(horizontal = 20.dp)
            .then(if (transaction.id == actions.selected) Modifier.background(colors.settings, RoundedCornerShape(14.dp)) else Modifier),
    )
}
