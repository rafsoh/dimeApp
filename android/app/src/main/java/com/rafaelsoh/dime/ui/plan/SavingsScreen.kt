package com.rafaelsoh.dime.ui.plan

import com.rafaelsoh.dime.ui.components.DeleteTransactionSheet
import com.rafaelsoh.dime.domain.RepeatNote
import com.rafaelsoh.dime.domain.repeatRole
import com.rafaelsoh.dime.ui.rememberTick
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.ui.saving
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.SavingsProgress
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.dayLabel
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.logDays
import com.rafaelsoh.dime.domain.ledgerBalance
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.domain.text
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.domain.transferRoutes
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.components.ArcRing
import com.rafaelsoh.dime.ui.components.ArcSegment
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.PopoverIcon
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.TransactionRow
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.TransactionScreen
import com.rafaelsoh.dime.ui.transaction.TransactionStart
import kotlinx.coroutines.launch
import java.math.BigDecimal
import java.time.Instant
import android.text.format.DateFormat
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import com.rafaelsoh.dime.domain.BudgetLine
import com.rafaelsoh.dime.domain.BudgetMoney
import com.rafaelsoh.dime.domain.BudgetSegment
import com.rafaelsoh.dime.domain.LocalOrder
import com.rafaelsoh.dime.domain.convertedAmountText
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.ledgerConverter
import com.rafaelsoh.dime.ui.budget.BudgetAmountText
import com.rafaelsoh.dime.ui.budget.BudgetButton
import com.rafaelsoh.dime.ui.budget.BudgetMeter
import com.rafaelsoh.dime.ui.budget.LineText
import com.rafaelsoh.dime.ui.components.CategoryIcon
import com.rafaelsoh.dime.ui.components.ReorderGrid
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.components.sheetBackground
import kotlinx.coroutines.flow.first
import java.util.Date
import java.util.TimeZone
import java.time.ZoneId

private data class Editor(val kind: AccountKind, val existing: Account? = null)

