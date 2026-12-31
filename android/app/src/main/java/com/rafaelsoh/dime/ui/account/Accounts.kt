package com.rafaelsoh.dime.ui.account

import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.RepeatNote
import androidx.annotation.DrawableRes
import com.rafaelsoh.dime.ui.rememberTick
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.AccountIcons
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.adjustsBalance
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.ledgerBalance
import com.rafaelsoh.dime.domain.ledgerConverter
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.sameAccountName
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.category.HeaderButton
import com.rafaelsoh.dime.ui.category.ReorderableRows
import com.rafaelsoh.dime.ui.category.RowHeight
import com.rafaelsoh.dime.ui.category.Section
import com.rafaelsoh.dime.ui.category.SectionHeader
import com.rafaelsoh.dime.ui.category.Separator
import com.rafaelsoh.dime.ui.category.SwipeRow
import com.rafaelsoh.dime.ui.category.glassField
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.CurrencyPickerSheet
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.theme.labelHighlight
import com.rafaelsoh.dime.ui.welcome.OnboardingBar
import com.rafaelsoh.dime.ui.welcome.OnboardingButton
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.saving
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.GlassToast
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

// iOS AccountsView.swift: the accounts page, the account editor, the picker and the entry page's token.

/**
 * Each SF Symbol iOS offers for accounts, as its Material Symbol (tools/material2vector.py). A symbol saved on a newer
 * iPhone draws as the wallet, as iOS's `AccountIcons.displayable` does.
 */
private val IconDrawables = mapOf(
    "wallet.bifold" to R.drawable.ic_account_wallet_bifold,
    "creditcard" to R.drawable.ic_account_creditcard,
    "banknote" to R.drawable.ic_account_banknote,
    "building.columns" to R.drawable.ic_account_building_columns,
    "giftcard" to R.drawable.ic_account_giftcard,
    "iphone" to R.drawable.ic_account_iphone,
    "lock" to R.drawable.ic_account_lock,
    "umbrella" to R.drawable.ic_account_umbrella,
    "chart.line.uptrend.xyaxis" to R.drawable.ic_account_chart_line_uptrend_xyaxis,
    "chart.pie" to R.drawable.ic_account_chart_pie,
    "archivebox" to R.drawable.ic_account_archivebox,
    "star" to R.drawable.ic_account_star,
    "house" to R.drawable.ic_account_house,
    "car" to R.drawable.ic_account_car,
    "airplane" to R.drawable.ic_account_airplane,
    "globe" to R.drawable.ic_account_globe,
    "briefcase" to R.drawable.ic_account_briefcase,
    "building.2" to R.drawable.ic_account_building_2,
    "person.2" to R.drawable.ic_account_person_2,
    "person" to R.drawable.ic_account_person,
    "heart" to R.drawable.ic_account_heart,
    "gift" to R.drawable.ic_account_gift,
    "graduationcap" to R.drawable.ic_account_graduationcap,
    "pawprint" to R.drawable.ic_account_pawprint,
    // iOS 15's stand-ins for symbols it lacks, which an older iPhone may have saved.
    "wallet.pass" to R.drawable.ic_account_wallet_bifold,
    "chart.bar" to R.drawable.ic_account_chart_line_uptrend_xyaxis,
)

@DrawableRes internal fun accountIconDrawable(symbol: String) = IconDrawables[symbol] ?: R.drawable.ic_account_wallet_bifold

/** iOS `AccountIconView`: a plain symbol in the colour of the text around it, never a coloured tile. */
@Composable
fun AccountIcon(symbol: String, tint: Color, modifier: Modifier = Modifier, size: Dp = 20.dp) =
    Icon(painterResource(accountIconDrawable(symbol)), null, tint = tint, modifier = modifier.size(size))

/**
 * iOS `AccountIconGrid`: every account icon, six to a row, the picked one on a dark circle. The account editor
 * shows it where the keyboard was, as the category editor shows its emoji.
 */
