package com.rafaelsoh.dime.ui.category

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animate
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.domain.SuggestedCategory
import com.rafaelsoh.dime.domain.moved
import com.rafaelsoh.dime.domain.suggestions
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassSegmentedPicker
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.SheetScrim
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import com.rafaelsoh.dime.ui.transaction.GlassToast
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sign

/** Where the page is shown (iOS `CategoryViewMode`), which sets its header. */
enum class CategoriesMode { Settings, Transaction, Welcome }

/** A message that shows for two seconds over a page: a problem in red, or a success in green. */
internal data class Toast(val title: String, val icon: Int, val positive: Boolean)

/** iOS `settingsRowHeight`. */
private val RowHeight = 48.dp

/** iOS `CategoryView` in Settings: the expense and income categories, to add, edit, reorder and delete. */
@Composable
fun CategoriesScreen(onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    Categories(CategoriesMode.Settings, income = false, onClose = onClose)
}

/** The page with its ViewModel, starting on [income]'s categories. */
@Composable
internal fun Categories(mode: CategoriesMode, income: Boolean, onClose: () -> Unit) {
    val app = dimeApp()
    val viewModel = viewModel { CategoriesViewModel(app.dao, app.settings) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    CategoriesContent(state, viewModel, mode, income, onClose)
}

/** iOS `CategoryView(mode: .transaction)`: the page in a sheet, from the category picker. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CategoriesSheet(income: Boolean, onDismiss: () -> Unit) {
    val sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        shape = RoundedCornerShape(topStart = 38.dp, topEnd = 38.dp),
        containerColor = Dime.colors.primaryBackground,
        scrimColor = SheetScrim,
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        Categories(CategoriesMode.Transaction, income) { scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() } }
    }
}

/**
 * The page: a section of the kind's categories (tap or swipe right to edit, swipe left to delete, Reorder to drag
 * them), the suggestions not yet added, and a bar to switch kinds and add a category.
 */
@Composable
fun CategoriesContent(state: CategoriesState, actions: CategoryActions, mode: CategoriesMode, income: Boolean = false, onClose: () -> Unit = {}) {
    val colors = Dime.colors
    val feedback = LocalHapticFeedback.current
    var showsIncome by rememberSaveable { mutableStateOf(income) }
    val kindIncome = showsIncome && state.incomeTracking
    var reordering by rememberSaveable { mutableStateOf(false) }
    var editor by remember { mutableStateOf<EditorTarget?>(null) }
    var deleting by remember { mutableStateOf<Category?>(null) }
    var toast by remember { mutableStateOf<Toast?>(null) }
    LaunchedEffect(toast) {
        delay(2_000)
        toast = null
    }

    val kind = state.kind(kindIncome)
    val suggested = suggestions(kindIncome, kind)
    val top = if (mode == CategoriesMode.Transaction) 0.dp else WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val header = when (mode) {
        CategoriesMode.Settings -> 64.dp
        CategoriesMode.Transaction -> 60.dp
        CategoriesMode.Welcome -> 44.dp
    }
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val emptyTitle = t(if (kindIncome) "no_income_categories" else "no_expense_categories")

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        if (state.loaded) Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, top = top + header + 10.dp, bottom = bottom + 80.dp),
        ) {
            SectionHeader(t(if (kindIncome) "Income Categories" else "Expense Categories")) {
                if (kind.size > 1) HeaderButton(
                    if (reordering) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_arrow_up_arrow_down,
                    t(if (reordering) "Done" else "Reorder"),
                    if (reordering) colors.incomeGreen else colors.subtitleText,
                ) { reordering = !reordering }
            }
            when {
                kind.isNotEmpty() -> Section {
                    CategoryRows(kind, reordering, deleting?.id, onEdit = { editor = EditorTarget(it, it.income) }, onDelete = { deleting = it }, onReorder = actions::reorder)
                }
                state.showSuggestions -> Section { EmptyStateView(R.drawable.ic_sf_square_grid_2x2, emptyTitle) }
            }

            if (suggested.isNotEmpty()) {
                Spacer(Modifier.height(18.dp))
                SectionHeader(t("Suggested")) {
                    HeaderButton(
                        if (state.showSuggestions) R.drawable.ic_sf_eye_slash else R.drawable.ic_sf_eye,
                        t(if (state.showSuggestions) "Hide Suggestions" else "Show Suggestions"),
                        colors.subtitleText,
                    ) {
                        if (state.showSuggestions) toast = Toast(t("Suggestions Hidden"), R.drawable.ic_sf_eye_slash, positive = true)
                        actions.showSuggestions(!state.showSuggestions)
                    }
                }
                if (state.showSuggestions) Section {
                    suggested.forEachIndexed { index, suggestion ->
                        if (index > 0) Separator()
                        SuggestionRow(suggestion) {
                            if (state.haptics != 0) feedback.performHapticFeedback(HapticFeedbackType.ContextClick)
                            actions.add(suggestion, kindIncome)
                        }
                    }
                }
            }
        }
        if (state.loaded && kind.isEmpty() && !state.showSuggestions) EmptyStateView(R.drawable.ic_sf_square_grid_2x2, emptyTitle)

        Header(mode, top, onClose, canContinue = state.categories.isNotEmpty())

        AnimatedVisibility(
            toast != null,
            enter = fadeIn() + slideInVertically { -it },
            exit = fadeOut() + slideOutVertically { -it },
            modifier = Modifier.align(Alignment.TopCenter).padding(top = top + header + 8.dp),
        ) {
            toast?.let { GlassToast(it.title, it.icon, colors.incomeGreen) }
        }

        // iOS's bottom bar: the kinds, and New.
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(Brush.verticalGradient(0f to colors.primaryBackground.copy(alpha = 0f), 0.5f to colors.primaryBackground))
                .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = bottom + 12.dp),
        ) {
            if (state.incomeTracking) GlassSegmentedPicker(kindIncome, listOf(false to t("Expense"), true to t("Income")), onSelect = {
                showsIncome = it
                reordering = false
            })
            Spacer(Modifier.weight(1f))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .height(44.dp)
                    .glass(CircleShape)
                    .clip(CircleShape)
                    .clickable(role = Role.Button) { editor = EditorTarget(null, kindIncome) }
                    .padding(horizontal = 18.dp),
            ) {
                Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.primaryText, modifier = Modifier.size(15.dp))
                Text(t("New"), style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1)
            }
        }
    }

    editor?.let { target ->
        CategoryEditorSheet(
            target, state, actions,
            onDelete = { deleting = it },
            onEdited = { toast = Toast(it, R.drawable.ic_sf_checkmark_circle_fill, positive = true) },
            onDismiss = { editor = null },
        )
    }
    deleting?.let { category ->
        DeleteCategorySheet(
            category,
            count = state.counts[category.id] ?: 0,
            others = state.kind(category.income).filter { it.id != category.id },
            onDelete = { fate ->
                deleting = null
                editor = null
                actions.delete(category, fate)
            },
            onDismiss = { deleting = null },
        )
    }
}

