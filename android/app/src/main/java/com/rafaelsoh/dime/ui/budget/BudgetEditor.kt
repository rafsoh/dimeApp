package com.rafaelsoh.dime.ui.budget

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.BudgetDraft
import com.rafaelsoh.dime.domain.adjective
import com.rafaelsoh.dime.domain.ordinal
import com.rafaelsoh.dime.domain.weekdayName
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.SheetScrim
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import com.rafaelsoh.dime.ui.transaction.GlassDatePicker
import com.rafaelsoh.dime.ui.transaction.GlassToast
import com.rafaelsoh.dime.ui.transaction.NumberPad
import com.rafaelsoh.dime.ui.transaction.PickerTile
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.rafaelsoh.dime.domain.LAST_DAY_OF_MONTH
import com.rafaelsoh.dime.domain.accountsText
import com.rafaelsoh.dime.domain.budgetSentence
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.ui.account.AccountBalances
import com.rafaelsoh.dime.ui.account.AccountEditor
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.category.NewCategorySheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.SheetConfirmButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.transaction.NewPickerTile
import java.time.LocalDate
import java.time.Instant
import java.time.ZoneId

/** The editor under the sentence: the number pad, the category or account tiles, or the start day. */
private enum class Editor { Amount, Category, Accounts, Start }

/** A part of the sentence that can be flagged as missing. */
private enum class Token { Amount, Category }

/** Why the budget can't be saved yet, shown in a toast. */
private data class Problem(val title: String, val icon: Int, val tokens: Set<Token>)

/**
 * iOS `BrandNewBudgetView`: a budget as a sentence ("Spend at most $460 on 🍜 Food every month starting the 1st with
 * rollover."), each part a token that opens its editor, in a sheet that fills the screen.
 */
@Composable
internal fun BudgetEditorSheet(editor: BudgetEditor, options: BudgetOptions, now: Instant, zone: ZoneId, actions: BudgetActions) {
    // Closing or saving waits for the sheet to slide away, as on iOS.
    var then by remember { mutableStateOf<(() -> Unit)?>(null) }
    DimePageSheet(onDismiss = { (then ?: actions::closeEditor)() }) { dismiss ->
        BudgetEditorPage(editor, options, now, zone, actions, onClose = dismiss, onSave = {
            then = actions::save
            dismiss()
        })
    }
}