@Composable
internal fun AccountIconGrid(selected: String, onPick: (String) -> Unit, modifier: Modifier = Modifier) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = modifier) {
        AccountIcons.all.chunked(6).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                row.forEach { symbol ->
                    val picked = symbol == selected
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .weight(1f)
                            .aspectRatio(1f)
                            .clip(CircleShape)
                            .background(if (picked) colors.darkBackground else colors.primaryText.copy(alpha = 0.06f))
                            .clickable(role = Role.Button) {
                                feedback.performHapticFeedback(HapticFeedbackType.SegmentTick)
                                onPick(symbol)
                            }
                            .semantics {
                                contentDescription = symbol
                                this.selected = picked
                            },
                    ) {
                        AccountIcon(symbol, if (picked) colors.lightIcon else colors.primaryText, size = 22.dp)
                    }
                }
            }
        }
    }
}

/** iOS `AccountToken`: an account on the entry page's date line; red when a transfer's two sides are the same. */
@Composable
fun AccountToken(name: String, symbol: String?, onClick: () -> Unit, modifier: Modifier = Modifier, isError: Boolean = false, description: String = t("Account")) {
    val colour = if (isError) Dime.colors.alertRed else Dime.colors.subtitleText
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        modifier = modifier
            .clickable(interactionSource = null, indication = labelHighlight(), role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = "$description, $name" }
            .padding(vertical = 11.dp, horizontal = 4.dp),
    ) {
        if (symbol != null) AccountIcon(symbol, colour, size = 16.dp)
        Text(name, style = appFont(17, FontWeight.SemiBold), color = colour, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * iOS `AccountPickerSheet`: every account as a glass row, the picked one ticked; picking closes it. With
 * [allowsAll], an All Accounts row picks null. The pencil opens the accounts page.
 */
@Composable
fun AccountPickerSheet(title: String, accounts: List<Account>, selectedId: String?, onSelect: (String?) -> Unit, onDismiss: () -> Unit, allowsAll: Boolean = false) {
    var editing by remember { mutableStateOf(false) }
    val balances = rememberAccountBalances(accounts)
    DimeSheet(onDismiss) { dismiss ->
        SheetHeader(title, dismiss, Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp)) {
            GlassIconButton(R.drawable.ic_sf_pencil, t("Edit Accounts"), { editing = true })
        }
        Column(
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 16.dp),
        ) {
            val pick: (String?) -> Unit = {
                onSelect(it)
                dismiss()
            }
            if (allowsAll) PickerRow(t("All Accounts"), null, selectedId == null) { pick(null) }
            accounts.forEach { account -> PickerRow(account.name, account.icon, account.id == selectedId, balances.text(account)) { pick(account.id) } }
        }
    }
    if (editing) AccountsSheet { editing = false }
}

@Composable
private fun PickerRow(name: String, symbol: String?, selected: Boolean, balance: String? = null, onClick: () -> Unit) {
    val colors = Dime.colors
    val shape = RoundedCornerShape(18.dp)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .glass(shape, if (selected) colors.primaryText.copy(alpha = 0.16f) else colors.glassTint)
            .clip(shape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 18.dp),
    ) {
        Box(Modifier.width(24.dp), contentAlignment = Alignment.Center) {
            if (symbol != null) AccountIcon(symbol, colors.subtitleText)
            else Icon(painterResource(R.drawable.ic_sf_rectangle_stack), null, tint = colors.subtitleText, modifier = Modifier.size(20.dp))
        }
        Text(name, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (balance != null) Text(balance, style = appFont(15), color = colors.subtitleText, maxLines = 1)
        if (selected) Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = colors.primaryText)
    }
}

/** Where the accounts page is shown, which sets its header (iOS `AccountsViewMode`). */
enum class AccountsMode { Settings, Picker, Welcome }

/** iOS `SettingsAccountsView`: pushed from Settings over the whole screen, tab bar included. */
@Composable
fun AccountsScreen(onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    Accounts(AccountsMode.Settings, onClose)
}

/** iOS `AccountsView(mode: .picker)`: the page in a sheet, from the account picker's pencil. */
@Composable
internal fun AccountsSheet(onDismiss: () -> Unit) {
    DimePageSheet(onDismiss) { dismiss -> Accounts(AccountsMode.Picker, dismiss) }
}

/** What the accounts page does. The defaults do nothing, for screenshots. */
interface AccountActions {
    fun save(account: Account) {}
    fun delete(account: Account) {}
    fun reorder(accounts: List<Account>) {}
    fun add(name: String) {}
    fun setMainCurrency(code: String) {}
}

