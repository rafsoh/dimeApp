package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Category
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CategoriesTest {
    private val food = Category(name = "Food", emoji = "🍔", colour = "#279AF4", income = false, sortOrder = 3)
    private val rent = Category(name = "Rent", emoji = "🏠", colour = "#EC7A58", income = false, sortOrder = 7)
    private val pay = Category(name = "Paycheck", emoji = "💰", colour = INCOME_CATEGORY_COLOUR, income = true, sortOrder = 0)

    @Test fun `problems come in iOS's order`() {
        assertEquals(CategoryProblem.Incomplete, categoryProblem("  ", "", listOf(food)))
        assertEquals(CategoryProblem.MissingName, categoryProblem(" ", "🍕", listOf(food)))
        assertEquals(CategoryProblem.MissingEmoji, categoryProblem("Pizza", "", listOf(food)))
        assertEquals(CategoryProblem.Duplicate, categoryProblem("Food", "🍔", listOf(food)))
        assertEquals(CategoryProblem.DuplicateEmoji, categoryProblem("Burgers", "🍔", listOf(food)))
        assertEquals(CategoryProblem.DuplicateName, categoryProblem("Food", "🍕", listOf(food)))
        assertNull(categoryProblem("Pizza", "🍕", listOf(food)))
    }

    @Test fun `names are compared as they would be saved`() {
        assertEquals(CategoryProblem.DuplicateName, categoryProblem("  food ", "🍕", listOf(food)))
    }

    @Test fun `an edited category is checked against the others only`() {
        assertNull(categoryProblem("Food", "🍔", listOf(rent)))
    }

    @Test fun `names are trimmed and capitalised like Swift's capitalized`() {
        assertEquals("Eating Out", categoryName("  eating OUT "))
        assertEquals("Part-Time", categoryName("part-time"))
        assertEquals("Mcdonald's", categoryName("McDonald's"))
        assertEquals("3d Prints", categoryName("3D prints"))
    }

    @Test fun `colours go in palette order, skipping used ones, then repeat`() {
        assertEquals("#279AF4", nextCategoryColour(emptyList()))
        assertEquals("#A6678A", nextCategoryColour(listOf("#279AF4", "#EC7A58", "#123456")))
        assertEquals(CategoryColours[1], nextCategoryColour(CategoryColours + "#123456"))
    }

    @Test fun `a new category goes after the others of its kind`() {
        val made = newCategory("Pizza", "🍕", "#C56AF7", income = false, existing = listOf(food, rent, pay))
        assertEquals(8L, made.sortOrder)
        assertEquals("#C56AF7", made.colour)
        assertEquals(1L, newCategory("Tips", "🪙", "#C56AF7", income = true, existing = listOf(food, pay)).sortOrder)
        assertEquals(0L, newCategory("Tips", "🪙", "#C56AF7", income = true, existing = listOf(food)).sortOrder)
    }

    @Test fun `income categories take no colour`() {
        assertEquals(INCOME_CATEGORY_COLOUR, newCategory("Tips", "🪙", "#C56AF7", income = true, existing = emptyList()).colour)
    }

    @Test fun `the emoji field keeps only the newest emoji`() {
        assertEquals("🍕", lastEmoji("🍔🍕"))
        assertEquals("👨‍👩‍👦", lastEmoji("a👨‍👩‍👦b"))
        assertEquals("🇸🇬", lastEmoji("🇸🇬"))
        assertEquals("1️⃣", lastEmoji("1️⃣"))
        assertEquals("❤️", lastEmoji("❤️"))
        assertEquals("", lastEmoji("abc 1#"))
        assertEquals("", lastEmoji(""))
    }

    @Test fun `suggestions leave out names and emoji already used`() {
        val shown = suggestions(income = false, kind = listOf(food, rent.copy(name = "Home", emoji = "🚆")))
        assertEquals(SuggestedCategory.expenses.size - 2, shown.size)
        assertEquals("Rent", shown.first().name)
        assertEquals(SuggestedCategory.incomes.drop(1), suggestions(income = true, kind = listOf(pay)))
    }

    @Test fun `a suggestion takes the next free colour of its kind`() {
        val made = SuggestedCategory.expenses[1].toCategory(income = false, existing = listOf(food, pay))
        assertEquals(Category(id = made.id, name = "Transport", emoji = "🚆", colour = "#EC7A58", income = false, sortOrder = 4, createdAt = made.createdAt), made)
        assertEquals(INCOME_CATEGORY_COLOUR, SuggestedCategory.incomes[1].toCategory(income = true, existing = listOf(food, pay)).colour)
    }

    @Test fun `moving puts the item at the index it ends up at`() {
        val list = listOf("a", "b", "c", "d")
        assertEquals(listOf("b", "c", "a", "d"), list.moved(0, 2))
        assertEquals(listOf("d", "a", "b", "c"), list.moved(3, 0))
        assertEquals(list, list.moved(1, 1))
    }
}
