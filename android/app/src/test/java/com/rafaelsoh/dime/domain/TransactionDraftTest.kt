package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant

class TransactionDraftTest {
    private val date = Instant.parse("2025-02-11T13:13:00Z")
    private val food = Category(id = "FOOD", name = "Food", emoji = "🍔", colour = "#279AF4", income = false)
    private val draft = TransactionDraft.new("USD", decimalPoint = true, date = date)

    private fun TransactionDraft.typed(vararg digits: Int) = copy(entry = digits.fold(entry) { e, d -> e.type(d) })

    @Test fun needsAnAmount() {
        assertTrue(draft.missingAmount)
        assertTrue(draft.copy(entry = draft.entry.point()).missingAmount)
        assertFalse(draft.typed(0, 1).missingAmount)
    }

    @Test fun savesANewTransaction() {
        val saved = draft.typed(5).withNote("  Coffee ").copy(categoryId = food.id, repeat = Repeat(RepeatUnit.Week, 2))
            .toTransaction(null, food)
        assertEquals(BigDecimal("5"), saved.amount)
        assertEquals("USD", saved.currency)
        assertEquals(date, saved.date)
        assertEquals("Coffee", saved.note)
        assertEquals(food.id, saved.categoryId)
        assertEquals(Repeat(RepeatUnit.Week, 2), saved.repeat)
        assertFalse(saved.income)
    }

    @Test fun aBlankNoteTakesTheCategorysName() {
        assertEquals("Food", draft.typed(5).withNote("  ").toTransaction(null, food).note)
        assertEquals("", draft.typed(5).toTransaction(null, null).note)
    }

    @Test fun aDeletedCategoryIsDropped() {
        assertNull(draft.typed(5).copy(categoryId = "GONE").toTransaction(null, null).categoryId)
    }

    @Test fun switchingKindClearsTheCategory() {
        val categorised = draft.copy(categoryId = food.id)
        assertNull(categorised.withIncome(true).categoryId)
        assertEquals(food.id, categorised.withIncome(false).categoryId)
    }

    @Test fun notesAreLimited() {
        assertEquals(TransactionDraft.NOTE_LIMIT, draft.withNote("x".repeat(80)).note.length)
    }

    @Test fun editingKeepsWhatThePageDoesntShow() {
        val original = Transaction(
            id = "T1", amount = BigDecimal("12.5"), currency = "EUR", income = false, date = date, note = "Lunch",
            categoryId = food.id, accountId = "ACC", transferId = null, fromRepeat = true,
        )
        val edit = TransactionDraft.of(original, decimalPoint = true)
        assertEquals("12.50", edit.entry.text)
        assertFalse(edit.hasChanges(original))

        val saved = edit.copy(entry = edit.entry.delete().delete().type(9)).toTransaction(original, food)
        assertEquals(original.copy(amount = BigDecimal("12.9")), saved)
    }

    @Test fun knowsWhenThereAreChanges() {
        assertFalse(draft.hasChanges(null))
        assertTrue(draft.typed(1).hasChanges(null))
        assertTrue(draft.withNote("Taxi").hasChanges(null))
        assertFalse(draft.withNote("   ").hasChanges(null))

        val original = draft.typed(5).toTransaction(null, null)
        val edit = TransactionDraft.of(original, decimalPoint = true)
        assertTrue(edit.withIncome(true).hasChanges(original))
        assertTrue(edit.copy(date = date.plusSeconds(60)).hasChanges(original))
        assertTrue(edit.copy(repeat = Repeat(RepeatUnit.Day, 1)).hasChanges(original))
    }
}