@Composable
internal fun BudgetEditorPage(
    editor: BudgetEditor,
    options: BudgetOptions,
    now: Instant,
    zone: ZoneId,
    actions: BudgetActions,
    onClose: () -> Unit,
    onSave: () -> Unit,
) {
    val colors = Dime.colors
    val draft = editor.draft
    val scope = rememberCoroutineScope()
    val feedback = LocalHapticFeedback.current
    val haptic: (HapticFeedbackType) -> Unit = { if (options.haptics != 0) feedback.performHapticFeedback(it) }
    val canChooseCategory = editor.original?.isOverall != true
    var active by remember { mutableStateOf(if (editor.original == null) Editor.Amount else null) }
    var menu by remember { mutableStateOf<Menu?>(null) }
    var problem by remember { mutableStateOf<Problem?>(null) }
    var problems by remember { mutableIntStateOf(0) }
    var showsNotice by remember { mutableStateOf(false) }
    var showsCalendar by remember { mutableStateOf(false) }
    var newCategory by remember { mutableStateOf(false) }
    var newAccount by remember { mutableStateOf(false) }
    // On short screens the calendar would squeeze the sentence out, so it opens in a sheet of its own.
    val compact = LocalWindowInfo.current.containerDpSize.height < 750.dp
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

    fun toggle(editor: Editor) {
        menu = null
        active = if (active == editor) null else editor
    }

    /** Moves on to what's still missing, as iOS does after an amount or a category is picked. */
    fun advance(from: Editor) {
        val next = when {
            draft.missingAmount && from != Editor.Amount -> Editor.Amount
            !draft.overall && draft.categoryId == null && canChooseCategory && from != Editor.Category -> Editor.Category
            else -> null
        }
        scope.launch {
            if (from != Editor.Amount) delay(250)
            if (active == from) active = next
        }
    }

    fun flag(found: Problem) {
        haptic(HapticFeedbackType.Reject)
        problem = found
        problems++
    }

    fun submit() {
        when {
            draft.missingAmount && draft.missingCategory -> flag(Problem(t("Incomplete Entry"), R.drawable.ic_sf_questionmark_app, setOf(Token.Amount, Token.Category)))
            draft.missingAmount -> {
                flag(Problem(t("Missing Amount"), R.drawable.ic_sf_centsign_circle, setOf(Token.Amount)))
                active = Editor.Amount
            }
            draft.missingCategory -> {
                flag(Problem(t("Missing Category"), R.drawable.ic_sf_tray, setOf(Token.Category)))
                active = Editor.Category
            }
            editor.notice != null -> showsNotice = true
            else -> {
                haptic(HapticFeedbackType.Confirm)
                onSave()
            }
        }
    }

    // The toast shows for 2 seconds, the flagged tokens shake and stay red for half of one.
    var showsToast by remember { mutableStateOf(false) }
    var flagged by remember { mutableStateOf(emptySet<Token>()) }
    val shake = remember { Animatable(0f) }
    LaunchedEffect(problems) {
        val found = problem ?: return@LaunchedEffect
        showsToast = true
        flagged = found.tokens
        launch {
            repeat(5) {
                shake.animateTo(-5f, tween(50))
                shake.animateTo(0f, tween(50))
            }
        }
        delay(500)
        flagged = emptySet()
        delay(1_500)
        showsToast = false
    }

    Column(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp).fillMaxWidth().height(44.dp)) {
            GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
            // The plain overload: the page's ColumnScope one can't be called inside this Box.
            androidx.compose.animation.AnimatedVisibility(showsToast, enter = fadeIn() + slideInVertically { -it }, exit = fadeOut() + slideOutVertically { -it }) {
                problem?.let { GlassToast(it.title, it.icon, colors.alertRed) }
            }
        }

        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            Column(
                verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
                modifier = Modifier
                    .verticalScroll(rememberScrollState())
                    .heightIn(min = maxHeight)
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 20.dp),
            ) {
                Sentence(
                    editor, options, active, flagged, shake.value, menu,
                    onToken = { token ->
                        when (token) {
                            Editor.Start -> if (draft.period == BudgetPeriod.Week) {
                                active = null
                                menu = Menu.Weekday
                            } else if (compact && draft.period == BudgetPeriod.Year) {
                                menu = null
                                active = null
                                showsCalendar = true
                            } else toggle(Editor.Start)
                            else -> toggle(token)
                        }
                    },
                    onMenu = { active = null; menu = it },
                    onCloseMenu = { menu = null },
                    onClear = {
                        haptic(HapticFeedbackType.SegmentTick)
                        actions.change { it.copy(entry = AmountEntry(it.entry.fractionDigits, it.entry.decimalPoint)) }
                    },
                    onChange = { change ->
                        haptic(HapticFeedbackType.SegmentTick)
                        actions.change(change)
                        menu = null
                    },
                )
                draft.perDayHint(options.currency)?.let {
                    Text(it, style = appFont(17, FontWeight.Medium), color = colors.subtitleText)
                }
            }
        }

        Box(Modifier.padding(horizontal = 20.dp)) {
            when (active) {
                Editor.Amount -> Box(Modifier.padding(top = 20.dp, bottom = bottomInset)) {
                    NumberPad(
                        entry = draft.entry,
                        onEntryChange = { change -> actions.change { it.copy(entry = change(it.entry)) } },
                        onSubmit = {
                            if (draft.missingAmount) {
                                flag(Problem(t("Missing Amount"), R.drawable.ic_sf_centsign_circle, setOf(Token.Amount)))
                            } else {
                                haptic(HapticFeedbackType.SegmentTick)
                                advance(Editor.Amount)
                            }
                        },
                        haptic = haptic,
                        keyHaptics = options.haptics == 2,
                    )
                }
                Editor.Category -> CategoryStrip(editor, Modifier.padding(top = 20.dp, bottom = 15.dp + bottomInset), onNew = { newCategory = true }) { overall, categoryId ->
                    haptic(HapticFeedbackType.SegmentTick)
                    actions.change { it.copy(overall = overall, categoryId = categoryId) }
                    advance(Editor.Category)
                }
                Editor.Accounts -> AccountStrip(
                    editor,
                    Modifier.padding(top = 20.dp, bottom = 15.dp + bottomInset),
                    onAll = {
                        haptic(HapticFeedbackType.SegmentTick)
                        actions.change { it.copy(accounts = null) }
                        advance(Editor.Accounts)
                    },
                    onToggle = { id ->
                        haptic(HapticFeedbackType.SegmentTick)
                        actions.change { it.toggling(id) }
                    },
                    onNew = { newAccount = true },
                )
                Editor.Start -> {
                    val pick: () -> Unit = {
                        haptic(HapticFeedbackType.SegmentTick)
                        scope.launch {
                            delay(300)
                            if (active == Editor.Start) active = null
                        }
                    }
                    val modifier = Modifier.padding(top = 16.dp, bottom = 15.dp + bottomInset)
                    if (draft.period == BudgetPeriod.Year) {
                        YearStartPicker(draft, now.atZone(zone).toLocalDate(), options, actions, pick, modifier)
                    } else {
                        DayGrid(draft.monthDay, modifier, lastDay = true) { day ->
                            actions.change { it.copy(monthDay = day) }
                            pick()
                        }
                    }
                }
                null -> CreateButton(if (editor.original == null) t("Create Budget") else t("Save"), ::submit, Modifier.padding(top = 20.dp, bottom = 8.dp + bottomInset))
            }
        }
    }

    if (showsCalendar) {
        DimeSheet(onDismiss = { showsCalendar = false }) { close ->
            Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
                SheetHeader(t("Start Date"), close) { SheetConfirmButton(t("Done"), close) }
                YearStartPicker(draft, now.atZone(zone).toLocalDate(), options, actions, onPick = {
                    haptic(HapticFeedbackType.SegmentTick)
                    scope.launch {
                        delay(300)
                        close()
                    }
                }, Modifier.padding(top = 8.dp))
            }
        }
    }
    if (newCategory) NewCategorySheet(income = false, onDismiss = { newCategory = false })
    if (newAccount) {
        DimeSheet(onDismiss = { newAccount = false }) { close ->
            AccountEditor(null, editor.allAccounts, onSave = { account ->
                actions.addAccount(account)
                close()
            }, onClose = close, balances = AccountBalances(mainCurrency = options.currency))
        }
    }

    if (showsNotice) {
        editor.notice?.let { notice ->
            ConfirmationSheet(
                title = notice.title,
                message = notice.message,
                onConfirm = {
                    showsNotice = false
                    onSave()
                },
                onDismiss = { showsNotice = false },
                destructiveTitle = notice.confirm,
                destructive = notice.destructive,
            )
        }
    }
}

