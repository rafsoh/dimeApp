package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.t

/** Part of a budget's sentence: the words before a token, the [token], and any punctuation right after it. */
data class SentencePart(val lead: String, val token: String?, val tail: String = "")

/**
 * The budget editor's sentence, with its tokens in the order this language uses (iOS `sentencePattern`). It says which
 * accounts count once there's one besides Main, and when the budget starts unless it's daily.
 */
fun budgetSentence(period: BudgetPeriod, showsAccounts: Boolean): List<SentencePart> = sentenceParts(
    when {
        showsAccounts && period != BudgetPeriod.Day -> t("Spend at most {amount} on {category} from {accounts} every {period} starting {start} with {rollover}.")
        showsAccounts -> t("Spend at most {amount} on {category} from {accounts} every {period} with {rollover}.")
        period != BudgetPeriod.Day -> t("Spend at most {amount} on {category} every {period} starting {start} with {rollover}.")
        else -> t("Spend at most {amount} on {category} every {period} with {rollover}.")
    },
)

/** Splits "Spend at most {amount} on {category}." around its tokens. */
internal fun sentenceParts(pattern: String): List<SentencePart> {
    val parts = mutableListOf<SentencePart>()
    var at = 0
    for (match in Regex("\\{(\\w+)\\}").findAll(pattern)) {
        val between = pattern.substring(at, match.range.first)
        // Punctuation belongs to the token before it, without a space.
        val tail = between.takeWhile { !it.isLetterOrDigit() && !it.isWhitespace() }
        if (tail.isNotEmpty() && parts.isNotEmpty()) parts[parts.lastIndex] = parts.last().copy(tail = tail)
        parts += SentencePart((if (parts.isEmpty()) between else between.drop(tail.length)).trim(), match.groupValues[1])
        at = match.range.last + 1
    }
    val rest = pattern.substring(at)
    val tail = rest.takeWhile { !it.isLetterOrDigit() && !it.isWhitespace() }
    if (tail.isNotEmpty() && parts.isNotEmpty()) parts[parts.lastIndex] = parts.last().copy(tail = tail)
    val words = (if (parts.isEmpty()) rest else rest.drop(tail.length)).trim()
    if (words.isNotEmpty()) parts += SentencePart(words, null)
    return parts
}

/** "all accounts", "Card", "Card + Cash" or "3 accounts" (iOS `accountsText`). [names] are the picked ones; null means all. */
fun accountsText(names: List<String>?): String = when (names?.size) {
    null, 0 -> t("all accounts")
    1 -> names[0]
    2 -> names[0] + " + " + names[1]
    else -> t("%lld accounts", names.size)
}
