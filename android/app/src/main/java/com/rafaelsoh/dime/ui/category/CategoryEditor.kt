package com.rafaelsoh.dime.ui.category

import android.view.ContextThemeWrapper

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.exclude
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.emoji2.emojipicker.EmojiPickerView
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.domain.CategoryColours
import com.rafaelsoh.dime.domain.CategoryProblem
import com.rafaelsoh.dime.domain.categoryName
import com.rafaelsoh.dime.domain.categoryProblem
import com.rafaelsoh.dime.domain.nextCategoryColour
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassSegmentedPicker
import com.rafaelsoh.dime.ui.components.glassBackdrop
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import com.rafaelsoh.dime.ui.transaction.GlassToast
import kotlinx.coroutines.delay

/** Who the editor is for: [category], or a new category of [income]'s kind when it's null. */
internal data class EditorTarget(val category: Category?, val income: Boolean)

/** The editor for a new category of [income]'s kind, on its own: the category picker's "New Category". */
@Composable
fun NewCategorySheet(income: Boolean, onDismiss: () -> Unit) {
    val app = dimeApp()
    val viewModel = viewModel { CategoriesViewModel(app.dao, app.settings) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    if (state.loaded) CategoryEditorSheet(EditorTarget(null, income), state, viewModel, onDelete = {}, onEdited = {}, onDismiss = onDismiss)
}

/**
 * Adding or editing closes the sheet, and [onEdited] gets the confirmation for the parent page.
 */
@Composable
internal fun CategoryEditorSheet(
    target: EditorTarget,
    state: CategoriesState,
    actions: CategoryActions,
    onDelete: (Category) -> Unit,
    onEdited: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    DimeSheet(onDismiss) { dismiss ->
        CategoryEditor(target, state, actions, onDelete, onEdited = { onEdited(it); dismiss() }, onClose = dismiss)
    }
}

/** The sheet's content: an emoji, a colour (for expenses) and a name. */
@Composable
internal fun CategoryEditor(
    target: EditorTarget,
    state: CategoriesState,
    actions: CategoryActions,
    onDelete: (Category) -> Unit,
    onEdited: (String) -> Unit,
    onClose: () -> Unit,
) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    val haptic: (HapticFeedbackType) -> Unit = { if (state.haptics != 0) feedback.performHapticFeedback(it) }
    val editing = target.category
    var income by remember { mutableStateOf(target.income) }
    val expenseColours = state.kind(false).filter { it.id != editing?.id }.map { it.colour }
    val name = rememberTextFieldState(editing?.name.orEmpty())
    var emoji by remember { mutableStateOf(editing?.emoji.orEmpty()) }
    var colour by remember { mutableStateOf(editing?.colour ?: nextCategoryColour(expenseColours)) }
    var picking by remember { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val nameFocus = remember { FocusRequester() }
    var nameFocused by remember { mutableStateOf(false) }
    var choosingEmoji by remember { mutableStateOf(editing == null) }

    fun openEmojiPicker() {
        focus.clearFocus()
        keyboard?.hide()
        choosingEmoji = true
    }

    BackHandler(enabled = picking || choosingEmoji) {
        if (picking) picking = false else choosingEmoji = false
    }

    var submitting by remember { mutableStateOf(false) }
    var toast by remember { mutableStateOf<Toast?>(null) }
    var toasts by remember { mutableIntStateOf(0) }
    LaunchedEffect(toasts) {
        delay(2_000)
        toast = null
    }
    fun show(shown: Toast) {
        toast = shown
        toasts++
    }

    fun submit() {
        if (submitting) return
        val problem = categoryProblem(name.text.toString(), emoji, state.kind(income).filter { it.id != editing?.id })
        if (problem != null) {
            haptic(HapticFeedbackType.Reject)
            show(problem.toast())
            when (problem) {
                CategoryProblem.MissingEmoji, CategoryProblem.DuplicateEmoji -> openEmojiPicker()
                CategoryProblem.MissingName, CategoryProblem.DuplicateName -> nameFocus.requestFocus()
                else -> Unit
            }
            return
        }
        submitting = true
        haptic(HapticFeedbackType.Confirm)
        val named = categoryName(name.text.toString())
        keyboard?.hide()
        if (editing != null) {
            actions.edit(editing, named, emoji, colour)
            onEdited(t("Edited %@", named))
        } else {
            actions.add(named, emoji, colour, income)
            onEdited(t("Added %@", named))
        }
    }

    Column(Modifier.windowInsetsPadding(WindowInsets.ime.exclude(WindowInsets.navigationBars))) {
        Column(
            Modifier
                .height(300.dp)
                .padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp),
        ) {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxWidth().height(44.dp)) {
                GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
                if (editing != null) GlassIconButton(
                    R.drawable.ic_sf_trash_fill,
                    t("Delete"),
                    { onDelete(editing) },
                    Modifier.align(Alignment.CenterEnd),
                    foreground = colors.alertRed,
                    tint = colors.alertRed.copy(alpha = 0.2f),
                )
                AnimatedContent(
                    targetState = toast,
                    contentAlignment = Alignment.Center,
                    transitionSpec = { fadeIn() togetherWith fadeOut() },
                    label = "category validation",
                    modifier = Modifier.padding(horizontal = 48.dp),
                ) { shown ->
                    when {
                        shown != null -> GlassToast(shown.title, shown.icon, if (shown.positive) colors.incomeGreen else colors.alertRed)
                        editing != null -> Title(t(if (income) "Income" else "Expense"))
                        !state.incomeTracking -> Title(t(if (income) "Income Category" else "Expense Category"))
                        else -> GlassSegmentedPicker(income, listOf(false to t("Expense"), true to t("Income")), onSelect = { income = it })
                    }
                }
            }

            Spacer(Modifier.weight(1f).heightIn(min = 16.dp))

            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .size(96.dp)
                    .glassField(RoundedCornerShape(28.dp), choosingEmoji && !picking)
                    .clickable(role = Role.Button, onClick = ::openEmojiPicker)
                    .semantics { contentDescription = t("Emoji") },
            ) {
                if (emoji.isEmpty()) {
                    Icon(painterResource(R.drawable.ic_emoji_happy), null, tint = colors.primaryText, modifier = Modifier.size(38.dp))
                } else {
                    Text(emoji, fontSize = 50.sp)
                }
            }

            Spacer(Modifier.weight(1f).heightIn(min = 16.dp))

            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                if (!income) Box {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(50.dp)
                            .glassField(CircleShape, picking)
                            .clip(CircleShape)
                            .clickable(role = Role.Button) { picking = true }
                            .semantics { contentDescription = t("Colour") },
                    ) {
                        Box(Modifier.size(28.dp).background(hexColor(colour), CircleShape))
                    }
                    if (picking) ColourPicker(colour, expenseColours, onPick = { colour = it; picking = false }, onDismiss = { picking = false })
                }

                val style = appFont(17, FontWeight.Medium)
                BasicTextField(
                    state = name,
                    textStyle = style.copy(color = colors.primaryText),
                    lineLimits = TextFieldLineLimits.SingleLine,
                    cursorBrush = SolidColor(colors.primaryText),
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
                    onKeyboardAction = { submit() },
                    modifier = Modifier
                        .weight(1f)
                        .height(50.dp)
                        .glassField(CircleShape, nameFocused && !picking)
                        .padding(horizontal = 18.dp)
                        .focusRequester(nameFocus)
                        .onFocusChanged {
                            nameFocused = it.isFocused
                            if (it.isFocused) choosingEmoji = false
                        },
                    decorator = { field ->
                        Box(contentAlignment = Alignment.CenterStart) {
                            if (name.text.isEmpty()) Text(t("Category Name"), style = style, color = colors.subtitleText.copy(alpha = 0.6f))
                            field()
                        }
                    },
                )

                GlassIconButton(
                    if (editing != null) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_plus,
                    t(if (editing != null) "Save Category" else "Add Category"),
                    ::submit,
                    Modifier.size(50.dp),
                    foreground = colors.lightIcon,
                    tint = colors.darkBackground,
                    iconSize = 20.dp,
                    enabled = !submitting,
                )
            }
        }
        if (choosingEmoji) {
            key(colors.isDark) {
                val theme = if (colors.isDark) android.R.style.Theme_Material_NoActionBar else android.R.style.Theme_Material_Light_NoActionBar
                AndroidView(
                    factory = { EmojiPickerView(ContextThemeWrapper(it, theme)) },
                    update = { view ->
                        view.setOnEmojiPickedListener { picked ->
                            emoji = picked.emoji
                            choosingEmoji = false
                            nameFocus.requestFocus()
                            keyboard?.show()
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(240.dp).background(colors.primaryBackground),
                )
            }
        }
    }
}