@Composable
fun SavingsScreen(
    section: PlanSection,
    onSection: (PlanSection) -> Unit,
    openId: String?,
    onOpened: () -> Unit,
) {
    val app = dimeApp()
    val dao = app.dao
    val accounts by remember(dao) { dao.accounts() }.collectAsStateWithLifecycle(initialValue = null)
    val transactions by remember(dao) { dao.transactions() }.collectAsStateWithLifecycle(initialValue = emptyList())
    val categories by remember(dao) { dao.categories() }.collectAsStateWithLifecycle(initialValue = emptyList())
    val settings by remember(app) { app.settings.all }.collectAsStateWithLifecycle(initialValue = null)
    val scope = rememberCoroutineScope()
    val zone = ZoneId.systemDefault()
    val tick = rememberTick(app.exchangeRates)
    val now = remember(transactions, accounts, tick) { Instant.now() }
    val currency = settings?.get(Keys.currency) ?: Keys.currency.default
    val cents = settings?.get(Keys.showCents) ?: true
    val converter = remember(currency, app) { CurrencyConverter(currency, app.exchangeRates) }
    val entries = remember(transactions) { transactions.groupBy { it.accountId } }
    val orderKey = if (section == PlanSection.Debts) Keys.debtOrder else Keys.goalOrder
    val order = settings?.get(orderKey).orEmpty()
    val plans = remember(accounts, entries, converter, now, zone, section, order) {
        LocalOrder.sorted(accounts.orEmpty().filter { it.kind == section.kind }, order) { it.id }
            .map { savingsProgress(it, entries[it.id].orEmpty(), converter, now, zone) }
    }
    val everyday = accounts.orEmpty().filter { it.kind == AccountKind.Everyday }
    val spendingAccount = everyday.firstOrNull { it.id == settings?.get(Keys.lastUsedAccount) }?.id ?: Account.MAIN_ID
    var detailId by rememberSaveable(section) { mutableStateOf<String?>(null) }
    var editor by remember(section) { mutableStateOf<Editor?>(null) }
    var convert by remember { mutableStateOf<Editor?>(null) }
    var deleting by remember { mutableStateOf<Account?>(null) }
    var deletingEntry by remember { mutableStateOf<Transaction?>(null) }
    var detailEntry by remember { mutableStateOf<TransactionStart?>(null) }
    var editingEntry by rememberSaveable { mutableStateOf<String?>(null) }
    var adding by remember { mutableStateOf(false) }
    var conversionError by remember { mutableStateOf(false) }

    LaunchedEffect(openId, accounts) {
        if (openId != null && accounts != null) {
            detailId = plans.firstOrNull { it.account.id == openId }?.account?.id
            onOpened()
        }
    }
    SavingsContent(
        section, onSection, plans, accounts != null, settings?.get(Keys.budgetViewStyle) ?: false,
        cents, now, zone, onOpen = { detailId = it.id },
        onReorder = { ids -> scope.launch { app.settings.set(orderKey, LocalOrder.saving(ids, app.settings.flow(orderKey).first())) } },
    ) {
        Box {
            GlassIconButton(R.drawable.ic_sf_plus, t(section.newLabel), {
                if (everyday.all { it.isMain }) editor = Editor(section.kind) else adding = true
            })
            if (adding) GlassPopoverMenu(onDismiss = { adding = false }, alignment = Alignment.End) {
                GlassPopoverRow(t(section.newLabel), { adding = false; editor = Editor(section.kind) }, icon = { PopoverIcon(R.drawable.ic_sf_plus) })
                everyday.filterNot { it.isMain }.forEach { account ->
                    GlassPopoverRow(account.name, { adding = false; convert = Editor(section.kind, account) },
                        detail = if (section == PlanSection.Goals) t("Make an Account a Goal") else t("Make an Account a Debt"),
                        icon = { AccountIcon(account.icon, Dime.colors.subtitleText) })
                }
            }
        }
    }
    plans.find { it.account.id == detailId }?.let { plan ->
        val account = plan.account
        SavingsDetail(
            plan, transactions, categories, accounts.orEmpty(), converter, cents, now, zone,
            onDismiss = { detailId = null }, onEdit = { editor = Editor(section.kind, account) },
            onConvert = { convert = Editor(AccountKind.Everyday, account) }, onDelete = { deleting = account },
            onEntry = { editingEntry = it }, onDeleteEntry = { deletingEntry = it },
            onDeposit = { detailEntry = TransactionStart(spendingAccount, account.id) },
            onOther = {
                detailEntry = if (account.kind == AccountKind.Debt) TransactionStart(account.id)
                    else TransactionStart(account.id, spendingAccount)
            },
        )
    }
    editor?.let { route ->
        val balance = route.existing?.let { it.ledgerBalance(entries[it.id].orEmpty(), it.ledgerConverter(converter), now).value }
        SavingsEditorSheet(
            kind = route.kind,
            previous = route.existing,
            accounts = accounts.orEmpty(),
            settings = settings ?: SettingValues(),
            balance = balance,
            today = now.atZone(zone).toLocalDate(),
            zone = zone,
            converter = converter,
            onDismiss = { editor = null },
        ) { edit ->
            if (!dao.saveSavings(edit.account, route.existing?.id, edit.openingOrOwed, converter, Instant.now(), edit.convertsAmounts)) false
            else {
                app.settings.setSavingsReminder(edit.account.id, edit.reminder)
                // Its balance needs the latest rates, and those of the days it holds other currencies.
                if (edit.account.currencyCode != null) scope.launch { app.exchangeRates.refresh(dao.foreignCurrencyDates(currency), Instant.now()) }
                true
            }
        }
    }
    convert?.let { route ->
        val account = requireNotNull(route.existing)
        val title = when (route.kind) {
            AccountKind.Goal -> t("Make '%@' a goal?", account.name)
            AccountKind.Debt -> t("Make '%@' a debt?", account.name)
            AccountKind.Everyday -> t("Make '%@' an everyday account?", account.name)
        }
        val own = account.ledgerConverter(converter)
        val balance = account.ledgerBalance(entries[account.id].orEmpty(), own, now).value
        val money = BudgetMoney(own.mainCurrency, cents)
        val expenses = entries[account.id].orEmpty().count { !it.income && !it.isTransfer }
        val message = when (route.kind) {
            AccountKind.Goal -> {
                val saved = money.money(balance.max(BigDecimal.ZERO))
                if (expenses == 0) t("It starts with the %@ in it now. Nothing is deleted.", saved)
                else t("It starts with the %@ in it now. Its %lld expenses become spending from the goal: they still count in Insights, but no longer against your budgets. Nothing is deleted.", saved, expenses)
            }
            AccountKind.Debt -> t(
                "It starts out owing %@: its spending less what's come into it. Its expenses still count as spending and against your budgets, and new ones add to what it owes. Nothing is deleted.",
                money.money(balance.negate().max(BigDecimal.ZERO)),
            )
            AccountKind.Everyday -> t("It moves back to Settings › Accounts with everything in it, and no longer shows a target or what's owed. Nothing is deleted.")
        }
        ConfirmationSheet(
            title, message,
            destructive = false,
            destructiveTitle = t(when (route.kind) {
                AccountKind.Goal -> "Make It a Goal"
                AccountKind.Debt -> "Make It a Debt"
                AccountKind.Everyday -> "Make It an Everyday Account"
            }),
            onDismiss = { convert = null },
            onConfirm = {
                convert = null
                scope.saving {
                    val draft = account.copy(
                        kind = route.kind, targetAmount = BigDecimal.ZERO, targetDate = null, repeatsMonthly = false,
                        interestRate = BigDecimal.ZERO, paymentAmount = BigDecimal.ZERO, closedAt = null,
                    )
                    if (dao.saveSavings(draft, account.id, null, converter, Instant.now())) {
                        if (route.kind == AccountKind.Everyday) {
                            app.settings.setSavingsReminder(account.id, null)
                            detailId = null
                        } else editor = Editor(route.kind, dao.account(account.id))
                    } else conversionError = true
                }
            },
        )
    }
    deleting?.let { account ->
        val main = everyday.firstOrNull { it.isMain }?.name ?: t("Main")
        // What was in it before Dime has no transaction to move, so it leaves the net worth with the account.
        val start = account.startingBalance
        val amount = BudgetMoney(account.currency(converter.mainCurrency), cents).money(start.abs())
        ConfirmationSheet(
            t("Delete '%@'?", account.name),
            (if (account.kind == AccountKind.Debt && start.signum() < 0) t("Both sides of all transfers and their linked interest are deleted. Other charges move to %@. The %@ already owed on it is no longer counted.", main, amount)
            else if (account.kind == AccountKind.Debt) t("Both sides of all transfers and their linked interest are deleted. Other charges move to %@.", main)
            else if (start.signum() > 0) t("Money you put in goes back to where it came from, and spending from it moves to %@. The %@ that was already in it is no longer counted.", main, amount)
            else t("Money you put in goes back to where it came from, and spending from it moves to %@.", main)) +
                // Payments into it can repeat, and stop with it.
                if (entries[account.id].orEmpty().any { it.isTransfer && it.repeat != null }) " " + RepeatNote.repeatsStop else "",
            onDismiss = { deleting = null },
            onConfirm = {
                deleting = null
                detailId = null
                scope.saving {
                    dao.deleteSavings(account)
                    app.settings.setSavingsReminder(account.id, null)
                }
            },
        )
    }
    deletingEntry?.let { transaction ->
        DeleteTransactionSheet(
            t("delete transaction").replaceFirstChar { it.uppercaseChar() },
            role = transaction.repeatRole(transactions.filter { it.repeat != null }, now, zone),
            transfer = transaction.isTransfer,
            onDismiss = { deletingEntry = null },
            onAction = { action ->
                deletingEntry = null
                scope.saving { dao.delete(transaction, action, upcoming = false, zone) }
            },
        )
    }
    if (conversionError) ConfirmationSheet(
        t("Exchange Rates"), t("Some exchange rates are missing. Refresh them in Settings and try again."),
        onDismiss = { conversionError = false }, onConfirm = { conversionError = false },
        destructive = false, destructiveTitle = t("OK"),
    )
    detailEntry?.let { start -> TransactionScreen(null, { detailEntry = null }, start) }
    editingEntry?.let { id -> TransactionScreen(id, { editingEntry = null }) }
}

