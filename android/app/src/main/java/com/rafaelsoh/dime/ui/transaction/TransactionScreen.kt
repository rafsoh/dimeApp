package com.rafaelsoh.dime.ui.transaction

import com.rafaelsoh.dime.ui.components.glassTint
import androidx.compose.ui.text.style.TextAlign
import com.rafaelsoh.dime.ui.components.DeleteTransactionSheet
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.domain.RepeatNote
import com.rafaelsoh.dime.domain.DeleteAction
import android.text.format.DateFormat
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.snapshotFlow
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.maxLengthTrim
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.InputTransformation
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.labelHighlight
import kotlinx.coroutines.delay
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.rememberViewModelStoreOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.account.AccountPickerSheet
import com.rafaelsoh.dime.ui.account.AccountToken
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.domain.AccountIcons
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.ui.components.FirstThatFits
import com.rafaelsoh.dime.domain.TransactionDraft
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.CurrencyPickerSheet
import com.rafaelsoh.dime.ui.components.DimePageSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.SheetScrim
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassBackdrop
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.GlassWindow
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.TimeZone

/**
 * iOS `TransactionView`: adds a transaction, or edits the one with [editingId]. [onDismiss] is called once it has
 * closed.
 */
@Composable
fun TransactionScreen(editingId: String?, onDismiss: () -> Unit, start: TransactionStart = TransactionStart()) {
    val app = dimeApp()
    // Scoped to this sheet, so each one starts afresh.
    val viewModel = viewModel(rememberViewModelStoreOwner()) { TransactionViewModel(app.dao, app.settings, editingId, app.exchangeRates, start) }
    // Null for the moment the edited transaction takes to load.
    val state = viewModel.state.collectAsStateWithLifecycle().value ?: return
    TransactionContent(state, viewModel::edit, viewModel::save, viewModel::delete, onDismiss, onScope = viewModel::saveFor, onCancelScope = viewModel::cancelScope)
}

private enum class Sheet { Currency, Account, From, To, Category, Date, CustomRepeat, Delete }

/**
 * The page, in a sheet that fills the screen below the status bar. As on iOS, it can't be swiped away while it
 * holds something unsaved. It closes itself once [TransactionState.done]. [onSave] says whether it saved, for the
 * haptic.
 */
@Composable
fun TransactionContent(
    state: TransactionState,
    onChange: ((TransactionDraft) -> TransactionDraft) -> Unit,
    onSave: () -> Boolean,
    onDelete: (DeleteAction) -> Unit,
    onDismiss: () -> Unit,
    now: ZonedDateTime = ZonedDateTime.now(),
    /** Which payments of a repeat a change is for: this one alone, or the later ones too. */
    onScope: (onlyThis: Boolean) -> Unit = {},
    onCancelScope: () -> Unit = {},
) {
    DimePageSheet(onDismiss, locked = state.hasChanges) { close ->
        LaunchedEffect(state.done) { if (state.done) close() }
        TransactionPage(state, onChange, onSave, onDelete, close, now)
        if (state.asksScope) ConfirmationSheet(t("Change Later Payments Too?"), RepeatNote.asks, onCancelScope) {
            CapsuleButton(t("Change Later Payments"), Dime.colors.primaryText, Dime.colors.glassTint) { onScope(false) }
            CapsuleButton(t("Keep Later Payments"), Dime.colors.primaryText, Dime.colors.glassTint) { onScope(true) }
        }
    }
}