/** What the page shows beside the accounts themselves. */
data class AccountBalances(
    val mainCurrency: String = "USD",
    /** Each account's balance, in its own currency; empty until they're worked out. */
    val values: Map<String, BigDecimal> = emptyMap(),
    val showCents: Boolean = true,
    /** An amount in one currency in another at today's rate, or null without one. */
    val convert: (amount: BigDecimal, from: String, to: String) -> BigDecimal? = { _, _, _ -> null },
) {
    fun text(account: Account): String? = values[account.id]?.let {
        (if (it.signum() < 0) "-" else "") + Money.format(it.abs(), account.currency(mainCurrency), showCents)
    }
}

/** Every account's balance (iOS `loadAccountBalances`), kept current. */
@Composable
internal fun rememberAccountBalances(accounts: List<Account>?): AccountBalances {
    val app = dimeApp()
    val rows by remember { app.dao.transactions() }.collectAsStateWithLifecycle(initialValue = null)
    val settings by remember { app.settings.all }.collectAsStateWithLifecycle(initialValue = null)
    val main = settings?.get(Keys.currency) ?: return AccountBalances()
    val showCents = settings?.get(Keys.showCents) ?: true
    val converter = remember(main) { CurrencyConverter(main, app.exchangeRates) }
    val tick = rememberTick(app.exchangeRates)
    val values by produceState(emptyMap<String, BigDecimal>(), rows, accounts, main, tick) {
        val transactions = rows ?: return@produceState
        value = withContext(Dispatchers.Default) {
            val now = Instant.now()
            val byAccount = transactions.groupBy { it.accountId }
            accounts.orEmpty().associate { it.id to it.ledgerBalance(byAccount[it.id].orEmpty(), it.ledgerConverter(converter), now).value }
        }
    }
    return AccountBalances(main, values, showCents) { amount, from, to -> converter.converting(to).convert(amount, from, Instant.now()) }
}

/** Every account, kept current; null until they're read. */
@Composable
internal fun rememberAccounts(): List<Account>? {
    val dao = dimeApp().dao
    return remember(dao) { dao.accounts() }.collectAsStateWithLifecycle(initialValue = null).value
}

@Composable
internal fun Accounts(
    mode: AccountsMode, onClose: () -> Unit, allAccounts: List<Account>? = rememberAccounts(),
    balances: AccountBalances = rememberAccountBalances(allAccounts), onContinue: () -> Unit = {},
) {
    val app = dimeApp()
    val dao = app.dao
    val scope = rememberCoroutineScope()
    val accounts = allAccounts?.filter { it.kind == AccountKind.Everyday }
    val actions = remember(dao, allAccounts) {
        object : AccountActions {
            override fun save(account: Account) { scope.saving { dao.save(account) } }
            override fun delete(account: Account) { scope.saving { dao.delete(account) } }
            override fun reorder(accounts: List<Account>) { scope.saving { dao.reorderAccounts(accounts) } }
            override fun add(name: String) {
                val last = allAccounts.orEmpty().maxOfOrNull { it.sortOrder } ?: 0L
                scope.saving { dao.save(Account(name = name, sortOrder = last + 1)) }
            }
            override fun setMainCurrency(code: String) { scope.saving { app.settings.set(Keys.currency, code) } }
        }
    }
    accounts?.let { AccountsContent(it, actions, mode, onClose, allAccounts.orEmpty(), balances, onContinue) }
}

/** Who the editor is for: an account, or a new one when null. */
private data class AccountEditorTarget(val account: Account?)

/**
 * The page: Main and the other accounts (tap or swipe right to edit, swipe left to delete, Reorder to drag them),
 * a footer about Main, the suggestions not yet added, and New at the bottom.
 */
