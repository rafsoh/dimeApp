package com.rafaelsoh.dime.ui.home

import android.net.Uri
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.rafaelsoh.dime.ui.account.AccountsScreen
import com.rafaelsoh.dime.ui.budget.BudgetScreen
import com.rafaelsoh.dime.ui.category.CategoriesScreen
import com.rafaelsoh.dime.ui.insights.InsightsScreen
import com.rafaelsoh.dime.ui.log.LogScreen
import com.rafaelsoh.dime.ui.plan.PlanSection
import com.rafaelsoh.dime.ui.plan.SavingsScreen
import com.rafaelsoh.dime.ui.plan.SavingsIntro
import com.rafaelsoh.dime.ui.settings.QuickAddScreen
import com.rafaelsoh.dime.ui.settings.SettingsScreen
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.transaction.TransactionScreen

/** Pages Settings pushes. */
private enum class Pushed { Categories, Accounts, QuickAdd }

/** iOS `HomeView`: the current tab's screen with the custom tab bar floating over its bottom. */
@Composable
fun HomeScreen(
    route: Uri? = null, onRouted: () -> Unit = {}, savingsIntro: Boolean = false, onIntroClosed: () -> Unit = {},
) {
    var currentTab by rememberSaveable { mutableStateOf(Tab.Log) }
    var addTransaction by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    // A page Settings pushes over the whole screen, tab bar included, as on iOS.
    var pushed by rememberSaveable { mutableStateOf<Pushed?>(null) }

    var section by rememberSaveable { mutableStateOf(PlanSection.Budgets) }
    var planId by rememberSaveable { mutableStateOf<String?>(null) }
    var searching by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(route) {
        if (route?.scheme != "dimeapp") return@LaunchedEffect
        pushed = null
        editing = null
        addTransaction = false
        searching = false
        planId = null
        when (route.host?.lowercase()) {
            "newexpense" -> addTransaction = true
            "search" -> { currentTab = Tab.Log; searching = true }
            "log" -> { currentTab = Tab.Log; editing = route.getQueryParameter("id") }
            "insights" -> currentTab = Tab.Insights
            "budget", "goals", "debts" -> {
                currentTab = Tab.Budget
                section = when (route.host?.lowercase()) {
                    "goals" -> PlanSection.Goals
                    "debts" -> PlanSection.Debts
                    else -> PlanSection.Budgets
                }
                planId = route.getQueryParameter("id") ?: route.getQueryParameter("budget")
            }
            "quickadd" -> { currentTab = Tab.Settings; pushed = Pushed.QuickAdd }
        }
        onRouted()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Dime.colors.primaryBackground),
    ) {
        // Tabs switch instantly, without animation, as on iOS.
        when (currentTab) {
            Tab.Log -> LogScreen(onEdit = { editing = it }, startsSearching = searching)
            Tab.Insights -> InsightsScreen(onEdit = { editing = it })
            Tab.Budget -> if (section == PlanSection.Budgets) {
                BudgetScreen({ editing = it }, { section = it }, planId, { planId = null })
            } else {
                SavingsScreen(section, { section = it }, planId, { planId = null })
            }
            Tab.Settings -> SettingsScreen(
                onCategories = { pushed = Pushed.Categories },
                onAccounts = { pushed = Pushed.Accounts },
                onQuickAdd = { pushed = Pushed.QuickAdd },
            )
        }

        CustomTabBar(
            currentTab = currentTab,
            onSelect = { currentTab = it; searching = false },
            onAdd = { addTransaction = true },
            modifier = Modifier.align(Alignment.BottomCenter),
        )

        AnimatedContent(
            targetState = pushed,
            transitionSpec = {
                if (targetState != null) slideInHorizontally(tween(350)) { it } togetherWith ExitTransition.None
                else EnterTransition.None togetherWith slideOutHorizontally(tween(350)) { it }
            },
            label = "pushed",
        ) { page ->
            when (page) {
                Pushed.Categories -> CategoriesScreen(onClose = { pushed = null })
                Pushed.Accounts -> AccountsScreen(onClose = { pushed = null })
                Pushed.QuickAdd -> QuickAddScreen(onClose = { pushed = null })
                null -> Unit
            }
        }
    }

    if (savingsIntro) SavingsIntro(onIntroClosed) {
        currentTab = Tab.Budget
        section = PlanSection.Goals
    }
    if (addTransaction) TransactionScreen(editingId = null, onDismiss = { addTransaction = false })
    editing?.let { id -> TransactionScreen(editingId = id, onDismiss = { editing = null }) }
}