@Composable
private fun TransactionPage(
    state: TransactionState,
    onChange: ((TransactionDraft) -> TransactionDraft) -> Unit,
    onSave: () -> Boolean,
    onDelete: (DeleteAction) -> Unit,
    onClose: () -> Unit,
    now: ZonedDateTime,
) {
    val colors = Dime.colors
    val draft = state.draft
    val focus = LocalFocusManager.current
    val feedback = LocalHapticFeedback.current
    val haptic: (HapticFeedbackType) -> Unit = { if (state.haptics != 0) feedback.performHapticFeedback(it) }
    var sheet by rememberSaveable { mutableStateOf<Sheet?>(null) }
    val open: (Sheet) -> Unit = {
        focus.clearFocus()
        sheet = it
    }
    val setKind: (EntryKind) -> Unit = { kind ->
        if (kind != draft.kind) haptic(HapticFeedbackType.SegmentTick)
        onChange { it.withKind(kind, state.accountIds) }
    }
    val swipesKind = state.offersIncome && !draft.transfer

    EntryPage(
        Modifier.pointerInput(Unit) { detectTapGestures { focus.clearFocus() } },
        pad = { padModifier ->
            NumberPad(
                entry = draft.entry,
                onEntryChange = { change -> onChange { it.copy(entry = change(it.entry)) } },
                onSubmit = { haptic(if (onSave()) HapticFeedbackType.Confirm else HapticFeedbackType.Reject) },
                haptic = haptic,
                keyHaptics = state.haptics == 2,
                modifier = padModifier,
            )
        },
    ) {
        // Close, the kind, and repeat.
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(top = 3.dp).fillMaxWidth().height(44.dp)) {
            Row(Modifier.fillMaxWidth()) {
                GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose)
                Spacer(Modifier.weight(1f))
                RepeatMenu(draft.repeat, onRepeatChange = { repeat -> onChange { it.copy(repeat = repeat) } }, onCustom = { open(Sheet.CustomRepeat) })
            }
            // Why a save was refused shows for 2 seconds after each refusal.
            var refused by remember { mutableStateOf(false) }
            LaunchedEffect(state.refusedSaves) {
                if (state.refusedSaves == 0) return@LaunchedEffect
                refused = true
                delay(2_000)
                refused = false
            }
            AnimatedContent(
                targetState = refused,
                contentAlignment = Alignment.Center,
                transitionSpec = { (fadeIn() + slideInVertically { -it }) togetherWith (fadeOut() + slideOutVertically { -it }) },
                label = "toast",
            ) { refused ->
                when {
                    state.saveError != null -> GlassToast(state.saveError, R.drawable.ic_sf_exclamationmark_circle_fill, colors.alertRed)
                    refused && state.refusedForAccounts -> GlassToast(t("Pick Two Accounts"), R.drawable.ic_sf_arrow_left_arrow_right, colors.alertRed)
                    refused -> GlassToast(t("Missing Amount"), R.drawable.ic_sf_centsign_circle, colors.alertRed)
                    state.kinds.size > 1 -> KindMenu(draft.kind, state.kinds, setKind)
                    else -> Title(kindTitle(draft.kind))
                }
            }
        }

        // The amount and note, where a sideways swipe switches between expense and income.
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .glassSource()
                .pointerInput(swipesKind, draft.income) {
                    if (!swipesKind) return@pointerInput
                    // iOS switches once the eased offset, swipe^0.8, passes half its 100 pt capsule.
                    val threshold = 133.dp.toPx()
                    var travel = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { travel = 0f },
                        onDragEnd = {
                            if (if (draft.income) travel < -threshold else travel > threshold) setKind(if (draft.income) EntryKind.Expense else EntryKind.Income)
                        },
                    ) { _, dx -> travel += dx }
                },
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                AmountDisplay(draft.entry, draft.currency, onCurrencyTap = { open(Sheet.Currency) }) { change -> onChange { it.copy(entry = change(it.entry)) } }
                if (state.preview != null) Text(state.preview, style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 1)
                NoteField(draft.note) { note -> onChange { it.withNote(note) } }
                state.repeatNote?.let {
                    Text(it, style = appFont(13, FontWeight.Medium), color = colors.subtitleText, textAlign = TextAlign.Center, maxLines = 3, modifier = Modifier.padding(horizontal = 24.dp))
                }
            }
            if (state.original != null) {
                GlassIconButton(
                    R.drawable.ic_sf_trash_fill,
                    "delete transaction",
                    onClick = { open(Sheet.Delete) },
                    foreground = colors.alertRed,
                    tint = colors.alertRed.copy(alpha = 0.2f),
                    // iOS hangs it 10 pt under the repeat button.
                    modifier = Modifier.align(Alignment.TopEnd).padding(top = 2.dp),
                )
            }
        }

        // The date, then what it's filed under: a category and its account, or a transfer's two accounts. Wraps
        // onto more lines when it doesn't fit, as iOS's ViewThatFits does.
        val account = state.account(draft.accountId)
        val separator = @Composable { Text("·", style = appFont(17, FontWeight.SemiBold), color = colors.subtitleText.copy(alpha = 0.5f)) }
        val date = @Composable { DateButton(draft.date, now) { open(Sheet.Date) } }
        val category = @Composable { CategoryToken(state.category, { open(Sheet.Category) }) }
        val accountToken = @Composable { AccountToken(account?.name ?: t("Main"), account?.icon ?: AccountIcons.DEFAULT, { open(Sheet.Account) }) }
        val transfer = @Composable {
            val to = state.account(draft.transferTo)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                AccountToken(account?.name ?: t("Main"), account?.icon ?: AccountIcons.DEFAULT, { open(Sheet.From) }, isError = draft.missingAccounts && to != null, description = t("From"))
                // Turns the transfer around, so money can go either way with only two accounts.
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(28.dp, 44.dp)
                        .clickable(enabled = to != null, interactionSource = null, indication = null, role = Role.Button) {
                            haptic(HapticFeedbackType.SegmentTick)
                            onChange { it.swapped() }
                        }
                        .semantics { contentDescription = t("Swap Accounts") },
                ) {
                    Icon(painterResource(R.drawable.ic_sf_arrow_right), null, tint = colors.subtitleText.copy(alpha = 0.6f), modifier = Modifier.size(15.dp))
                }
                AccountToken(to?.name ?: t("Account"), to?.icon, { open(Sheet.To) }, isError = draft.missingAccounts && to != null, description = t("To"))
            }
        }
        FirstThatFits(
            Modifier.fillMaxWidth().padding(bottom = 4.dp),
            {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (!state.templateMode) { date(); separator() }
                    if (draft.transfer) transfer() else { category(); separator(); accountToken() }
                }
            },
            {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    if (!state.templateMode) date()
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (draft.transfer) transfer() else { category(); separator(); accountToken() }
                    }
                }
            },
            {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    if (!state.templateMode) date()
                    if (draft.transfer) transfer() else { category(); accountToken() }
                }
            },
        )
    }

    when (sheet) {
        Sheet.Currency -> CurrencyPickerSheet(
            draft.currency, state.pinnedCurrencies,
            onSelect = { code -> haptic(HapticFeedbackType.SegmentTick); onChange { it.withCurrency(code, chosen = true) } },
            onDismiss = { sheet = null },
        )
        Sheet.Account -> AccountPickerSheet(t("Account"), state.accounts, draft.accountId, onSelect = { id -> onChange { it.copy(accountId = id ?: Account.MAIN_ID) } }, onDismiss = { sheet = null })
        Sheet.From -> AccountPickerSheet(t("From"), state.accounts, draft.accountId, onSelect = { id -> onChange { it.withFrom(id ?: Account.MAIN_ID) } }, onDismiss = { sheet = null })
        Sheet.To -> AccountPickerSheet(t("To"), state.accounts, draft.transferTo, onSelect = { id -> if (id != null) onChange { it.withTo(id, state.accountIds) } }, onDismiss = { sheet = null })
        Sheet.Category -> CategoryPickerSheet(
            categories = state.categories.filter { it.income == draft.income },
            selected = state.category,
            income = draft.income,
            onSelect = { category ->
                haptic(HapticFeedbackType.SegmentTick)
                onChange { it.copy(categoryId = category?.id) }
            },
            onDismiss = { sheet = null },
        )
        Sheet.Date -> DateTimePickerSheet(
            date = draft.date.atZone(now.zone).toLocalDateTime(),
            today = now.toLocalDate(),
            firstWeekday = state.firstWeekday,
            onDateChange = { date -> onChange { it.copy(date = date.atZone(now.zone).toInstant()) } },
            haptic = haptic,
            onDismiss = { sheet = null },
        )
        Sheet.CustomRepeat -> CustomRepeatSheet(
            repeat = draft.repeat,
            start = draft.date.atZone(now.zone).toLocalDate(),
            today = now.toLocalDate(),
            firstWeekday = state.firstWeekday,
            onSave = { repeat ->
                haptic(HapticFeedbackType.SegmentTick)
                onChange { it.copy(repeat = repeat) }
            },
            onDismiss = { sheet = null },
        )
        Sheet.Delete -> DeleteTransactionSheet(
            title = when {
                state.original?.transferId != null -> t("Delete Transfer?")
                state.original?.income == true -> t("Delete Income?")
                else -> t("Delete Expense?")
            },
            role = state.role,
            transfer = state.original?.transferId != null,
            upcoming = state.editsNextPayment,
            onAction = onDelete,
            onDismiss = { sheet = null },
        )
        null -> Unit
    }
}

