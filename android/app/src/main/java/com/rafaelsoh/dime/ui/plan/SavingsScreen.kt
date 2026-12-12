package com.rafaelsoh.dime.ui.plan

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
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.math.BigDecimal
import java.time.Instant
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
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) { while (true) { delay(30_000); now = Instant.now() } }
    val currency = settings?.get(Keys.currency) ?: Keys.currency.default
    val cents = settings?.get(Keys.showCents) ?: true
    val converter = remember(currency, app) { CurrencyConverter(currency, app.exchangeRates) }
    val entries = remember(transactions) { transactions.groupBy { it.accountId } }
    val plans = remember(accounts, entries, converter, now, zone, section) {
        accounts.orEmpty().filter { it.kind == section.kind }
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
        currency, cents, now, zone, onOpen = { detailId = it.id },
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
        val balance = route.existing?.let { it.ledgerBalance(entries[it.id].orEmpty(), converter, now).value }
        SavingsEditorSheet(
            kind = route.kind,
            previous = route.existing,
            accounts = accounts.orEmpty(),
            settings = settings ?: SettingValues(),
            balance = balance,
            today = now.atZone(zone).toLocalDate(),
            zone = zone,
            onDismiss = { editor = null },
        ) { draft, opening, reminder ->
            if (!dao.saveSavings(draft, route.existing?.id, opening, converter, Instant.now())) false
            else {
                app.settings.setSavingsReminder(draft.id, reminder)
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
        val balance = account.ledgerBalance(entries[account.id].orEmpty(), converter, now).value
        val expenses = entries[account.id].orEmpty().count { !it.income && !it.isTransfer }
        val message = when (route.kind) {
            AccountKind.Goal -> {
                val saved = Money.format(balance.max(BigDecimal.ZERO), currency, cents)
                if (expenses == 0) t("It starts with the %@ in it now. Nothing is deleted.", saved)
                else t("It starts with the %@ in it now. Its %lld expenses become spending from the goal: they still count in Insights, but no longer against your budgets. Nothing is deleted.", saved, expenses)
            }
            AccountKind.Debt -> t(
                "It starts out owing %@: its spending less what's come into it. Its expenses still count as spending and against your budgets, and new ones add to what it owes. Nothing is deleted.",
                Money.format(balance.negate().max(BigDecimal.ZERO), currency, cents),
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
                scope.launch {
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
        ConfirmationSheet(
            t("Delete '%@'?", account.name),
            if (account.kind == AccountKind.Debt) t("Both sides of all transfers and their linked interest are deleted. Other charges move to %@.", main)
            else t("Money you put in goes back to where it came from, and spending from it moves to %@.", main),
            onDismiss = { deleting = null },
            onConfirm = {
                deleting = null
                detailId = null
                scope.launch {
                    dao.deleteSavings(account)
                    app.settings.setSavingsReminder(account.id, null)
                }
            },
        )
    }
    deletingEntry?.let { transaction ->
        ConfirmationSheet(t("delete transaction").replaceFirstChar { it.uppercaseChar() }, t("This action cannot be undone."),
            onDismiss = { deletingEntry = null }, onConfirm = {
                deletingEntry = null
                scope.launch { dao.delete(transaction) }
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
    currency: String,
    cents: Boolean,
    now: Instant,
    zone: ZoneId,
    onOpen: (Account) -> Unit,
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
                val columns = when {
                    rows -> 1
                    maxWidth >= 720.dp -> 3
                    else -> 2
                }
                val (done, open) = plans.partition { it.done }
                Column(Modifier.fillMaxSize().glassSource().verticalScroll(rememberScrollState())
                    .padding(start = 16.dp, end = 16.dp, top = top + PlanHeaderHeight + 4.dp, bottom = bottom)) {
                    SavingsGrid(open, columns, currency, cents, now, zone, onOpen)
                    if (done.isNotEmpty()) {
                        Text(t(if (section == PlanSection.Goals) "goals-done-section" else "debts-paid-off-section").uppercase(),
                            modifier = Modifier.padding(start = 14.dp, top = if (open.isEmpty()) 4.dp else 28.dp, bottom = 10.dp),
                            style = appFont(15, FontWeight.SemiBold), color = Dime.colors.subtitleText)
                        SavingsGrid(done, columns, currency, cents, now, zone, onOpen)
                    }
                }
            }
        }
        PlanHeader(top, section, onSection, add)
    }
}

@Composable
private fun SavingsGrid(
    items: List<SavingsProgress>, columns: Int, currency: String, cents: Boolean, now: Instant, zone: ZoneId, onOpen: (Account) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items.chunked(columns).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                row.forEach { progress ->
                    val text = progress.text(currency, cents, now, zone)
                    val shape = RoundedCornerShape(24.dp)
                    Column(Modifier.weight(1f).clip(shape).background(Dime.colors.budgetBackground)
                        .clickable { onOpen(progress.account) }.padding(14.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            AccountIcon(progress.account.icon, Dime.colors.subtitleText)
                            Text(progress.account.name, style = appFont(17, FontWeight.SemiBold), color = Dime.colors.primaryText,
                                maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            if (progress.reached) androidx.compose.material3.Icon(
                                androidx.compose.ui.res.painterResource(R.drawable.ic_sf_checkmark_circle_fill),
                                t(if (progress.account.kind == AccountKind.Goal) "Reached" else "Paid off"),
                                tint = Dime.colors.incomeGreen,
                            )
                        }
                        Text(text.amount, Modifier.padding(top = 10.dp), style = appFont(24, FontWeight.SemiBold),
                            color = Dime.colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(text.status, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Box(Modifier.padding(top = 12.dp, bottom = 2.dp).fillMaxWidth().height(14.dp)
                            .clip(CircleShape).background(Dime.colors.primaryText.copy(alpha = 0.08f))) {
                            Box(Modifier.fillMaxWidth(progress.share).height(14.dp).background(progress.tint, CircleShape))
                        }
                    }
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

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
    val words = progress.text(converter.mainCurrency, cents, now, zone)
    val accent = progress.tint
    val days = logDays(transactions.filter { it.accountId == account.id }, now, zone, converter, countsTransfers = true)
    val routes = transferRoutes(transactions)
    val names = accounts.associate { it.id to it.name }
    val today = now.atZone(zone).toLocalDate()
    var showMenu by remember { mutableStateOf(false) }
    DimePageSheet(onDismiss) { close ->
        Column(Modifier.navigationBarsPadding().imePadding()) {
            SheetHeader(account.name, close, Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp)) {
                Box {
                    GlassIconButton(R.drawable.ic_sf_ellipsis, t("More"), { showMenu = true })
                    if (showMenu) GlassPopoverMenu(onDismiss = { showMenu = false }, alignment = Alignment.End) {
                        GlassPopoverRow(t("Edit"), { showMenu = false; onEdit() }, icon = { PopoverIcon(R.drawable.ic_sf_pencil) })
                        GlassPopoverRow(t("Make It an Everyday Account"), { showMenu = false; onConvert() })
                        GlassPopoverRow(t(if (isGoal) "Delete Goal" else "Delete Debt"), { showMenu = false; onDelete() }, icon = { PopoverIcon(R.drawable.ic_sf_trash) })
                    }
                }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 16.dp),
                verticalArrangement = Arrangement.spacedBy(24.dp)) {
                Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    ArcRing(listOfNotNull(ArcSegment("fill", 0f, progress.share, accent).takeIf { progress.share >= 0.005f }), showsTrack = true) {
                        Text(words.amount, style = appFont(28, FontWeight.SemiBold), color = Dime.colors.primaryText)
                        Text(words.status, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, textAlign = TextAlign.Center)
                    }
                    if (words.detail.isNotEmpty()) Text(words.detail, style = appFont(13, FontWeight.Medium),
                        color = Dime.colors.subtitleText, textAlign = TextAlign.Center)
                    ConversionNote(progress.balance.report, Modifier.padding(top = 4.dp))
                }
                Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    PlanButton(t(if (isGoal) "Add Money" else "Pay"), onDeposit, Modifier.weight(1f))
                    PlanButton(t(if (isGoal) "Take Out" else "Charge"), onOther, Modifier.weight(1f), primary = false)
                }
                Column {
                    days.forEach { day ->
                        Text(dayLabel(day.day, today).uppercase(), Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                            style = appFont(14, FontWeight.SemiBold), color = Dime.colors.subtitleText)
                        day.transactions.forEach { transaction ->
                            val category = categories.find { it.id == transaction.categoryId }
                            val route = transaction.transferId?.let { routes[it]?.title(names) }
                            TransactionRow(
                                title = transaction.note.ifBlank { category?.name ?: route ?: t("Uncategorised") },
                                subtitle = route ?: category?.name.orEmpty(),
                                amount = transaction.amountText(cents, true, neutral = false),
                                amountColor = if (transaction.income) Dime.colors.incomeGreen else Dime.colors.primaryText,
                                icon = { AccountIcon(account.icon, Dime.colors.subtitleText) },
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

@Composable
private fun PlanButton(title: String, action: () -> Unit, modifier: Modifier = Modifier, primary: Boolean = true) {
    Button(
        action, modifier.heightIn(min = 48.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = if (primary) Dime.colors.darkBackground else Dime.colors.secondaryBackground,
            contentColor = if (primary) Dime.colors.lightIcon else Dime.colors.primaryText,
        ),
    ) { Text(title, style = appFont(17, FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis) }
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
            SavingsGrid(examples.map { savingsProgress(it, emptyList(), converter, now, zone) }, 2, "USD", false, now, zone, {})
            PlanButton(t("Get Started"), { onStart(); close() }, Modifier.fillMaxWidth())
        }
    }
}