/** The tokens' popover menus. */
private enum class Menu { Period, Weekday, Rollover }

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Sentence(
    editor: BudgetEditor,
    options: BudgetOptions,
    active: Editor?,
    flagged: Set<Token>,
    shake: Float,
    menu: Menu?,
    onToken: (Editor) -> Unit,
    onMenu: (Menu) -> Unit,
    onCloseMenu: () -> Unit,
    onClear: () -> Unit,
    onChange: ((BudgetDraft) -> BudgetDraft) -> Unit,
) {
    val colors = Dime.colors
    val draft = editor.draft
    val category = draft.categoryId?.let { id -> editor.categories.find { it.id == id } }
    val canChooseCategory = editor.original?.isOverall != true
    fun shaking(token: Token) = if (token in flagged) shake else 0f

    @Composable
    fun Token(name: String) = when (name) {
        "amount" -> {
            val typing = active == Editor.Amount
            val text = draft.amountText(options.currency, typing)
            SentenceToken(
                text,
                foreground = if (draft.missingAmount && !typing) colors.subtitleText else colors.primaryText,
                focused = typing,
                error = Token.Amount in flagged,
                shake = shaking(Token.Amount),
                description = t("Amount") + ", " + text,
                onClick = { onToken(Editor.Amount) },
                onClear = onClear.takeIf { typing && (!draft.entry.isEmpty) },
            )
        }
        "category" -> {
            val colour = category?.takeIf { !draft.overall }?.let { hexColor(it.colour) }
            val text = when {
                draft.overall -> t("everything")
                category != null -> "${category.emoji} ${category.name}"
                else -> t("a category")
            }
            SentenceToken(
                text,
                foreground = colour ?: if (draft.overall) colors.primaryText else colors.subtitleText,
                tint = colour,
                focused = active == Editor.Category,
                error = Token.Category in flagged,
                shake = shaking(Token.Category),
                description = t("Category") + ", " + text,
                enabled = canChooseCategory,
                onClick = { onToken(Editor.Category) },
            )
        }
        "accounts" -> {
            val text = accountsText(draft.accounts?.let { picked -> editor.accounts.filter { it.id in picked }.map { it.name } })
            SentenceToken(text, colors.primaryText, focused = active == Editor.Accounts, description = t("Accounts") + ", " + text, onClick = { onToken(Editor.Accounts) })
        }
        "period" -> Box {
            SentenceToken(draft.periodText, colors.primaryText, description = t("Repeats every") + " " + draft.periodText, onClick = { onMenu(Menu.Period) })
            if (menu == Menu.Period) {
                GlassPopoverMenu(onDismiss = onCloseMenu, alignment = Alignment.Start) {
                    BudgetPeriod.entries.forEach { period ->
                        GlassPopoverRow(period.adjective, selected = period == draft.period, onClick = { onChange { it.copy(period = period) } })
                    }
                }
            }
        }
        "start" -> Box {
            val text = draft.startText()
            SentenceToken(text, colors.primaryText, focused = active == Editor.Start, description = "Starting $text", onClick = { onToken(Editor.Start) })
            if (menu == Menu.Weekday) {
                // Seven rows don't fit under the sentence's last lines, so it opens above, as on iOS.
                GlassPopoverMenu(onDismiss = onCloseMenu, alignment = Alignment.Start, above = true) {
                    val first = options.periods.firstWeekday.coerceIn(1, 7)
                    (0 until 7).map { (first - 1 + it) % 7 + 1 }.forEach { weekday ->
                        GlassPopoverRow(weekdayName(weekday), selected = weekday == draft.weekday, onClick = { onChange { it.copy(weekday = weekday) } })
                    }
                }
            }
        }
        "rollover" -> Box {
            val text = if (draft.rollover) t("rollover") else t("no rollover")
            SentenceToken(
                text,
                if (draft.rollover) colors.primaryText else colors.subtitleText,
                description = t("Rollover") + ", " + text,
                onClick = { onMenu(Menu.Rollover) },
            )
            if (menu == Menu.Rollover) {
                GlassPopoverMenu(onDismiss = onCloseMenu, alignment = Alignment.Start) {
                    listOf(false, true).forEach { rollover ->
                        GlassPopoverRow(if (rollover) t("rollover") else t("no rollover"), selected = rollover == draft.rollover, onClick = { onChange { it.copy(rollover = rollover) } })
                    }
                }
            }
        }
        else -> Unit
    }

    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        budgetSentence(draft.period, showsAccounts = editor.accounts.size > 1).forEach { part ->
            Clause(part.lead, part.tail) { part.token?.let { Token(it) } }
        }
    }
}

