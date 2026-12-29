package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import java.time.Instant

// iOS Accounts.swift: the currency an account's balance is kept in, and balance adjustments.

/** The account's currency; [mainCurrency] for one without its own, which Main never has. */
fun Account.currency(mainCurrency: String): String =
    currencyCode?.trim()?.uppercase()?.takeIf { it.isNotEmpty() && !isMain } ?: mainCurrency.uppercase()

/** Converts into this account's currency, with [converter]'s rates (iOS `ledgerConverter`). */
fun Account.ledgerConverter(converter: CurrencyConverter): CurrencyConverter = converter.converting(currency(converter.mainCurrency))

/**
 * This account's balance in the converter's currency: added up in its own currency at each entry's rate, then
 * converted at the latest one (iOS `heldTotal`). [transactions] can hold other accounts' too.
 */
fun Account.heldBalance(transactions: Iterable<Transaction>, converter: CurrencyConverter, now: Instant): MoneyTotal {
    val own = ledgerBalance(transactions, ledgerConverter(converter), now)
    return converter.held(own, currency(converter.mainCurrency), now)
}

/**
 * A balance adjustment: the difference between a balance and the real one, logged with its own id as its transfer id,
 * as iOS stores it. So everything that leaves transfers out leaves it out too, and only balances count it.
 */
val Transaction.isBalanceAdjustment get() = transferId != null && transferId == id

/** Money moved between two accounts: a transfer that isn't a balance adjustment. */
val Transaction.isTransferBetweenAccounts get() = isTransfer && !isBalanceAdjustment

/** Main and everyday accounts can have their balance adjusted. Goals and debts keep their own starting amounts. */
val Account.adjustsBalance get() = kind == AccountKind.Everyday
