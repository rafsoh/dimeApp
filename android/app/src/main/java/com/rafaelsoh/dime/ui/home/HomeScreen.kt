package com.rafaelsoh.dime.ui.home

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
import com.rafaelsoh.dime.ui.budget.BudgetScreen
import com.rafaelsoh.dime.ui.category.CategoriesScreen
import com.rafaelsoh.dime.ui.insights.InsightsScreen
import com.rafaelsoh.dime.ui.log.LogScreen
import com.rafaelsoh.dime.ui.settings.SettingsScreen
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.transaction.TransactionScreen

/** iOS `HomeView`: the current tab's screen with the custom tab bar floating over its bottom. */
@Composable
fun HomeScreen() {
    var currentTab by rememberSaveable { mutableStateOf(Tab.Log) }
    var addTransaction by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var categories by rememberSaveable { mutableStateOf(false) }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Dime.colors.primaryBackground),
    ) {
        // Tabs switch instantly, without animation, as on iOS.
        when (currentTab) {
            Tab.Log -> LogScreen(onEdit = { editing = it })
            Tab.Insights -> InsightsScreen(onEdit = { editing = it })
            Tab.Budget -> BudgetScreen(onEdit = { editing = it })
            Tab.Settings -> SettingsScreen(onCategories = { categories = true })
        }

        CustomTabBar(
            currentTab = currentTab,
            onSelect = { currentTab = it },
            onAdd = { addTransaction = true },
            modifier = Modifier.align(Alignment.BottomCenter),
        )

        // Pushed from Settings over the whole screen, tab bar included, as on iOS.
        if (categories) CategoriesScreen(onClose = { categories = false })
    }

    if (addTransaction) TransactionScreen(editingId = null, onDismiss = { addTransaction = false })
    editing?.let { id -> TransactionScreen(editingId = id, onDismiss = { editing = null }) }
}