/** iOS sets the sentence at title size, 27 points, semibold. */
internal val SentenceFont: TextStyle = appFont(27, FontWeight.SemiBold)

/** The words before a token and the token, which wrap to a new line together; a token too long for that wraps under them. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Clause(lead: String, tail: String, token: @Composable () -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), itemVerticalAlignment = Alignment.CenterVertically) {
        if (lead.isNotEmpty()) Text(lead, style = SentenceFont, color = Dime.colors.primaryText)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f, fill = false)) { token() }
            if (tail.isNotEmpty()) Text(tail, style = SentenceFont, color = Dime.colors.primaryText)
        }
    }
}

/** A yearly budget's start: any day of the past year. */
@Composable
private fun YearStartPicker(draft: BudgetDraft, today: LocalDate, options: BudgetOptions, actions: BudgetActions, onPick: () -> Unit, modifier: Modifier) =
    GlassDatePicker(
        selection = draft.yearStart.atStartOfDay(),
        today = today,
        firstWeekday = options.periods.firstWeekday,
        onSelect = { date -> actions.change { it.copy(yearStart = date.toLocalDate()) } },
        onPick = onPick,
        modifier = modifier,
        visibleWeeks = 5,
        days = today.minusYears(1)..today,
        showsTime = false,
    )

/** iOS `SentenceTokenButton`: a glass capsule, outlined while its editor is open, red while flagged. */
@Composable
internal fun SentenceToken(
    text: String,
    foreground: Color,
    description: String,
    onClick: () -> Unit,
    tint: Color? = null,
    focused: Boolean = false,
    error: Boolean = false,
    shake: Float = 0f,
    enabled: Boolean = true,
    onClear: (() -> Unit)? = null,
    clearLabel: String = t("Clear Amount"),
) {
    val colors = Dime.colors
    val accent = if (error) colors.alertRed else tint
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .padding(vertical = 2.dp)
            .offset { IntOffset(shake.dp.roundToPx(), 0) }
            .height(IntrinsicSize.Min)
            .clip(CircleShape)
            .then(if (accent != null) Modifier.background(accent.copy(alpha = if (focused) 0.22f else 0.12f)) else Modifier)
            .glass(CircleShape, accent?.copy(alpha = if (focused) 0.35f else 0.25f) ?: colors.glassTint)
            .then(if (focused) Modifier.border(2.dp, accent ?: colors.subtitleText, CircleShape) else Modifier)
            .alpha(if (enabled) 1f else 0.6f),
    ) {
        Text(
            text,
            style = SentenceFont,
            color = if (error) colors.alertRed else foreground,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
                .semantics {
                    contentDescription = description
                    selected = focused
                }
                .padding(start = 14.dp, end = if (onClear == null) 14.dp else 6.dp, top = 6.dp, bottom = 6.dp),
        )
        if (onClear != null) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .padding(end = 4.dp)
                    .width(38.dp)
                    .fillMaxHeight()
                    .clickable(role = Role.Button, onClick = onClear)
                    .semantics { contentDescription = clearLabel },
            ) {
                Icon(painterResource(R.drawable.ic_sf_xmark_circle_fill), contentDescription = null, tint = colors.subtitleText, modifier = Modifier.size(22.dp))
            }
        }
    }
}