/** iOS `CategoryEditorTitle`. */
@Composable
private fun Title(title: String) = Text(title, style = appFont(20, FontWeight.SemiBold), color = Dime.colors.primaryText)

/** iOS `glassField`: a tinted field, outlined more strongly while it's being edited. */
@Composable
internal fun Modifier.glassField(shape: Shape, focused: Boolean): Modifier {
    val colors = Dime.colors
    return glassBackdrop(shape, colors.primaryText.copy(alpha = 0.12f))
        .border(if (focused) 2.dp else 1.dp, if (focused) colors.subtitleText else colors.primaryText.copy(alpha = 0.1f), shape)
}

/**
 * The palette (iOS used to show it as `ColourPickerView`, a popover; it now shows `CategoryColourGrid` in place of the keyboard), six to a row, over the swatch. Colours other expense categories have are faded
 * and can't be picked, until every colour is taken.
 */
@Composable
private fun ColourPicker(selected: String, taken: List<String>, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    val reuse = taken.containsAll(CategoryColours)
    GlassPopoverMenu(onDismiss, Alignment.Start, above = true, cornerRadius = 26.dp, padding = PaddingValues(10.dp), focusable = false) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            CategoryColours.chunked(6).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { colour ->
                        val free = reuse || colour !in taken
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .size(40.dp)
                                .alpha(if (free) 1f else 0.2f)
                                .background(hexColor(colour), CircleShape)
                                .clip(CircleShape)
                                .clickable(enabled = free, role = Role.Button) { onPick(colour) },
                        ) {
                            if (colour == selected) Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = Color.Black, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
        }
    }
}

/** The toast iOS shows for each problem. */
private fun CategoryProblem.toast() = when (this) {
    CategoryProblem.Incomplete -> Toast(t("Incomplete Entry"), R.drawable.ic_sf_questionmark_app, positive = false)
    CategoryProblem.MissingEmoji -> Toast(t("Missing Emoji"), R.drawable.ic_sf_person_fill, positive = false)
    CategoryProblem.MissingName -> Toast(t("Missing Name"), R.drawable.ic_sf_character_cursor_ibeam, positive = false)
    CategoryProblem.Duplicate -> Toast(t("Duplicate Found"), R.drawable.ic_sf_externaldrive, positive = false)
    CategoryProblem.DuplicateEmoji -> Toast(t("Duplicate Emoji"), R.drawable.ic_sf_person_fill, positive = false)
    CategoryProblem.DuplicateName -> Toast(t("Duplicate Name"), R.drawable.ic_sf_character_cursor_ibeam, positive = false)
}
