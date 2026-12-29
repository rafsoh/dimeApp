package com.rafaelsoh.dime.ui.account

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
import com.rafaelsoh.dime.domain.AccountIcons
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
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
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
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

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

/** iOS `AccountIconView`: a plain symbol in the colour of the text around it, never a coloured tile. */
@Composable
fun AccountIcon(symbol: String, tint: Color, modifier: Modifier = Modifier, size: Dp = 20.dp) =
    Icon(painterResource(IconDrawables[symbol] ?: R.drawable.ic_account_wallet_bifold), null, tint = tint, modifier = modifier.size(size))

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
            .clickable(role = Role.Button, onClick = onClick)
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
            accounts.forEach { account -> PickerRow(account.name, account.icon, account.id == selectedId) { pick(account.id) } }
        }
    }
    if (editing) AccountsSheet { editing = false }
}

@Composable
private fun PickerRow(name: String, symbol: String?, selected: Boolean, onClick: () -> Unit) {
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
        if (selected) Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = colors.primaryText)
    }
}

/** Where the accounts page is shown, which sets its header (iOS `AccountsViewMode`). */
enum class AccountsMode { Settings, Picker }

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
}

@Composable
private fun Accounts(mode: AccountsMode, onClose: () -> Unit) {
    val dao = dimeApp().dao
    val scope = rememberCoroutineScope()
    val allAccounts by remember(dao) { dao.accounts() }.collectAsStateWithLifecycle(initialValue = null)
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
        }
    }
    accounts?.let { AccountsContent(it, actions, mode, onClose, allAccounts.orEmpty()) }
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
    allAccounts: List<Account> = accounts,
) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    val main = accounts.firstOrNull { it.isMain } ?: Account(id = Account.MAIN_ID, name = t("Main"))
    val others = accounts.filter { !it.isMain }
    var reordering by rememberSaveable { mutableStateOf(false) }
    var editing by remember { mutableStateOf<AccountEditorTarget?>(null) }
    var deleting by remember { mutableStateOf<Account?>(null) }
    val top = if (mode == AccountsMode.Picker) 0.dp else WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val suggestions = AccountIcons.suggestions.filter { suggestion -> allAccounts.none { it.name.sameAccountName(suggestion) } }

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        Column(
            Modifier
                .fillMaxSize()
                .glassSource()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, top = top + 64.dp + 10.dp, bottom = bottom + 80.dp),
        ) {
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
                    ) { AccountRow(main) }
                }
                ReorderableRows(others, reordering, onEdit = { editing = AccountEditorTarget(it) }, onDelete = { deleting = it }, onReorder = actions::reorder, showsFirstSeparator = true) {
                    AccountRow(it, deleting?.id == it.id)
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
                            Text(name, style = appFont(17), color = colors.primaryText, maxLines = 1, modifier = Modifier.weight(1f))
                            Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.subtitleText, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
        }

        // iOS's navigation bar: back in Settings, close in a sheet.
        Box(Modifier.fillMaxWidth().headerFade().padding(top = top)) {
            SheetHeader(t("Accounts"), onClose, Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp), back = mode == AccountsMode.Settings)
        }

        // iOS's bottom bar: New.
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Brush.verticalGradient(0f to colors.primaryBackground.copy(alpha = 0f), 0.5f to colors.primaryBackground))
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
        AccountEditorSheet(target.account, allAccounts, onSave = actions::save, onDismiss = { editing = null })
    }
    deleting?.let { account ->
        ConfirmationSheet(
            title = t("Delete '%@'?", account.name),
            message = t("Its transactions and Quick Add templates move to %@. Its transfers with %@ are deleted, since both sides would be %@.", main.name, main.name, main.name),
            onConfirm = {
                deleting = null
                actions.delete(account)
            },
            onDismiss = { deleting = null },
        )
    }
}

/** A row of the accounts section: its icon in grey, then its name. */
@Composable
private fun RowScope.AccountRow(account: Account, deleting: Boolean = false) {
    val colors = Dime.colors
    Box(Modifier.width(26.dp).heightIn(min = RowHeight), contentAlignment = Alignment.Center) { AccountIcon(account.icon, colors.subtitleText) }
    Text(account.name, style = appFont(17), color = if (deleting) colors.alertRed else colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
}

/** Names compare as iOS does: ignoring case and accents, and surrounding spaces. */


/**
 * iOS `AccountEditorSheet`: names a new account or renames one, laid out like the category editor: the title (or
 * what's wrong), the icon where a category has its emoji, then the name and the confirm button. Tapping the icon
 * swaps the keyboard for every icon; tapping the name swaps back. Main can be renamed; renaming it to nothing
 * restores its name.
 */
@Composable
private fun AccountEditorSheet(editing: Account?, accounts: List<Account>, onSave: (Account) -> Unit, onDismiss: () -> Unit, startsOnIcons: Boolean = false) {
    DimeSheet(onDismiss) { dismiss -> AccountEditor(editing, accounts, onSave = { onSave(it); dismiss() }, onClose = dismiss, startsOnIcons) }
}

/** The editor's content, apart from the sheet. */
@Composable
internal fun AccountEditor(editing: Account?, accounts: List<Account>, onSave: (Account) -> Unit, onClose: () -> Unit, startsOnIcons: Boolean = false) {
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
    BackHandler(enabled = choosingIcon) { choosingIcon = false }
    val typed = name.text.toString().trim()
    // The icon picked here; until one is, a new account's icon follows its name.
    var picked by remember { mutableStateOf(editing?.icon) }
    val symbol = picked ?: AccountIcons.guess(typed)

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
        onSave(editing?.copy(name = saved, symbol = symbol) ?: Account(name = saved, symbol = symbol, sortOrder = (accounts.maxOfOrNull { it.sortOrder } ?: 0L) + 1L))
    }

    Column(Modifier.windowInsetsPadding(WindowInsets.ime.exclude(WindowInsets.navigationBars))) {
        Column(Modifier.height(300.dp).padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxWidth().height(44.dp)) {
                GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
                AnimatedContent(problem, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "account validation") { shown ->
                    if (shown != null) GlassToast(shown, R.drawable.ic_sf_character_cursor_ibeam, colors.alertRed)
                    else Text(t(if (editing == null) "New Account" else "Edit Account"), style = appFont(20, FontWeight.SemiBold), color = colors.primaryText)
                }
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
                AccountIconGrid(symbol, onPick = { picked = it }, Modifier.padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 20.dp))
            }
        }
    }
}
