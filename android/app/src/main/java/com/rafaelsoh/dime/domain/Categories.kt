package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.t

// Making, naming and ordering categories, as iOS's CategoryView and DataController.categoryCheck do.

/** iOS `Color.nextExpenseColour`: the first colour not in [used]; once all are, they repeat from the start. */
fun nextCategoryColour(used: Collection<String>): String =
    CategoryColours.firstOrNull { it !in used } ?: CategoryColours[used.size % CategoryColours.size]

/** iOS `CategoryError`: why a category can't be saved. */
enum class CategoryProblem { Incomplete, MissingEmoji, MissingName, Duplicate, DuplicateEmoji, DuplicateName }

/**
 * iOS `categoryCheck`: what stops a category named [name] with [emoji] from joining [others], the categories of its
 * kind (without itself, when it's being edited); null when nothing does. Unlike iOS, which compares the name as
 * typed, the name is compared as it would be saved, so "food" is a duplicate of "Food".
 */
fun categoryProblem(name: String, emoji: String, others: List<Category>): CategoryProblem? {
    val named = categoryName(name)
    val sameEmoji = others.any { it.emoji == emoji }
    val sameName = others.any { it.name == named }
    return when {
        named.isEmpty() && emoji.isEmpty() -> CategoryProblem.Incomplete
        named.isEmpty() -> CategoryProblem.MissingName
        emoji.isEmpty() -> CategoryProblem.MissingEmoji
        sameEmoji && sameName -> CategoryProblem.Duplicate
        sameEmoji -> CategoryProblem.DuplicateEmoji
        sameName -> CategoryProblem.DuplicateName
        else -> null
    }
}

/**
 * A name as iOS saves it (`trimmingCharacters(in: .whitespaces).capitalized`): trimmed, each word capitalised and
 * the rest lower case. Words start after anything but a letter, a digit or an apostrophe, so "part-time" becomes
 * "Part-Time" and "mcdonald's" "Mcdonald's".
 */
fun categoryName(input: String): String {
    var startsWord = true
    return buildString {
        input.trim().forEach { char ->
            append(if (startsWord) char.titlecaseChar() else char.lowercaseChar())
            startsWord = !char.isLetterOrDigit() && char != '\'' && char != '’'
        }
    }
}

/** A new category named [name], after the [existing] ones of its kind. Income categories take no colour. */
fun newCategory(name: String, emoji: String, colour: String, income: Boolean, existing: List<Category>) = Category(
    name = name,
    emoji = emoji,
    colour = if (income) INCOME_CATEGORY_COLOUR else colour,
    income = income,
    sortOrder = (existing.filter { it.income == income }.maxOfOrNull { it.sortOrder } ?: -1) + 1,
)

/**
 * iOS keeps only the newest emoji typed into the emoji field (`onlyEmoji().suffix(1)`): the last character of
 * [text] that is an emoji, or "" when none is.
 */
fun lastEmoji(text: String): String = Regex("\\X").findAll(text).map { it.value }.lastOrNull(::isEmoji) ?: ""

/**
 * iOS `Character.isEmoji`: its first scalar is an emoji, and either past U+238C (where symbols that are only text
 * end) or followed by more (a variation selector or keycap, as in "1️⃣"). Android before 15 has no emoji property,
 * so a symbol (Unicode category So) stands in for it past U+238C.
 */
private fun isEmoji(character: String): Boolean {
    val first = character.codePointAt(0)
    return if (first > 0x238C) Character.getType(first) == Character.OTHER_SYMBOL.toInt()
    else character.length > 1 && (character.contains('️') || character.contains('⃣'))
}

/** iOS `SuggestedCategory`: a category offered to add in one tap. Names are iOS keys, translated with [t]. */
data class SuggestedCategory(val name: String, val emoji: String) {
    companion object {
        val expenses = listOf(
            SuggestedCategory("Food", "🍔"),
            SuggestedCategory("Transport", "🚆"),
            SuggestedCategory("Rent", "🏠"),
            SuggestedCategory("Subscriptions", "🔄"),
            SuggestedCategory("Groceries", "🛒"),
            SuggestedCategory("Family", "👨‍👩‍👦"),
            SuggestedCategory("Utilities", "💡"),
            SuggestedCategory("Fashion", "👔"),
            SuggestedCategory("Healthcare", "🚑"),
            SuggestedCategory("Pets", "🐕"),
            SuggestedCategory("Sneakers", "👟"),
            SuggestedCategory("Gifts", "🎁"),
        )
        val incomes = listOf(
            SuggestedCategory("Paycheck", "💰"),
            SuggestedCategory("Allowance", "🤑"),
            SuggestedCategory("Part-Time", "💼"),
            SuggestedCategory("Investments", "💹"),
            SuggestedCategory("Gifts", "🧧"),
            SuggestedCategory("Tips", "🪙"),
        )
    }
}

/** The suggestions of a kind still to offer: those whose name and emoji no category of [kind] has. */
fun suggestions(income: Boolean, kind: List<Category>): List<SuggestedCategory> =
    (if (income) SuggestedCategory.incomes else SuggestedCategory.expenses).filter { suggestion ->
        kind.none { it.name == t(suggestion.name) || it.emoji == suggestion.emoji }
    }

/** The category a suggestion makes, under its translated name and, for an expense, in the next free colour. */
fun SuggestedCategory.toCategory(income: Boolean, existing: List<Category>): Category {
    val kind = existing.filter { it.income == income }
    return newCategory(t(name), emoji, nextCategoryColour(kind.map { it.colour }), income, existing)
}

/** [list] with the item at [from] moved to [to], the index it ends up at. */
fun <T> List<T>.moved(from: Int, to: Int): List<T> = toMutableList().apply { add(to, removeAt(from)) }
