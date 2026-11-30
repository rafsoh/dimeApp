package com.rafaelsoh.dime.screenshots

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/**
 * Sample data for screenshot tests, like the iOS marketing screenshots (docs/assets). Fixed ids and dates
 * so renders don't change between runs; "today" is [TODAY].
 */
object Samples {
    val ZONE: ZoneId = ZoneId.of("Asia/Singapore")
    val TODAY: LocalDate = LocalDate.of(2025, 2, 11)

    val main = Account(id = Account.MAIN_ID, name = "Main")
    val savings = Account(id = "ACC-SAVINGS", name = "Savings", symbol = "banknote", sortOrder = 1)
    val accounts = listOf(main, savings)

    val food = Category(id = "CAT-FOOD", name = "Food", emoji = "🍔", colour = "#279AF4", income = false, sortOrder = 0)
    val rent = Category(id = "CAT-RENT", name = "Rent", emoji = "🏠", colour = "#B1638B", income = false, sortOrder = 1)
    val family = Category(id = "CAT-FAMILY", name = "Family", emoji = "👨‍👩‍👦", colour = "#D364FE", income = false, sortOrder = 2)
    val subscriptions = Category(id = "CAT-SUBS", name = "Subscriptions", emoji = "🔄", colour = "#6A7CF9", income = false, sortOrder = 3)
    val transport = Category(id = "CAT-TRANSPORT", name = "Transport", emoji = "🚆", colour = "#FE724E", income = false, sortOrder = 4)
    val salary = Category(id = "CAT-SALARY", name = "Salary", emoji = "💰", colour = "#76FBB1", income = true, sortOrder = 0)
    val categories = listOf(food, rent, family, subscriptions, transport, salary)

    private fun at(daysAgo: Long, hour: Int, minute: Int) =
        TODAY.minusDays(daysAgo).atTime(LocalTime.of(hour, minute)).atZone(ZONE).toInstant()

    private fun spend(id: String, amount: String, category: Category, note: String, daysAgo: Long, hour: Int, minute: Int, income: Boolean = false) =
        Transaction(id = id, amount = BigDecimal(amount), currency = "USD", income = income, date = at(daysAgo, hour, minute), note = note, categoryId = category.id)

    val transactions = listOf(
        spend("T1", "7.32", food, "McDonald's", 0, 21, 13),
        spend("T2", "45", rent, "Rent", 0, 21, 13),
        spend("T3", "20", subscriptions, "Subscriptions", 1, 9, 0),
        spend("T4", "5.99", food, "Filet o' Fish", 1, 12, 40),
        spend("T5", "250", salary, "Freelance", 2, 10, 0, income = true),
        spend("T6", "40", family, "Dinner with family", 3, 19, 30),
        spend("T7", "12.5", transport, "Taxi", 4, 8, 15),
    )

    val budgets = listOf(
        Budget(id = Budget.OVERALL_ID, amount = BigDecimal("300"), period = BudgetPeriod.Week, start = at(6, 0, 0)),
        Budget(id = "B-FOOD", categoryId = food.id, amount = BigDecimal("320"), period = BudgetPeriod.Week, start = at(6, 0, 0)),
        Budget(id = "B-TRANSPORT", categoryId = transport.id, amount = BigDecimal("80"), period = BudgetPeriod.Week, start = at(6, 0, 0)),
    )

    /** The evening of [TODAY], after every sample transaction except upcoming ones. */
    val NOW: Instant = at(0, 22, 0)

    private fun transferLegs(id: String, amount: String, note: String, daysAgo: Long, hour: Int, minute: Int, repeat: Repeat? = null) = listOf(
        Transaction(id = "$id-OUT", amount = BigDecimal(amount), currency = "USD", income = false, date = at(daysAgo, hour, minute), note = note, transferId = id, repeat = repeat),
        Transaction(id = "$id-IN", amount = BigDecimal(amount), currency = "USD", income = true, date = at(daysAgo, hour, minute), note = note, accountId = savings.id, transferId = id, repeat = repeat),
    )

    /** Cash moved from Main to Savings this morning: both legs. */
    val transfer = transferLegs("TR1", "100", "ATM", 0, 8, 5)

    /** Seven weeks of spending and two salaries up to [TODAY], for Insights. */
    val history = transactions + listOf(
        spend("H1", "18.4", food, "Lunch", 5, 12, 30),
        spend("H2", "62", family, "Groceries", 6, 18, 0),
        spend("H3", "9.8", transport, "Bus card", 8, 8, 0),
        spend("H4", "120", rent, "Utilities", 9, 10, 0),
        spend("H5", "3000", salary, "Salary", 10, 9, 0, income = true),
        spend("H6", "24.5", food, "Dinner", 11, 20, 0),
        spend("H7", "15.2", transport, "Taxi", 13, 23, 10),
        spend("H8", "33", food, "Brunch", 15, 11, 0),
        spend("H9", "48.9", family, "Birthday gift", 17, 16, 0),
        spend("H10", "11", food, "Coffee beans", 19, 9, 30),
        spend("H11", "80", transport, "Petrol", 21, 17, 45),
        spend("H12", "27.3", food, "Takeaway", 24, 19, 0),
        spend("H13", "56", family, "Dinner out", 30, 20, 0),
        spend("H14", "19.9", food, "Lunch", 34, 12, 15),
        spend("H15", "1200", rent, "Rent", 38, 9, 0),
        spend("H16", "3000", salary, "Salary", 41, 9, 0, income = true),
        spend("H17", "22", transport, "Taxi", 45, 22, 30),
        spend("H18", "41", food, "Groceries", 49, 18, 0),
    )

    /** Repeating transactions, next due after [TODAY]: a monthly subscription and a weekly transfer. */
    val repeating = listOf(
        Transaction(
            id = "R1", amount = BigDecimal("15.49"), currency = "USD", income = false, date = at(27, 0, 0), note = "Netflix",
            categoryId = subscriptions.id, repeat = Repeat(RepeatUnit.Month, 1), fromRepeat = true,
        ),
    ) + transferLegs("TR2", "50", "", 3, 0, 0, Repeat(RepeatUnit.Week, 1))
}