/**
 * iOS `BudgetCategoryGrid`: Everything (while a new budget can be the overall one), the categories it can be for, and
 * New Category.
 */
@Composable
private fun CategoryStrip(editor: BudgetEditor, modifier: Modifier, onNew: () -> Unit, onSelect: (overall: Boolean, categoryId: String?) -> Unit) {
    val colors = Dime.colors
    val draft = editor.draft
    val count = editor.categories.size + if (editor.canChooseOverall) 1 else 0
    if (count == 0) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp), modifier = modifier.fillMaxWidth().padding(vertical = 12.dp)) {
            Text(t("no_expense_categories"), style = appFont(17, FontWeight.Medium), color = colors.subtitleText, textAlign = TextAlign.Center)
            Box(Modifier.width(140.dp)) { NewPickerTile(t("New Category"), onNew) }
        }
        return
    }
    TileStrip(count, modifier, buildList {
        if (editor.canChooseOverall) add {
            PickerTile(t("Everything"), colors.primaryText, draft.overall, t("Everything, overall budget"), { onSelect(true, null) }, fill = 0.08f, selectedFill = 0.2f) {
                Icon(painterResource(R.drawable.ic_sf_square_grid_2x2_fill), contentDescription = null, tint = colors.primaryText)
            }
        }
        editor.categories.forEach { category ->
            add {
                PickerTile(category.name, hexColor(category.colour), !draft.overall && category.id == draft.categoryId, category.name, { onSelect(false, category.id) }) {
                    Text(category.emoji, style = TextStyle(fontSize = 22.sp))
                }
            }
        }
        add { NewPickerTile(t("New Category"), onNew) }
    })
}

/**
 * iOS `BudgetAccountGrid`: All Accounts, Main and each account it can count, and New Account. Accounts add to or come
 * out of the budget as they're tapped, so the editor stays open for more; All Accounts moves on.
 */
