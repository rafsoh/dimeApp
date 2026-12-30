package com.rafaelsoh.dime.ui.category

import androidx.lifecycle.ViewModel
import com.rafaelsoh.dime.ui.saving
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.CategoryFate
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.SuggestedCategory
import com.rafaelsoh.dime.domain.categoryName
import com.rafaelsoh.dime.domain.newCategory
import com.rafaelsoh.dime.domain.toCategory
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class CategoriesState(
    /** False until the database has been read, so the empty state doesn't flash up first. */
    val loaded: Boolean = false,
    /** Expense categories, then income ones, each in their order. */
    val categories: List<Category> = emptyList(),
    /** How many transactions each category has, by id. */
    val counts: Map<String, Int> = emptyMap(),
    /** iOS `incomeTracking`: without it, only expense categories are offered. */
    val incomeTracking: Boolean = true,
    val showSuggestions: Boolean = true,
    /** iOS `haptics`: 0 none. */
    val haptics: Int = 1,
) {
    fun kind(income: Boolean) = categories.filter { it.income == income }
}

/** What the categories page can do; each does nothing by default, for screenshots. */
interface CategoryActions {
    /** Adds a category named as typed; the page has checked it first. */
    fun add(name: String, emoji: String, colour: String, income: Boolean) {}
    fun edit(category: Category, name: String, emoji: String, colour: String) {}
    fun add(suggestion: SuggestedCategory, income: Boolean) {}
    /** Saves one kind's categories in the order given. */
    fun reorder(categories: List<Category>) {}
    fun delete(category: Category, fate: CategoryFate) {}
    fun showSuggestions(show: Boolean) {}
}

class CategoriesViewModel(private val dao: DimeDao, private val settings: SettingsStore) : ViewModel(), CategoryActions {
    val state: StateFlow<CategoriesState> = combine(
        dao.categories(),
        dao.categoryTransactionCounts(),
        settings.flow(Keys.incomeTracking),
        settings.flow(Keys.categorySuggestions),
        settings.flow(Keys.haptics),
    ) { categories, counts, incomeTracking, suggestions, haptics ->
        CategoriesState(true, categories, counts, incomeTracking, suggestions, haptics)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), CategoriesState())

    private fun save(category: Category) {
        viewModelScope.saving { dao.save(category) }
    }

    override fun add(name: String, emoji: String, colour: String, income: Boolean) =
        save(newCategory(categoryName(name), emoji, colour, income, state.value.categories))

    override fun edit(category: Category, name: String, emoji: String, colour: String) =
        save(category.copy(name = categoryName(name), emoji = emoji, colour = if (category.income) category.colour else colour))

    override fun add(suggestion: SuggestedCategory, income: Boolean) = save(suggestion.toCategory(income, state.value.categories))

    override fun reorder(categories: List<Category>) {
        viewModelScope.saving { dao.reorderCategories(categories) }
    }

    override fun delete(category: Category, fate: CategoryFate) {
        viewModelScope.saving { dao.delete(category, fate) }
    }

    override fun showSuggestions(show: Boolean) {
        viewModelScope.launch { settings.set(Keys.categorySuggestions, show) }
    }
}