/** Settings' back button and title; in a sheet, a close button; in onboarding, Continue (iOS's navigation bar). */
@Composable
private fun Header(mode: CategoriesMode, top: Dp, onClose: () -> Unit, canContinue: Boolean) {
    val colors = Dime.colors
    Column(Modifier.fillMaxWidth()) {
        Box(Modifier.background(colors.primaryBackground).padding(top = top)) {
            if (mode == CategoriesMode.Settings) {
                SheetHeader(t("Categories"), onClose, Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp), back = true)
            } else {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .padding(start = 16.dp, end = 16.dp, top = if (mode == CategoriesMode.Transaction) 16.dp else 0.dp)
                        .fillMaxWidth()
                        .height(44.dp),
                ) {
                    Text(t("Categories"), style = appFont(17, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.semantics { heading() })
                    if (mode == CategoriesMode.Transaction) {
                        GlassIconButton(R.drawable.ic_sf_xmark, t("Close"), onClose, Modifier.align(Alignment.CenterStart))
                    } else {
                        // Onboarding goes on once there's a category (iOS's prominent green button).
                        GlassIconButton(
                            R.drawable.ic_sf_arrow_right,
                            t("Continue"),
                            onClose,
                            Modifier.align(Alignment.CenterEnd),
                            foreground = if (canContinue) Color.White else colors.primaryText.copy(alpha = 0.3f),
                            tint = if (canContinue) colors.incomeGreen else colors.glassTint,
                            enabled = canContinue,
                        )
                    }
                }
            }
        }
        Spacer(Modifier.fillMaxWidth().height(24.dp).background(Brush.verticalGradient(listOf(colors.primaryBackground, colors.primaryBackground.copy(alpha = 0f)))))
    }
}

/** iOS's section header: an upper-case title and an optional button. */
@Composable
private fun SectionHeader(title: String, trailing: @Composable () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().height(32.dp).padding(horizontal = 14.dp)) {
        Text(
            title.uppercase(Locale.getDefault()),
            style = appFont(15, FontWeight.SemiBold),
            color = Dime.colors.subtitleText,
            maxLines = 1,
            modifier = Modifier.weight(1f).semantics { heading() },
        )
        trailing()
    }
}

/** iOS `SectionHeaderButton`: a symbol at the header's trailing edge. */
@Composable
private fun HeaderButton(icon: Int, description: String, tint: Color, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.CenterEnd,
        modifier = Modifier
            .size(44.dp, 32.dp)
            // A plain iOS button: no ripple.
            .clickable(interactionSource = null, indication = null, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description },
    ) {
        Icon(painterResource(icon), null, tint = tint, modifier = Modifier.height(15.dp))
    }
}

/** iOS's inset grouped list section: rows on a rounded card. */
@Composable
private fun Section(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(Dime.colors.settings), content = content)
}

@Composable
private fun Separator() {
    Box(Modifier.padding(start = 14.dp, end = 20.dp).fillMaxWidth().height(0.5.dp).background(Dime.colors.outline))
}

/**
 * The kind's categories. While [reordering], each drags by its handle; the new order shows straight away and is
 * saved on letting go.
 */
