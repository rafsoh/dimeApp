package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.domain.TransactionDraft
import com.rafaelsoh.dime.ui.components.LocalGlassBlurEnabled
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.transaction.TransactionContent
import com.rafaelsoh.dime.ui.transaction.TransactionState
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The add page in its sheet, captured with the sheets it opens (they're windows of their own). */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class TransactionScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private val now = Samples.TODAY.atTime(21, 13).atZone(Samples.ZONE)

    private fun draft(amount: String, note: String, income: Boolean = false, decimalPoint: Boolean = true) =
        TransactionDraft.new("USD", decimalPoint, date = now.toInstant()).let { draft ->
            draft.copy(entry = amount.fold(draft.entry) { entry, key -> if (key == '.') entry.point() else entry.type(key.digitToInt()) })
        }.withIncome(income).withNote(note)

    private fun screenshot(
        name: String,
        state: TransactionState,
        blurEnabled: Boolean = true,
        action: () -> Unit = {},
    ) {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides blurEnabled) {
                DimeTheme(scheme.value) {
                    Box(Modifier.fillMaxSize().background(Dime.colors.primaryBackground))
                    TransactionContent(state, onChange = {}, onSave = { true }, onDelete = {}, onDismiss = {}, now = now)
                }
            }
        }
        action()
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test
    fun newExpense() = screenshot(
        "transaction-expense",
        TransactionState(draft("5.80", "Oat latte").copy(categoryId = Samples.food.id), categories = Samples.categories),
    )

    /** Also the till-style number entry, with its delete key on the pad. */
    @Test
    fun income() = screenshot(
        "transaction-income",
        TransactionState(draft("25000", "Freelance", income = true, decimalPoint = false).copy(categoryId = Samples.salary.id), categories = Samples.categories),
    )

    /** With only Main, the account still shows, so accounts are there to find before there's a second one. */
    @Test
    fun oneAccount() = screenshot(
        "transaction-one-account",
        TransactionState(draft("5.80", "Oat latte").copy(categoryId = Samples.food.id), categories = Samples.categories, accounts = listOf(Samples.main)),
    )

    @Test
    fun kindMenu() = screenshot(
        "transaction-kind-menu",
        TransactionState(draft("5.80", "Oat latte"), categories = Samples.categories, accounts = Samples.accounts),
        blurEnabled = false,
    ) { compose.onNodeWithContentDescription("Type, Expense").performClick() }

    @Test
    fun transfer() = screenshot(
        "transaction-transfer",
        TransactionState(
            draft("200", "Rainy day").withKind(EntryKind.Transfer, Samples.accounts.map { it.id }),
            categories = Samples.categories,
            accounts = Samples.accounts,
        ),
    )

    @Test
    fun accountPicker() = screenshot(
        "transaction-account-picker",
        TransactionState(draft("5.80", "Oat latte"), categories = Samples.categories, accounts = Samples.accounts),
    ) { compose.onNodeWithContentDescription("Account, Main").performClick() }

    @Test
    fun categoryPicker() = screenshot(
        "transaction-category-picker",
        TransactionState(draft("5.80", "Oat latte").copy(categoryId = Samples.food.id), categories = Samples.categories),
    ) { compose.onNodeWithContentDescription("Category, Food").performClick() }

    @Test
    fun datePicker() = screenshot(
        "transaction-date-picker",
        TransactionState(draft("5.80", "Oat latte").copy(categoryId = Samples.food.id), categories = Samples.categories),
    ) { compose.onNodeWithContentDescription("Date, Today, 9:13 PM").performClick() }

    @Test
    fun repeatMenu() = screenshot(
        "transaction-repeat-menu",
        TransactionState(draft("5.80", "Oat latte").copy(repeat = Repeat(RepeatUnit.Week, 3)), categories = Samples.categories),
        blurEnabled = false,
    ) { compose.onNodeWithContentDescription("transaction recurs weekly, button to edit recurring duration").performClick() }

    @Test
    fun edit() {
        val original = Samples.transactions.first().copy(repeat = Repeat(RepeatUnit.Month, 1))
        screenshot(
            "transaction-edit",
            TransactionState(TransactionDraft.of(original, decimalPoint = true), original, Samples.categories),
        )
    }
}
