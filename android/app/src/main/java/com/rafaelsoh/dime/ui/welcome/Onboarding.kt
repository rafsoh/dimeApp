package com.rafaelsoh.dime.ui.welcome

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.CategoryFate
import com.rafaelsoh.dime.domain.SuggestedCategory
import com.rafaelsoh.dime.domain.newCategory
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.category.CategoriesState
import com.rafaelsoh.dime.ui.category.CategoryActions
import com.rafaelsoh.dime.ui.category.CategoryEditorSheet
import com.rafaelsoh.dime.ui.category.DeleteCategorySheet
import com.rafaelsoh.dime.ui.category.EditorTarget
import com.rafaelsoh.dime.ui.category.SectionHeader
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.settings.ReminderTimeRows
import com.rafaelsoh.dime.ui.settings.ReminderToggles
import com.rafaelsoh.dime.ui.settings.Section
import com.rafaelsoh.dime.ui.settings.SectionSpacing
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

// iOS Onboarding.swift and WelcomeSheetView.swift: the pieces its pages share, the categories and the reminders.

/** The categories a new person starts with, by their English names, with the colours expenses start in. */
private val StartingExpenses = mapOf(
    "Food" to "#EC7A58", "Transport" to "#279AF4", "Rent" to "#C56AF7",
    "Subscriptions" to "#ED80A2", "Groceries" to "#5FAF9F", "Utilities" to "#F3BF56",
)

/** Saved at Continue on Accounts, unless an import has already brought some. */
fun startingCategories(): List<Category> = buildList {
    for ((name, colour) in StartingExpenses) {
        val suggestion = SuggestedCategory.expenses.first { it.name == name }
        add(newCategory(t(name), suggestion.emoji, colour, income = false, existing = this))
    }
    SuggestedCategory.incomes.first { it.name == "Paycheck" }.let { add(newCategory(t(it.name), it.emoji, "", income = true, existing = this)) }
}

/** The bar an onboarding page's main action sits in, over a fade. */
@Composable
internal fun OnboardingBar(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val colors = Dime.colors
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Box(
        contentAlignment = Alignment.TopCenter,
        modifier = modifier
            .fillMaxWidth()
            .background(Brush.verticalGradient(0f to colors.primaryBackground.copy(alpha = 0f), 0.35f to colors.primaryBackground))
            .padding(start = 16.dp, end = 16.dp, top = 24.dp, bottom = bottom + 12.dp),
    ) { Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.widthIn(max = 560.dp), content = content) }
}

/** The main action of every onboarding page. */
@Composable
internal fun OnboardingButton(title: String, onClick: () -> Unit, enabled: Boolean = true) {
    val colors = Dime.colors
    Box(Modifier.alpha(if (enabled) 1f else 0.4f)) { CapsuleButton(title, colors.lightIcon, colors.darkBackground) { if (enabled) onClick() } }
}