@Composable
internal fun SavingsContent(
    section: PlanSection,
    onSection: (PlanSection) -> Unit,
    plans: List<SavingsProgress>,
    loaded: Boolean,
    rows: Boolean,
    cents: Boolean,
    now: Instant,
    zone: ZoneId,
    onOpen: (Account) -> Unit,
    onReorder: (List<String>) -> Unit = {},
    add: @Composable () -> Unit,
) {
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = tabBarClearance()
    Box(Modifier.fillMaxSize().background(Dime.colors.primaryBackground)) {
        if (loaded && plans.isEmpty()) {
            EmptyStateView(section.icon, if (section == PlanSection.Goals) "No goals yet" else "No debts yet",
                Modifier.padding(top = top + PlanHeaderHeight, bottom = bottom))
        } else if (plans.isNotEmpty()) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val columns = planColumns(maxWidth, rows)
                val scroll = rememberScrollState()
                val (done, open) = plans.partition { it.done }
                Column(Modifier.fillMaxSize().glassSource().verticalScroll(scroll)
                    .padding(start = 16.dp, end = 16.dp, top = top + PlanHeaderHeight + 4.dp, bottom = bottom)) {
                    // Those still going and those done each keep their own order.
                    @Composable
                    fun Tiles(items: List<SavingsProgress>) = ReorderGrid(
                        items, { it.account.id }, columns, onReorder = { moved -> onReorder(moved.map { it.account.id }) },
                        scroll = scroll, topEdge = top + PlanHeaderHeight, bottomEdge = bottom,
                    ) { SavingsTile(it, cents, now, zone) { onOpen(it.account) } }
                    Tiles(open)
                    if (done.isNotEmpty()) {
                        Text(t(if (section == PlanSection.Goals) "goals-done-section" else "debts-paid-off-section").uppercase(),
                            modifier = Modifier.semantics { heading() }.padding(start = 14.dp, top = if (open.isEmpty()) 4.dp else 28.dp, bottom = 10.dp),
                            style = appFont(15, FontWeight.SemiBold), color = Dime.colors.subtitleText)
                        Tiles(done)
                    }
                }
            }
        }
        PlanHeader(top, section, onSection, add)
    }
}