/** iOS `CategoryEditorTitle`. */
@Composable
private fun Title(text: String) = Text(text, style = appFont(20, FontWeight.SemiBold), color = Dime.colors.primaryText)

/** A kind's title, by iOS's keys for the kind menu. */
private fun kindTitle(kind: EntryKind) = when (kind) {
    EntryKind.Expense -> t("Expense")
    EntryKind.Income -> t("transaction-view-income-picker")
    EntryKind.Transfer -> t("Transfer")
}

/** iOS `EntryKindMenu`: the kind in a glass capsule, opening a menu of [kinds]. */
@Composable
private fun KindMenu(kind: EntryKind, kinds: List<EntryKind>, onKindChange: (EntryKind) -> Unit) {
    val colors = Dime.colors
    var open by remember { mutableStateOf(false) }
    val title = kindTitle(kind)
    Box {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .height(44.dp)
                .glass(CircleShape)
                .clip(CircleShape)
                .clickable(role = Role.Button) { open = true }
                .semantics { contentDescription = t("Type") + ", " + title }
                .padding(horizontal = 16.dp),
        ) {
            Text(title, style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(painterResource(R.drawable.ic_sf_chevron_up_chevron_down), null, tint = colors.subtitleText)
        }
        if (open) {
            GlassPopoverMenu(onDismiss = { open = false }) {
                kinds.forEach { option ->
                    GlassPopoverRow(kindTitle(option), selected = option == kind, onClick = {
                        onKindChange(option)
                        open = false
                    })
                }
            }
        }
    }
}