/** A plain second choice under the main action. */
@Composable
internal fun OnboardingLink(title: String, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Text(title, style = appFont(17, FontWeight.SemiBold), color = Dime.colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun OnboardingPage(title: String, onBack: () -> Unit, trailing: @Composable () -> Unit, bar: @Composable ColumnScope.() -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    Box(Modifier.fillMaxSize().background(Dime.colors.primaryBackground)) {
        Column(
            content = content,
            modifier = Modifier.fillMaxSize().glassSource().verticalScroll(rememberScrollState()).pageColumn(592.dp)
                .padding(start = 16.dp, end = 16.dp, top = top + 76.dp, bottom = bottom + 104.dp),
        )
        Box(Modifier.fillMaxWidth().headerFade().padding(top = top)) {
            SheetHeader(title, onBack, Modifier.pageColumn(592.dp).padding(start = 20.dp, end = 20.dp, top = 20.dp), back = true, trailing = trailing)
        }
        OnboardingBar(Modifier.align(Alignment.BottomCenter), bar)
    }
}

/** A suggestion or a category of the person's own, as a chip that's on when the category exists. */
private data class Chip(val name: String, val emoji: String, val category: Category?, val suggestion: SuggestedCategory?)

/** The suggestions, each on when there's a category like it, then the person's other categories. */
private fun chips(state: CategoriesState, income: Boolean): List<Chip> {
    val remaining = state.kind(income).toMutableList()
    val suggested = (if (income) SuggestedCategory.incomes else SuggestedCategory.expenses).map { suggestion ->
        val name = t(suggestion.name)
        val category = remaining.firstOrNull { it.emoji == suggestion.emoji || it.name == name }?.also { remaining -= it }
        Chip(category?.name ?: name, category?.emoji ?: suggestion.emoji, category, suggestion)
    }
    return suggested + remaining.map { Chip(it.name, it.emoji, it, null) }
}

/** iOS `OnboardingCategoriesView`: suggested categories as chips to switch on and off, with the person's own among them. */
@Composable
fun OnboardingCategories(state: CategoriesState, actions: CategoryActions, onBack: () -> Unit, onContinue: () -> Unit) {
    val feedback = LocalHapticFeedback.current
    var editor by remember { mutableStateOf<EditorTarget?>(null) }
    var deleting by remember { mutableStateOf<Category?>(null) }

    fun toggle(chip: Chip, income: Boolean) {
        val category = chip.category
        when {
            category == null -> {
                val suggestion = chip.suggestion ?: return
                // Off and on again, it comes back in its own colour, unless that's been taken.
                val colour = StartingExpenses[suggestion.name]?.takeIf { colour -> !income && state.kind(false).none { it.colour == colour } }
                if (colour != null) actions.add(chip.name, chip.emoji, colour, income) else actions.add(suggestion, income)
            }
            // An import can have filled it already, and then it's worth asking what happens to those.
            (state.counts[category.id] ?: 0) > 0 -> { deleting = category; return }
            else -> actions.delete(category, CategoryFate.Move(null))
        }
        if (state.haptics != 0) feedback.performHapticFeedback(HapticFeedbackType.ContextClick)
    }

    OnboardingPage(
        t("Categories"), onBack,
        trailing = { GlassIconButton(R.drawable.ic_sf_plus, t("New Category"), { editor = EditorTarget(null, false) }) },
        bar = { OnboardingButton(t("Continue"), onContinue) },
    ) {
        for (income in if (state.incomeTracking) listOf(false, true) else listOf(false)) {
            SectionHeader(t(if (income) "Income" else "Expenses")) {}
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(bottom = 20.dp),
            ) {
                for (chip in chips(state, income)) CategoryChip(chip, onClick = { toggle(chip, income) }, onLongClick = { chip.category?.let { editor = EditorTarget(it, income) } })
            }
        }
    }

    editor?.let { CategoryEditorSheet(it, state, actions, onDelete = { category -> deleting = category }, onEdited = {}, onDismiss = { editor = null }) }
    deleting?.let { category ->
        DeleteCategorySheet(
            category, state.counts[category.id] ?: 0, state.kind(category.income).filter { it.id != category.id },
            onDelete = { deleting = null; editor = null; actions.delete(category, it) }, onDismiss = { deleting = null },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CategoryChip(chip: Chip, onClick: () -> Unit, onLongClick: () -> Unit) {
    val colors = Dime.colors
    val on = chip.category != null
    val tint = chip.category?.let { if (it.income) colors.incomeGreen else hexColor(it.colour) } ?: colors.subtitleText
    val fill by animateColorAsState(if (on) tint.copy(alpha = if (colors.isDark) 0.24f else 0.17f) else if (colors.isDark) colors.settings else colors.secondaryBackground, label = "chip")
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        modifier = Modifier
            .heightIn(min = 42.dp)
            .clip(CircleShape)
            .background(fill)
            .combinedClickable(role = Role.Checkbox, onClick = onClick, onLongClick = onLongClick)
            .semantics { selected = on }
            .padding(start = 12.dp, end = 13.dp),
    ) {
        Text(chip.emoji, style = appFont(17))
        Text(chip.name, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        // One width for both, so switching a chip never moves the ones after it.
        Box(Modifier.size(16.dp), contentAlignment = Alignment.Center) {
            Icon(painterResource(if (on) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_plus), null, tint = tint, modifier = Modifier.size(13.dp))
        }
    }
}

/** What's picked on the reminders page, saved only when reminders are turned on. */
data class ReminderChoice(val daily: Boolean, val upcoming: Boolean, val option: Int, val custom: LocalTime) {
    val time: LocalTime get() = when (option) { 1 -> LocalTime.of(8, 0); 2 -> LocalTime.of(20, 0); else -> custom }
}

/** iOS `OnboardingRemindersView`. */
@Composable
fun OnboardingReminders(onBack: () -> Unit, onSkip: () -> Unit, onTurnOn: (ReminderChoice) -> Unit) {
    var daily by rememberSaveable { mutableStateOf(true) }
    var upcoming by rememberSaveable { mutableStateOf(true) }
    // The evening, when there's a day's spending to log.
    var option by rememberSaveable { mutableIntStateOf(2) }
    var minutes by rememberSaveable { mutableIntStateOf(20 * 60) }
    val choice = ReminderChoice(daily, upcoming, option, LocalTime.of(minutes / 60, minutes % 60))
    OnboardingPage(
        t("Reminders"), onBack,
        trailing = {},
        bar = {
            OnboardingButton(t("Turn On Reminders"), { onTurnOn(choice) }, enabled = daily || upcoming)
            OnboardingLink(t("Not Now"), onSkip)
        },
    ) {
        ReminderPreview(choice.time, Modifier.padding(top = 20.dp, bottom = 36.dp).alpha(if (daily) 1f else 0.4f))
        Section { ReminderToggles(daily, { daily = it }, upcoming, { upcoming = it }) }
        com.rafaelsoh.dime.ui.settings.SectionHeader(t("Time"), Modifier.padding(top = SectionSpacing))
        Section { ReminderTimeRows(option, { option = it }, choice.custom) { minutes = it.hour * 60 + it.minute } }
        Box(Modifier.height(40.dp))
    }
}

/** The daily check-in as it will arrive. */
@Composable
private fun ReminderPreview(time: LocalTime, modifier: Modifier) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(11.dp),
        modifier = modifier.fillMaxWidth().background(colors.settings, RoundedCornerShape(24.dp)).semantics(mergeDescendants = true) {}.padding(horizontal = 14.dp, vertical = 13.dp),
    ) {
        Image(painterResource(R.drawable.welcome_app_icon), null, Modifier.size(38.dp).clip(RoundedCornerShape(9.dp)))
        Column {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(t("Keep the streak going!"), style = appFont(15, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.weight(1f))
                Text(time.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)), style = appFont(13), color = colors.subtitleText, maxLines = 1)
            }
            Text(t("Remember to input your expenses today."), style = appFont(15), color = colors.primaryText)
        }
    }
}