@Composable
fun AccountsContent(
    accounts: List<Account>, actions: AccountActions, mode: AccountsMode, onClose: () -> Unit = {},
    allAccounts: List<Account> = accounts, balances: AccountBalances = AccountBalances(), onContinue: () -> Unit = {},
) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    val main = accounts.firstOrNull { it.isMain } ?: Account(id = Account.MAIN_ID, name = t("Main"))
    val others = accounts.filter { !it.isMain }
    var reordering by rememberSaveable { mutableStateOf(false) }
    var editing by remember { mutableStateOf<AccountEditorTarget?>(null) }
    var deleting by remember { mutableStateOf<Account?>(null) }
    var adjusting by remember { mutableStateOf<Account?>(null) }
    var choosingCurrency by remember { mutableStateOf(false) }
    val welcome = mode == AccountsMode.Welcome
    val row: @Composable RowScope.(Account) -> Unit = {
        AccountRow(it, balances.text(it).takeUnless { _ -> welcome && balances.values[it.id]?.signum() == 0 }, deleting?.id == it.id, onSetBalance = if (welcome) ({ adjusting = it }) else null)
    }
    val top = if (mode == AccountsMode.Picker) 0.dp else WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val suggestions = AccountIcons.suggestions.filter { suggestion -> allAccounts.none { it.name.sameAccountName(suggestion) } }

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        Column(
            Modifier
                .fillMaxSize()
                .glassSource()
                .verticalScroll(rememberScrollState())
                .pageColumn()
                .padding(start = 16.dp, end = 16.dp, top = top + 64.dp + 10.dp, bottom = bottom + 80.dp),
        ) {
            if (welcome) {
                Section {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = RowHeight)
                            .clickable(role = Role.Button) { choosingCurrency = true }
                            .padding(horizontal = 14.dp),
                    ) {
                        Text(t("Primary Currency"), style = appFont(17), color = colors.primaryText, modifier = Modifier.weight(1f))
                        Text(balances.mainCurrency, style = appFont(17), color = colors.subtitleText)
                        Icon(painterResource(R.drawable.ic_sf_chevron_up_chevron_down), null, tint = colors.subtitleText, modifier = Modifier.size(13.dp))
                    }
                }
                Text(
                    t("Used for %@ and for totals across your accounts.", main.name),
                    style = appFont(13),
                    color = colors.subtitleText,
                    modifier = Modifier.padding(start = 14.dp, end = 14.dp, top = 8.dp, bottom = 18.dp),
                )
            }
            SectionHeader(t("Accounts")) {
                if (others.size > 1) HeaderButton(
                    if (reordering) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_arrow_up_arrow_down,
                    t(if (reordering) "Done" else "Reorder"),
                    if (reordering) colors.incomeGreen else colors.subtitleText,
                ) { reordering = !reordering }
            }
            Section {
                // Main can be renamed, but not deleted or moved.
                SwipeRow(enabled = !reordering, onClick = { editing = AccountEditorTarget(main) }, onEdit = { editing = AccountEditorTarget(main) }, onDelete = null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.fillMaxWidth().background(colors.settings).heightIn(min = RowHeight).padding(horizontal = 14.dp),
                    ) { row(main) }
                }
                ReorderableRows(others, reordering, onEdit = { editing = AccountEditorTarget(it) }, onDelete = { deleting = it }, onReorder = actions::reorder, showsFirstSeparator = true) {
                    row(it)
                }
            }
            Text(
                t("Transactions not in another account are in %@. You can rename %@, but not delete it.", main.name, main.name),
                style = appFont(13),
                color = colors.subtitleText,
                modifier = Modifier.padding(start = 14.dp, end = 14.dp, top = 8.dp),
            )

            if (suggestions.isNotEmpty()) {
                Spacer(Modifier.height(18.dp))
                SectionHeader(t("Suggested")) {}
                Section {
                    suggestions.forEachIndexed { index, name ->
                        if (index > 0) Separator()
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = RowHeight)
                                .clickable(role = Role.Button) {
                                    feedback.performHapticFeedback(HapticFeedbackType.Confirm)
                                    actions.add(name)
                                }
                                .semantics(mergeDescendants = true) { contentDescription = "Add $name" }
                                .padding(horizontal = 14.dp),
                        ) {
                            Box(Modifier.width(26.dp), contentAlignment = Alignment.Center) { AccountIcon(AccountIcons.guess(name), colors.subtitleText) }
                            Text(name, style = appFont(17), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.subtitleText, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
        }

        // iOS's navigation bar: back in Settings, close in a sheet.
        Box(Modifier.fillMaxWidth().headerFade().padding(top = top)) {
            SheetHeader(t("Accounts"), onClose, Modifier.pageColumn().padding(start = 20.dp, end = 20.dp, top = 20.dp), back = mode != AccountsMode.Picker) {
                if (welcome) GlassIconButton(R.drawable.ic_sf_plus, t("New Account"), { editing = AccountEditorTarget(null) })
            }
        }

        if (welcome) OnboardingBar(Modifier.align(Alignment.BottomCenter)) { OnboardingButton(t("Continue"), onContinue) }
        // iOS's bottom bar: New.
        else Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Brush.verticalGradient(0f to colors.primaryBackground.copy(alpha = 0f), 0.5f to colors.primaryBackground))
                .pageColumn()
                .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottom + 12.dp),
        ) {
            Spacer(Modifier.weight(1f))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .height(44.dp)
                    .glass(CircleShape)
                    .clip(CircleShape)
                    .clickable(role = Role.Button) { editing = AccountEditorTarget(null) }
                    .semantics(mergeDescendants = true) { contentDescription = t("New Account") }
                    .padding(horizontal = 18.dp),
            ) {
                Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.primaryText, modifier = Modifier.size(15.dp))
                Text(t("New"), style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1)
            }
        }
    }

    editing?.let { target ->
        AccountEditorSheet(target.account, allAccounts, balances, onSave = actions::save, onDismiss = { editing = null }, onAdjust = { adjusting = it })
    }
    adjusting?.let { BalanceAdjustmentSheet(it, onDismiss = { adjusting = null }) }
    if (choosingCurrency) CurrencyPickerSheet(balances.mainCurrency, emptyList(), onSelect = actions::setMainCurrency, onDismiss = { choosingCurrency = false })
    deleting?.let { account ->
        val dao = dimeApp().dao
        val repeats by produceState(false, account.id) { value = dao.repeating().any { it.accountId == account.id && !it.isTransfer } }
        ConfirmationSheet(
            title = t("Delete '%@'?", account.name),
            message = t("Its transactions and Quick Add templates move to %@. Its transfers with %@ are deleted, since both sides would be %@.", main.name, main.name, main.name) +
                // Only after converting a goal or debt: nothing else sets a starting balance on an everyday account.
                account.startingBalance.let {
                    val amount = Money.format(it.abs(), account.currency(balances.mainCurrency), balances.showCents)
                    when (it.signum()) {
                        0 -> ""
                        1 -> " " + t("The %@ that was already in it is no longer counted.", amount)
                        else -> " " + t("The %@ already owed on it is no longer counted.", amount)
                    }
                } + if (repeats) " " + RepeatNote.repeatsContinue else "",
            onConfirm = {
                deleting = null
                actions.delete(account)
            },
            onDismiss = { deleting = null },
        )
    }
}

