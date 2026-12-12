package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.t
import java.text.Normalizer

/** iOS `AccountIcons`: SF Symbol names, stored as on iOS so backups keep them. */
object AccountIcons {
    /** Main's, and an account's that has none and whose name suggests nothing. */
    const val DEFAULT = "wallet.bifold"

    /** In the order the picker shows them: where money is kept, what it's kept for, then what it's for in life. */
    val all = listOf(
        "wallet.bifold", "creditcard", "banknote", "building.columns", "giftcard", "iphone",
        "lock", "umbrella", "chart.line.uptrend.xyaxis", "chart.pie", "archivebox", "star",
        "house", "car", "airplane", "globe", "briefcase", "building.2",
        "person.2", "person", "heart", "gift", "graduationcap", "pawprint",
    )

    /** The suggested accounts, one tap to add (iOS `AccountSuggestionsSection`). */
    val suggestions get() = listOf(t("Cash"), t("Debit Card"), t("Credit Card"), t("Savings"))

    /** An icon that suits an account's name, for accounts made without picking one. */
    fun guess(name: String): String {
        val lowered = name.lowercase()
        val suggested = listOf(t("Credit Card") to "creditcard", t("Debit Card") to "creditcard", t("Savings") to "building.columns", t("Cash") to "banknote")
        suggested.firstOrNull { lowered.contains(it.first.lowercase()) }?.let { return it.second }
        // Whole words, so "car" doesn't match "card".
        val words = lowered.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }.toSet()
        return KEYWORDS.firstOrNull { (keywords, _) -> keywords.any { if (' ' in it) lowered.contains(it) else it in words } }?.second ?: DEFAULT
    }

    private val KEYWORDS = listOf(
        listOf("gift card", "giftcard", "voucher") to "giftcard",
        listOf("card", "credit", "debit", "visa", "mastercard", "amex") to "creditcard",
        listOf("emergency", "rainy day") to "umbrella",
        listOf("invest", "investment", "investments", "broker", "brokerage", "stocks", "shares", "isa", "pension", "retirement", "401k", "crypto") to "chart.line.uptrend.xyaxis",
        listOf("savings", "saving", "bank", "checking", "chequing", "current") to "building.columns",
        listOf("cash") to "banknote",
        listOf("paypal", "venmo", "revolut", "wise", "monzo", "phone") to "iphone",
        listOf("travel", "holiday", "holidays", "vacation", "trip") to "airplane",
        listOf("home", "house", "rent", "mortgage") to "house",
        listOf("car", "auto") to "car",
        listOf("business", "work", "company") to "briefcase",
        listOf("joint", "family", "shared", "household") to "person.2",
        listOf("school", "college", "university", "tuition", "education") to "graduationcap",
        listOf("gift", "gifts") to "gift",
        listOf("pet", "pets", "dog", "cat") to "pawprint",
    )
}

/** iOS `wrappedSymbol`: its icon, or one guessed from its name. */
val Account.icon: String get() = symbol.trim().ifEmpty { AccountIcons.guess(name) }


internal fun String.sameAccountName(other: String): Boolean {
    fun String.folded() = Normalizer.normalize(trim(), Normalizer.Form.NFD).replace(Regex("\\p{M}"), "").lowercase()
    return folded() == other.folded()
}