/** iOS `GlassToast`. */
@Composable
internal fun GlassToast(title: String, icon: Int, color: Color) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.5.dp),
        modifier = Modifier
            .height(40.dp)
            .glassBackdrop(CircleShape, color.copy(alpha = 0.2f))
            .border(1.dp, color.copy(alpha = 0.3f), CircleShape)
            .padding(horizontal = 14.dp),
    ) {
        Icon(painterResource(icon), null, tint = color, modifier = Modifier.size(16.dp))
        Text(title, style = appFont(17, FontWeight.SemiBold), color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** iOS `NoteView`: an icon and the note, centred together, up to two thirds of the screen wide. */
@Composable
private fun NoteField(note: String, onNoteChange: (String) -> Unit) {
    val colors = Dime.colors
    val style = appFont(17, FontWeight.Medium)
    val focusRequester = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    // The field owns its text while it's edited; the draft hears every change.
    val field = rememberTextFieldState(note)
    LaunchedEffect(field) { snapshotFlow { field.text.toString() }.collect(onNoteChange) }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { focusRequester.requestFocus() }
            .padding(horizontal = 44.dp)
            .widthIn(max = LocalWindowInfo.current.containerDpSize.width / 1.5f)
            .height(44.dp),
    ) {
        Icon(painterResource(R.drawable.ic_sf_text_alignleft), null, tint = colors.subtitleText.copy(alpha = 0.6f))
        // The invisible text sizes the field to its content, so the icon and the note stay centred as one.
        Box {
            Text(note.ifEmpty { "Note" }, style = style, maxLines = 1, modifier = Modifier.padding(end = 2.dp).alpha(0f))
            BasicTextField(
                state = field,
                inputTransformation = InputTransformation.maxLengthTrim(TransactionDraft.NOTE_LIMIT),
                textStyle = style.copy(color = colors.primaryText),
                lineLimits = TextFieldLineLimits.SingleLine,
                cursorBrush = SolidColor(colors.primaryText),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                onKeyboardAction = { focus.clearFocus() },
                modifier = Modifier.matchParentSize().focusRequester(focusRequester).semantics { contentDescription = "Note" },
                decorator = { innerField ->
                    if (note.isEmpty()) Text("Note", style = style, color = colors.subtitleText.copy(alpha = 0.6f))
                    innerField()
                },
            )
        }
    }
}

/** iOS `dateToken`: "Today, 9:41 PM" or "Mon, 10 Feb, 9:41 PM", with rays when it's still to come. */
@Composable
internal fun DateButton(moment: Instant, now: ZonedDateTime, onClick: () -> Unit) {
    val colors = Dime.colors
    val date = moment.atZone(now.zone)
    val time = DateFormat.getTimeFormat(LocalContext.current)
        .apply { timeZone = TimeZone.getTimeZone(now.zone) }
        .format(Date.from(moment))
    val text = if (date.toLocalDate() == now.toLocalDate()) t("Today, %@", time) else "${date.format(DateTimeFormatter.ofPattern("EEE, d MMM"))}, $time"

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        modifier = Modifier
            .clickable(interactionSource = null, indication = labelHighlight(), role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = "Date, $text" }
            .padding(vertical = 11.dp, horizontal = 4.dp),
    ) {
        if (moment > now.toInstant()) {
            Icon(painterResource(R.drawable.ic_sf_rays), null, tint = colors.subtitleText, modifier = Modifier.size(15.dp))
        }
        Text(text, style = appFont(17, FontWeight.SemiBold), color = colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