/** A row of the accounts section: its icon in grey, its name, and its balance, which onboarding makes a button that sets it. */
@Composable
private fun RowScope.AccountRow(account: Account, balance: String?, deleting: Boolean, onSetBalance: (() -> Unit)?) {
    val colors = Dime.colors
    Box(Modifier.width(26.dp).heightIn(min = RowHeight), contentAlignment = Alignment.Center) { AccountIcon(account.icon, colors.subtitleText) }
    Text(account.name, style = appFont(17), color = if (deleting) colors.alertRed else colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
    if (onSetBalance != null) Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onSetBalance),
    ) { Text(balance ?: t("Set Balance"), style = appFont(17), color = colors.subtitleText, maxLines = 1) }
    else if (balance != null) Text(balance, style = appFont(17), color = colors.subtitleText, maxLines = 1)
}

/**
 * iOS `AccountEditorSheet`: names a new account or renames one, laid out like the category editor: the title (or
 * what's wrong), the icon where a category has its emoji, then the name and the confirm button. Tapping the icon
 * swaps the keyboard for every icon; tapping the name swaps back. Main can be renamed; renaming it to nothing
 * restores its name.
 */
@Composable
private fun AccountEditorSheet(
    editing: Account?, accounts: List<Account>, balances: AccountBalances, onSave: (Account) -> Unit, onDismiss: () -> Unit, onAdjust: (Account) -> Unit,
) {
    DimeSheet(onDismiss) { dismiss ->
        AccountEditor(editing, accounts, onSave = { onSave(it); dismiss() }, onClose = dismiss, balances = balances, onAdjust = onAdjust)
    }
}

