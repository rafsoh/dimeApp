package com.rafaelsoh.dime.screenshots

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.ui.category.CategoriesContent
import com.rafaelsoh.dime.ui.category.CategoriesMode
import com.rafaelsoh.dime.ui.category.CategoriesState
import com.rafaelsoh.dime.ui.category.CategoryActions
import com.rafaelsoh.dime.ui.category.CategoryEditorSheet
import com.rafaelsoh.dime.ui.category.DeleteCategorySheet
import com.rafaelsoh.dime.ui.category.EditorTarget
import com.rafaelsoh.dime.ui.components.LocalGlassBlurEnabled
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.util.Locale

/** The categories page in its three places, its editor and its delete sheet (windows of their own, so captured whole). */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class CategoriesScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private val state = CategoriesState(loaded = true, categories = Samples.categories, counts = mapOf(Samples.food.id to 48))
    private val actions = object : CategoryActions {}

    @Composable
    private fun Page(state: CategoriesState = this.state, mode: CategoriesMode = CategoriesMode.Settings, income: Boolean = false) =
        CategoriesContent(state, actions, mode, income)

    @Before fun loadEnglish() = Strings.load(ApplicationProvider.getApplicationContext<Context>().assets, Locale.ENGLISH)

    private fun capture(
        name: String,
        action: () -> Unit = {},
        blurEnabled: Boolean = true,
        content: @Composable () -> Unit,
    ) {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides blurEnabled) {
                DimeTheme(scheme.value) { content() }
            }
        }
        action()
        // Past the tap's ripple.
        compose.mainClock.advanceTimeBy(1_000)
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test
    fun expenses() = capture("categories") { Page() }

    @Test
    fun income() = capture("categories-income") { Page(income = true) }

    @Test
    fun reorder() = capture("categories-reorder", { compose.onNodeWithContentDescription("Reorder").performClick() }) { Page() }

    @Test
    fun suggestionsHidden() = capture("categories-suggestions-hidden") {
        Page(CategoriesState(loaded = true, showSuggestions = false))
    }

    @Test
    fun hidingSuggestionsKeepsTheEmptyCategorySection() {
        val initial = CategoriesState(loaded = true, showSuggestions = true)
        val shown = mutableStateOf(initial)
        val toggleSuggestions = object : CategoryActions {
            override fun showSuggestions(show: Boolean) {
                shown.value = initial.copy(showSuggestions = show)
            }
        }
        compose.setContent {
            DimeTheme { CategoriesContent(shown.value, toggleSuggestions, CategoriesMode.Settings) }
        }

        compose.onNodeWithContentDescription("Hide Suggestions").performClick()
        compose.onNodeWithText("EXPENSE CATEGORIES").assertExists()
        compose.onNodeWithText("No expense categories found").assertExists()
        compose.onNodeWithContentDescription("Show Suggestions").assertExists()
    }

    @Test
    fun fromCategoryPicker() = capture("categories-sheet") { Page(mode = CategoriesMode.Transaction) }

    @Test
    fun newCategory() = capture("category-editor-new") {
        Page()
        CategoryEditorSheet(EditorTarget(null, income = false), state, actions, onDelete = {}, onEdited = {}, onDismiss = {})
    }

    @Test
    fun editCategory() = capture("category-editor-edit") {
        Page()
        CategoryEditorSheet(EditorTarget(Samples.food, income = false), state, actions, onDelete = {}, onEdited = {}, onDismiss = {})
    }

    @Test
    fun savingAnExpenseCategoryClosesTheEditor() {
        val open = mutableStateOf(true)
        var savedName: String? = null
        val editActions = object : CategoryActions {
            override fun edit(category: Category, name: String, emoji: String, colour: String) {
                savedName = name
            }
        }
        compose.setContent {
            DimeTheme {
                if (open.value) {
                    CategoryEditorSheet(
                        EditorTarget(Samples.food, income = false), state, editActions,
                        onDelete = {}, onEdited = {}, onDismiss = { open.value = false },
                    )
                }
            }
        }

        compose.onNodeWithContentDescription("Save Category").performClick()
        compose.waitForIdle()
        assertEquals(Samples.food.name, savedName)
        compose.onNodeWithContentDescription("Save Category").assertDoesNotExist()
    }

    @Test
    fun colours() = capture(
        "category-editor-colours",
        { compose.onNodeWithContentDescription("Colour").performClick() },
        // The software capture of a separate popup window cannot allocate a RenderScript surface.
        blurEnabled = false,
    ) {
        Page()
        CategoryEditorSheet(EditorTarget(Samples.food, income = false), state, actions, onDelete = {}, onEdited = {}, onDismiss = {})
    }

    @Test
    fun missingEmoji() = capture("category-editor-missing", { compose.onNodeWithContentDescription("Add Category").performClick() }) {
        Page()
        CategoryEditorSheet(EditorTarget(null, income = false), state, actions, onDelete = {}, onEdited = {}, onDismiss = {})
    }

    @Composable
    private fun Delete(category: Category, count: Int) {
        Page()
        DeleteCategorySheet(category, count, Samples.categories.filter { !it.income && it.id != category.id }, onDelete = {}, onDismiss = {})
    }

    @Test
    fun deleteMoving() = capture("category-delete-move") { Delete(Samples.food, 48) }

    @Test
    fun deleteMenu() = capture(
        "category-delete-menu",
        { compose.onNodeWithText("No Category").performClick() },
        blurEnabled = false,
    ) { Delete(Samples.food, 48) }

    @Test
    fun deleteThem() = capture("category-delete-them", { compose.onNodeWithText("Delete them").performClick() }) { Delete(Samples.food, 48) }

    @Test
    fun deleteEmpty() = capture("category-delete-empty") { Delete(Samples.rent, 0) }
}