@Composable
private fun AccountStrip(editor: BudgetEditor, modifier: Modifier, onAll: () -> Unit, onToggle: (String) -> Unit, onNew: () -> Unit) {
    val colors = Dime.colors
    val picked = editor.draft.accounts
    @Composable
    fun tint(selected: Boolean) = if (selected) colors.lightIcon else colors.primaryText
    TileStrip(editor.accounts.size + 1, modifier, buildList {
        add {
            PickerTile(t("All Accounts"), colors.primaryText, picked == null, t("All Accounts"), onAll, fill = 0.08f, inverts = true) {
                Icon(painterResource(R.drawable.ic_sf_rectangle_stack), contentDescription = null, tint = tint(picked == null))
            }
        }
        editor.accounts.forEach { account ->
            val selected = picked != null && account.id in picked
            add {
                PickerTile(account.name, colors.primaryText, selected, account.name, { onToggle(account.id) }, fill = 0.08f, inverts = true) {
                    AccountIcon(account.icon, tint(selected), size = 24.dp)
                }
            }
        }
        add { NewPickerTile(t("New Account"), onNew) }
    })
}

/**
 * iOS `BudgetTileStrip`: tiles that scroll sideways, two rows deep once there are more than six to choose from. It runs
 * to the sheet's edges, past the page's 20-point margins.
 */
@Composable
private fun TileStrip(count: Int, modifier: Modifier, tiles: List<@Composable () -> Unit>) = BoxWithConstraints(modifier) {
    val tileWidth = ((maxWidth - 20.dp) / 3).coerceAtMost(140.dp)
    Row(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .layout { measurable, constraints ->
                val margins = 40.dp.roundToPx()
                val strip = measurable.measure(constraints.copy(minWidth = constraints.maxWidth + margins, maxWidth = constraints.maxWidth + margins))
                layout(constraints.maxWidth, strip.height) { strip.place(-margins / 2, 0) }
            }
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 20.dp),
    ) {
        tiles.chunked(if (count > 6) 2 else 1).forEach { column ->
            Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.width(tileWidth)) {
                column.forEach { it() }
            }
        }
    }
}

/**
 * iOS `BudgetDayGrid`: a monthly budget's first day, 1 to 28, since not every month has later days, then with
 * [lastDay] each month's last one.
 */
@Composable
internal fun DayGrid(selection: Int, modifier: Modifier, dayTitle: (Int) -> String = { "the ${ordinal(it)}" }, lastDay: Boolean = false, onPick: (Int) -> Unit) {
    val colors = Dime.colors
    Column(modifier) {
        for (row in 0 until 4) {
            Row {
                for (column in 1..7) {
                    val day = row * 7 + column
                    val selected = day == selection
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .weight(1f)
                            .height(50.dp)
                            .clickable(role = Role.Button) { onPick(day) }
                            .semantics {
                                contentDescription = dayTitle(day)
                                this.selected = selected
                            },
                    ) {
                        if (selected) Box(Modifier.size(42.dp).background(colors.darkBackground, CircleShape))
                        Text(
                            day.toString(),
                            style = appFont(20, if (selected) FontWeight.SemiBold else FontWeight.Normal).copy(fontFeatureSettings = "tnum"),
                            color = if (selected) colors.lightIcon else colors.primaryText,
                        )
                    }
                }
            }
        }
        if (lastDay) {
            val selected = selection == LAST_DAY_OF_MONTH
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(50.dp)
                    .clickable(role = Role.Button) { onPick(LAST_DAY_OF_MONTH) }
                    .semantics { this.selected = selected },
            ) {
                Text(
                    t("Last day of month"),
                    style = appFont(17, if (selected) FontWeight.SemiBold else FontWeight.Normal),
                    color = if (selected) colors.lightIcon else colors.primaryText,
                    maxLines = 1,
                    modifier = Modifier
                        .then(if (selected) Modifier.background(colors.darkBackground, CircleShape) else Modifier)
                        .padding(horizontal = 18.dp, vertical = 9.dp),
                )
            }
        }
    }
}

/** iOS's white glass "Create Budget" or "Save" capsule. */
@Composable
internal fun CreateButton(title: String, onClick: () -> Unit, modifier: Modifier) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .fillMaxWidth()
            .height(50.dp)
            .glass(CircleShape, Color.White)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick),
    ) {
        Text(title, style = appFont(17, FontWeight.SemiBold), color = Color.Black)
    }
}