/** The editor's content, apart from the sheet. */
@Composable
internal fun AccountEditor(
    editing: Account?, accounts: List<Account>, onSave: (Account) -> Unit, onClose: () -> Unit, startsOnIcons: Boolean = false,
    balances: AccountBalances = AccountBalances(), onAdjust: (Account) -> Unit = {},
) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    val name = rememberTextFieldState(editing?.name.orEmpty())
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var choosingIcon by remember { mutableStateOf(startsOnIcons) }
    // The icons take the name's keyboard's place at its height, so the sheet above them stays put (iOS
    // `AccountIconKeyboard`): at least 240, or 270 until a keyboard has shown, such as with a hardware keyboard.
    val density = LocalDensity.current
    val imeHeight = with(density) { WindowInsets.ime.exclude(WindowInsets.navigationBars).getBottom(density).toDp() }
    var keyboardHeight by remember { mutableStateOf(0.dp) }
    if (imeHeight > keyboardHeight) keyboardHeight = imeHeight
    val iconsHeight = if (keyboardHeight >= 200.dp) maxOf(240.dp, keyboardHeight) else 270.dp
    var problem by remember { mutableStateOf<String?>(null) }
    var problems by remember { mutableIntStateOf(0) }
    LaunchedEffect(problems) {
        delay(2_000)
        problem = null
    }
    LaunchedEffect(Unit) { if (!startsOnIcons) focus.requestFocus() }
    // Once the choice has shown, the icons give way to the name's keyboard, as on iOS.
    var picks by remember { mutableIntStateOf(0) }
    LaunchedEffect(picks) {
        if (picks == 0) return@LaunchedEffect
        delay(250)
        focus.requestFocus()
        choosingIcon = false
    }
    BackHandler(enabled = choosingIcon) { choosingIcon = false }
    val typed = name.text.toString().trim()
    // The icon picked here; until one is, a new account's icon follows its name.
    var picked by remember { mutableStateOf(editing?.icon) }
    val symbol = picked ?: AccountIcons.guess(typed)
    // Main always uses the main currency, so only other accounts pick one.
    val previous = editing?.currency(balances.mainCurrency) ?: balances.mainCurrency
    var currency by remember(previous) { mutableStateOf(previous) }
    var choosingCurrency by remember { mutableStateOf(false) }
    var converting by remember { mutableStateOf<Account?>(null) }

    fun save() {
        val isMain = editing?.isMain == true
        val missing = typed.isEmpty() && !isMain
        val duplicate = typed.isNotEmpty() && accounts.any { it.id != editing?.id && it.name.sameAccountName(typed) }
        if (missing || duplicate) {
            feedback.performHapticFeedback(HapticFeedbackType.Reject)
            problem = t(if (missing) "Missing Name" else "Duplicate Name")
            problems++
            choosingIcon = false
            focus.requestFocus()
            return
        }
        feedback.performHapticFeedback(HapticFeedbackType.Confirm)
        keyboard?.hide()
        val saved = typed.ifEmpty { t("Main") }
        val account = (editing ?: Account(name = saved, sortOrder = (accounts.maxOfOrNull { it.sortOrder } ?: 0L) + 1L)).copy(name = saved, symbol = symbol)
        // An account in the main currency follows it, unless it had this one of its own already.
        val code = currency.uppercase().takeUnless { isMain || (it == balances.mainCurrency.uppercase() && editing?.currencyCode == null) }
        val updated = account.copy(currencyCode = code)
        // What Dime keeps for the account, apart from its entries, which have currencies of their own.
        val kept = listOf(account.startingBalance, account.targetAmount, account.paymentAmount).any { it.signum() != 0 }
        if (kept && currency != previous && balances.convert(BigDecimal.ONE, previous, currency) != null) converting = updated
        else onSave(updated)
    }

    Column(Modifier.windowInsetsPadding(WindowInsets.ime.exclude(WindowInsets.navigationBars))) {
        Column(Modifier.height(300.dp).padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxWidth().height(44.dp)) {
                GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
                AnimatedContent(problem, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "account validation") { shown ->
                    if (shown != null) GlassToast(shown, R.drawable.ic_sf_character_cursor_ibeam, colors.alertRed)
                    else Text(t(if (editing == null) "New Account" else "Edit Account"), style = appFont(20, FontWeight.SemiBold), color = colors.primaryText)
                }
                if (editing?.adjustsBalance == true) GlassIconButton(R.drawable.ic_sf_plusminus, t("Adjust Balance"), { onAdjust(editing) }, Modifier.align(Alignment.CenterEnd))
            }
            Spacer(Modifier.weight(1f).heightIn(min = 16.dp))
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .size(96.dp)
                    .glassField(RoundedCornerShape(28.dp), choosingIcon)
                    .clickable(role = Role.Button) {
                        // Letting go of the name hides its keyboard; tapping the name again brings it back.
                        focusManager.clearFocus()
                        keyboard?.hide()
                        choosingIcon = true
                    }
                    .semantics { contentDescription = t("Icon") },
            ) { AccountIcon(symbol, colors.primaryText, size = 44.dp) }
            Spacer(Modifier.weight(1f).heightIn(min = 16.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                val style = appFont(17, FontWeight.Medium)
                if (editing?.isMain != true) Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier
                        .height(50.dp)
                        .glassField(CircleShape, choosingCurrency)
                        .clickable(role = Role.Button) { keyboard?.hide(); choosingCurrency = true }
                        .semantics(mergeDescendants = true) { contentDescription = t("Currency") }
                        .padding(horizontal = 16.dp),
                ) {
                    Text(currency, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1)
                    Icon(painterResource(R.drawable.ic_sf_chevron_up_chevron_down), null, tint = colors.subtitleText, modifier = Modifier.size(12.dp))
                }
                BasicTextField(
                    state = name,
                    textStyle = style.copy(color = colors.primaryText),
                    lineLimits = TextFieldLineLimits.SingleLine,
                    cursorBrush = SolidColor(colors.primaryText),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
                    onKeyboardAction = { save() },
                    modifier = Modifier
                        .weight(1f)
                        .height(50.dp)
                        .glassField(CircleShape, !choosingIcon)
                        .padding(horizontal = 18.dp)
                        .focusRequester(focus)
                        .onFocusChanged { if (it.isFocused) choosingIcon = false },
                    decorator = { field ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (name.text.isEmpty()) Text(t("Account Name"), style = style, color = colors.subtitleText.copy(alpha = 0.6f))
                            field()
                        }
                    },
                )
                GlassIconButton(
                    if (editing != null) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_plus,
                    t(if (editing != null) "Save" else "Add Account"),
                    ::save,
                    Modifier.size(50.dp),
                    foreground = colors.lightIcon,
                    tint = colors.darkBackground,
                    iconSize = 20.dp,
                )
            }
        }
        if (choosingIcon) {
            Box(Modifier.fillMaxWidth().height(iconsHeight).verticalScroll(rememberScrollState())) {
                AccountIconGrid(symbol, onPick = { picked = it; picks++ }, Modifier.padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 20.dp))
            }
        }
    }

    if (choosingCurrency) CurrencyPickerSheet(currency, listOf(balances.mainCurrency), onSelect = { currency = it }, onDismiss = { choosingCurrency = false })
    converting?.let { account ->
        ConfirmationSheet(t("Currency"), "%s to %s".format(previous, currency), onDismiss = { converting = null }) { dismiss ->
            CapsuleButton(t("Convert to %@", currency), colors.lightIcon, colors.darkBackground) {
                fun BigDecimal.converted() = balances.convert(this, previous, currency)?.setScale(Money.fractionDigits(currency), RoundingMode.HALF_UP)?.normalized() ?: this
                converting = null
                onSave(account.copy(startingBalance = account.startingBalance.converted(), targetAmount = account.targetAmount.converted(), paymentAmount = account.paymentAmount.converted()))
            }
            CapsuleButton(t("Keep the Same Amounts"), colors.primaryText, colors.glassTint) { converting = null; onSave(account) }
            CapsuleButton(t("Cancel"), colors.primaryText, colors.glassTint, dismiss)
        }
    }
}
