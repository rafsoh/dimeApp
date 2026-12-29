package com.rafaelsoh.dime.domain

import java.math.BigDecimal
import java.math.RoundingMode

/**
 * The number pad's typing (iOS `AmountEntry` and the pad's decimal state), in exact decimals. Settings > Number
 * Entry picks the style: by default (iOS `numberEntryType` 2, [decimalPoint]) digits go before the point until "."
 * is typed; otherwise (1) they shift in from the right, as on a till.
 */
data class AmountEntry(
    val fractionDigits: Int,
    val decimalPoint: Boolean,
    val amount: BigDecimal = BigDecimal.ZERO,
    /** Decimal-point entry only: "." is typed, and [decimals] digits after it. */
    val editingDecimal: Boolean = false,
    val decimals: Int = 0,
) {
    /** The pad stops taking digits here, as on iOS. */
    val isFull get() = amount >= MAXIMUM

    /** Nothing typed, so there's nothing to delete. */
    val isEmpty get() = amount.signum() == 0 && !editingDecimal

    /** The "." key does something: decimal-point entry, in a currency with cents. */
    val acceptsPoint get() = decimalPoint && fractionDigits > 0

    fun type(digit: Int): AmountEntry {
        val d = BigDecimal(digit)
        return when {
            isFull -> this
            !decimalPoint -> copy(amount = amount.movePointRight(1).add(d.movePointLeft(fractionDigits)).setScale(fractionDigits))
            !editingDecimal -> copy(amount = amount.movePointRight(1).add(d))
            decimals < fractionDigits -> copy(amount = amount.add(d.movePointLeft(decimals + 1)), decimals = decimals + 1)
            else -> this
        }
    }

    fun point(): AmountEntry = if (acceptsPoint) copy(editingDecimal = true) else this

    fun delete(): AmountEntry = when {
        !decimalPoint -> copy(amount = amount.movePointLeft(1).setScale(fractionDigits, RoundingMode.DOWN))
        !editingDecimal -> copy(amount = amount.movePointLeft(1).setScale(0, RoundingMode.DOWN))
        decimals == 0 -> copy(editingDecimal = false)
        else -> copy(amount = amount.setScale(decimals - 1, RoundingMode.DOWN), decimals = decimals - 1)
    }

    /** What's typed, in a currency with [digits] decimals: any it doesn't have are dropped (iOS `selectCurrency`). */
    fun inDigits(digits: Int): AmountEntry = when {
        digits == fractionDigits -> this
        !decimalPoint -> copy(fractionDigits = digits, amount = amount.setScale(digits, RoundingMode.DOWN))
        !editingDecimal || digits == 0 -> copy(fractionDigits = digits, amount = amount.setScale(0, RoundingMode.DOWN), editingDecimal = false, decimals = 0)
        else -> minOf(decimals, digits).let { copy(fractionDigits = digits, amount = amount.setScale(it, RoundingMode.DOWN), decimals = it) }
    }

    /** What the pad shows, with "." for the decimal point: "12.50" on a till, "12." halfway through "12.5". */
    val text: String
        get() = when {
            !decimalPoint -> amount.setScale(fractionDigits, RoundingMode.DOWN).toPlainString()
            editingDecimal && decimals == 0 -> amount.setScale(0, RoundingMode.DOWN).toPlainString() + "."
            editingDecimal -> amount.setScale(decimals, RoundingMode.DOWN).toPlainString()
            else -> amount.setScale(0, RoundingMode.DOWN).toPlainString()
        }

    companion object {
        val MAXIMUM = BigDecimal(100_000_000)

        /** Picks up typing from a saved amount: one with cents shows all of the currency's digits after its point. */
        fun of(amount: BigDecimal, fractionDigits: Int, decimalPoint: Boolean): AmountEntry {
            val exact = amount.setScale(fractionDigits, RoundingMode.DOWN)
            return when {
                !decimalPoint -> AmountEntry(fractionDigits, false, exact)
                exact.stripTrailingZeros().scale() > 0 -> AmountEntry(fractionDigits, true, exact, editingDecimal = true, decimals = fractionDigits)
                else -> AmountEntry(fractionDigits, true, exact.setScale(0))
            }
        }
    }
}