/** A goal or debt, laid out like a budget's tile. Goals fill towards their target; debts fill as they're paid off. */
@Composable
private fun SavingsTile(progress: SavingsProgress, cents: Boolean, now: Instant, zone: ZoneId, onOpen: () -> Unit) = BudgetButton(onOpen) {
    val account = progress.account
    val text = progress.text(cents, now, zone)
    val money = BudgetMoney(progress.currency, cents)
    Column(Modifier.padding(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            AccountIcon(account.icon, Dime.colors.subtitleText, size = 19.dp)
            Text(account.name, style = appFont(17, FontWeight.SemiBold), color = Dime.colors.primaryText,
                maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (progress.reached) Icon(
                painterResource(R.drawable.ic_sf_checkmark_circle_fill),
                t(if (account.kind == AccountKind.Goal) "Reached" else "Paid off"),
                tint = Dime.colors.incomeGreen, modifier = Modifier.size(18.dp),
            )
        }
        BudgetAmountText(progress.amount.max(BigDecimal.ZERO), money, 28, Modifier.padding(top = 10.dp))
        ConversionNote(progress.balance.report)
        LineText(BudgetLine(text = text.status))
        BudgetMeter(listOf(progress.meter), null, Modifier.padding(top = 12.dp), fill = progress.tint)
    }
}

private val SavingsProgress.meter get() = BudgetSegment("fill", share.toDouble(), null)

private val SavingsProgress.tint @Composable get() =
    if (account.kind == AccountKind.Goal) Dime.colors.incomeGreen else Dime.colors.primaryText

@Composable
private fun SavingsDetail(
    progress: SavingsProgress, transactions: List<Transaction>, categories: List<Category>, accounts: List<Account>,
    converter: CurrencyConverter, cents: Boolean, now: Instant, zone: ZoneId,
    onDismiss: () -> Unit, onEdit: () -> Unit, onConvert: () -> Unit, onDelete: () -> Unit,
    onEntry: (String) -> Unit, onDeleteEntry: (Transaction) -> Unit, onDeposit: () -> Unit, onOther: () -> Unit,
) {
    val account = progress.account
    val isGoal = account.kind == AccountKind.Goal
    val own = account.ledgerConverter(converter)
    val money = BudgetMoney(progress.currency, cents)
    val words = progress.text(cents, now, zone)
    val accent = progress.tint
    val days = logDays(transactions.filter { it.accountId == account.id }, now, zone, own, countsTransfers = true)
    val routes = transferRoutes(transactions)
    val names = accounts.associate { it.id to it.name }
    val today = now.atZone(zone).toLocalDate()
    val context = LocalContext.current
    val time = remember(context, zone) { DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone(zone) } }
    var showMenu by remember { mutableStateOf(false) }
    DimePageSheet(onDismiss, expandable = expandsFromHalf(), containerColor = Dime.colors.sheetBackground) { close ->
        Column(Modifier.navigationBarsPadding().imePadding()) {
            Box(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp).fillMaxWidth().height(44.dp), contentAlignment = Alignment.Center) {
                GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), close, Modifier.align(Alignment.CenterStart))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(horizontal = 56.dp).semantics(mergeDescendants = true) { heading() }) {
                    AccountIcon(account.icon, Dime.colors.primaryText)
                    Text(account.name, style = appFont(20, FontWeight.SemiBold), color = Dime.colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Box(Modifier.align(Alignment.CenterEnd)) {
                    GlassIconButton(R.drawable.ic_sf_ellipsis, t("More"), { showMenu = true })
                    if (showMenu) GlassPopoverMenu(onDismiss = { showMenu = false }, alignment = Alignment.End) {
                        GlassPopoverRow(t(if (isGoal) "Edit Goal" else "Edit Debt"), { showMenu = false; onEdit() }, icon = { PopoverIcon(R.drawable.ic_sf_pencil) })
                        GlassPopoverRow(t("Make It an Everyday Account"), { showMenu = false; onConvert() }, icon = { PopoverIcon(R.drawable.ic_account_wallet_bifold) })
                        GlassPopoverRow(t(if (isGoal) "Delete Goal" else "Delete Debt"), { showMenu = false; onDelete() }, icon = { PopoverIcon(R.drawable.ic_sf_trash) })
                    }
                }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 16.dp),
                verticalArrangement = Arrangement.spacedBy(32.dp)) {
                Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    ArcRing(listOfNotNull(ArcSegment("fill", 0f, progress.share, accent).takeIf { progress.share >= 0.005f }), showsTrack = true) {
                        BudgetAmountText(progress.amount.max(BigDecimal.ZERO), money, 28)
                        Text(words.status, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.padding(horizontal = 24.dp))
                    }
                    if (words.detail.isNotEmpty()) Text(words.detail, Modifier.padding(top = 10.dp), style = appFont(13, FontWeight.Medium),
                        color = Dime.colors.subtitleText, textAlign = TextAlign.Center)
                    ConversionNote(progress.balance.report, Modifier.padding(top = 4.dp))
                }
                Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    PlanButton(t(if (isGoal) "Add Money" else "Pay"), onDeposit, Modifier.weight(1f), if (isGoal) R.drawable.ic_sf_plus else R.drawable.ic_sf_arrow_down)
                    PlanButton(t(if (isGoal) "Take Out" else "Charge"), onOther, Modifier.weight(1f), if (isGoal) R.drawable.ic_sf_minus else R.drawable.ic_sf_plus, primary = false)
                }
                Column {
                    days.forEach { day ->
                        Text(dayLabel(day.day, today).uppercase(), Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                            style = appFont(14, FontWeight.SemiBold), color = Dime.colors.subtitleText)
                        day.transactions.forEach { transaction ->
                            val category = categories.find { it.id == transaction.categoryId }
                            val route = transaction.transferId?.let { routes[it]?.title(names) }
                            TransactionRow(
                                title = transaction.displayTitle(route),
                                subtitle = when {
                                    route != null -> if (transaction.note.isBlank()) time.format(Date.from(transaction.date)) else route
                                    else -> category?.name ?: time.format(Date.from(transaction.date))
                                },
                                amount = transaction.amountText(cents, true, neutral = false),
                                amountColor = if (transaction.income) Dime.colors.incomeGreen else Dime.colors.primaryText,
                                convertedAmount = transaction.convertedAmountText(own, cents),
                                icon = { CategoryIcon(category, transaction.income, transfer = transaction.isTransfer) },
                                onClick = { onEntry(transaction.id) },
                                repeating = transaction.repeat != null,
                                onSwipeDelete = { onDeleteEntry(transaction) },
                            )
                        }
                    }
                }
            }
        }
    }
}