@Composable
private fun CategoryRows(
    categories: List<Category>,
    reordering: Boolean,
    deletingId: String?,
    onEdit: (Category) -> Unit,
    onDelete: (Category) -> Unit,
    onReorder: (List<Category>) -> Unit,
) {
    val colors = Dime.colors
    var order by remember(categories) { mutableStateOf(categories) }
    var dragged by remember { mutableStateOf<Int?>(null) }
    var drag by remember { mutableFloatStateOf(0f) }
    val rowHeight = with(LocalDensity.current) { RowHeight.toPx() }
    val target = dragged?.let { (it + (drag / rowHeight).roundToInt()).coerceIn(order.indices) }
    fun drop() {
        val from = dragged
        if (from != null && target != null && target != from) {
            order = order.moved(from, target)
            onReorder(order)
        }
        dragged = null
        drag = 0f
    }

    order.forEachIndexed { index, category ->
        val from = dragged
        // Rows between the dragged one and where it would land make room for it.
        val shift = when {
            from == null || target == null || index == from -> 0f
            index in (from + 1)..target -> -rowHeight
            index in target until from -> rowHeight
            else -> 0f
        }
        Column(Modifier.zIndex(if (index == from) 1f else 0f).graphicsLayer { translationY = if (index == from) drag else shift }) {
            if (index > 0) Separator()
            SwipeRow(enabled = !reordering, onClick = { if (!reordering) onEdit(category) }, onEdit = { onEdit(category) }, onDelete = { onDelete(category) }) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.fillMaxWidth().background(colors.settings).heightIn(min = RowHeight).padding(start = 14.dp, end = if (reordering) 0.dp else 14.dp),
                ) {
                    Text(category.emoji, style = TextStyle(fontSize = 15.sp))
                    Text(
                        category.name,
                        style = appFont(17),
                        color = if (category.id == deletingId) colors.alertRed else colors.primaryText,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (!category.income) Box(Modifier.size(20.dp).background(hexColor(category.colour), RoundedCornerShape(5.dp)))
                    if (reordering) Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(44.dp, RowHeight)
                            .semantics { contentDescription = t("Reorder") }
                            .pointerInput(category.id, index) {
                                detectDragGestures(
                                    onDragStart = { dragged = index },
                                    onDragEnd = ::drop,
                                    onDragCancel = ::drop,
                                    onDrag = { change, amount ->
                                        change.consume()
                                        drag += amount.y
                                    },
                                )
                            },
                    ) {
                        Icon(painterResource(R.drawable.ic_sf_line_3_horizontal), null, tint = colors.subtitleText.copy(alpha = 0.6f))
                    }
                }
            }
        }
    }
}

/**
 * iOS's swipe actions: swiping right reveals a yellow edit button and swiping left a red delete button; swiping past
 * half the row does it straight away.
 */
@Composable
private fun SwipeRow(enabled: Boolean, onClick: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit, content: @Composable () -> Unit) {
    val colors = Dime.colors
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    var offset by remember { mutableFloatStateOf(0f) }
    var width by remember { mutableIntStateOf(0) }
    val button = with(density) { 74.dp.toPx() }
    fun settle(to: Float) {
        scope.launch { animate(offset, to) { value, _ -> offset = value } }
    }
    fun act(action: () -> Unit) {
        settle(0f)
        action()
    }

    Box(Modifier.height(IntrinsicSize.Min).clipToBounds().onSizeChanged { width = it.width }) {
        if (offset != 0f) {
            val editing = offset > 0
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .align(if (editing) Alignment.CenterStart else Alignment.CenterEnd)
                    .fillMaxHeight()
                    .width(with(density) { abs(offset).toDp() })
                    .background(if (editing) colors.yellow else colors.alertRed)
                    .clickable { act(if (editing) onEdit else onDelete) },
            ) {
                Icon(painterResource(if (editing) R.drawable.ic_sf_pencil else R.drawable.ic_sf_trash_fill), t(if (editing) "Edit" else "Delete"), tint = Color.White)
            }
        }
        Box(
            Modifier
                .offset { IntOffset(offset.roundToInt(), 0) }
                .clickable { if (offset != 0f) settle(0f) else onClick() }
                .draggable(
                    rememberDraggableState { offset += it },
                    Orientation.Horizontal,
                    enabled = enabled,
                    onDragStopped = {
                        when {
                            offset > width / 2f -> act(onEdit)
                            offset < -width / 2f -> act(onDelete)
                            abs(offset) > button / 2 -> settle(sign(offset) * button)
                            else -> settle(0f)
                        }
                    },
                ),
        ) { content() }
    }
}

/** iOS `SuggestedCategoriesView`'s row: tap to add it. */
@Composable
private fun SuggestionRow(suggestion: SuggestedCategory, onClick: () -> Unit) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp),
    ) {
        Text(suggestion.emoji, style = TextStyle(fontSize = 15.sp))
        Text(t(suggestion.name), style = appFont(17), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.subtitleText, modifier = Modifier.size(15.dp))
    }
}