/** A detail sheet's 48-point capsule: dark for the main action, glass for the other. */
@Composable
private fun PlanButton(title: String, action: () -> Unit, modifier: Modifier = Modifier, icon: Int? = null, primary: Boolean = true) {
    val colour = if (primary) Dime.colors.lightIcon else Dime.colors.primaryText
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        modifier = modifier.height(48.dp).glass(CircleShape, if (primary) Dime.colors.darkBackground else Dime.colors.glassTint)
            .clip(CircleShape).clickable(role = Role.Button, onClick = action).padding(horizontal = 14.dp),
    ) {
        if (icon != null) Icon(painterResource(icon), null, tint = colour, modifier = Modifier.size(17.dp))
        Text(title, style = appFont(17, FontWeight.SemiBold), color = colour, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Introduces Plan once to people upgrading from the previous Android version. */
@Composable
internal fun SavingsIntro(onDismiss: () -> Unit, onStart: () -> Unit) {
    val now = Instant.now()
    val zone = ZoneId.systemDefault()
    val converter = remember { CurrencyConverter("USD", null) }
    val examples = remember {
        listOf(
            Account(name = t("Trip"), kind = AccountKind.Goal, symbol = "airplane",
                startingBalance = BigDecimal(620), targetAmount = BigDecimal(1000)),
            Account(name = t("Credit Card"), kind = AccountKind.Debt, symbol = "creditcard",
                startingBalance = BigDecimal(-150), targetAmount = BigDecimal(600)),
        )
    }
    com.rafaelsoh.dime.ui.components.DimeSheet(onDismiss) { close ->
        Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            SheetHeader(t("Goals & Debts"), close)
            Text(t("Save up for something or pay something off, right on the Plan tab. Money goes in with a transfer, so it never counts as spending."),
                style = appFont(17), color = Dime.colors.primaryText)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                examples.forEach { example ->
                    Box(Modifier.weight(1f)) { SavingsTile(savingsProgress(example, emptyList(), converter, now, zone), false, now, zone) {} }
                }
            }
            PlanButton(t("Get Started"), { onStart(); close() }, Modifier.fillMaxWidth())
        }
    }
}
