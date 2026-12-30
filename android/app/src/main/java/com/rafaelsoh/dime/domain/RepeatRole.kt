package com.rafaelsoh.dime.domain

import android.text.format.DateFormat
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.t
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// What changing or deleting one payment of a repeat does to the others (iOS `RepeatRole` and `RepeatNote`).

/** Where a transaction stands in a repeat. */
sealed interface RepeatRole {
    /** Never repeated. */
    data object None : RepeatRole

    /** Logged by a repeat that has moved on, ended or been stopped. [next] is its next payment, when there is one. */
    data class Past(val next: LocalDate?) : RepeatRole

    /** Carries the repeat, with payments after it. */
    data object Repeating : RepeatRole

    /** The last payment of one that ends. */
    data object Last : RepeatRole
}

/** What a person picked before deleting one. */
enum class DeleteAction { Delete, KeepRepeat, StopRepeat }

/** Whether it can change apart from the payments after it. A repeating transfer changes as a whole. */
val Transaction.canSplitRepeat get() = repeat != null && !isTransfer

/** A row of Upcoming whose payment before was logged already: the row stands for the one after it. */
fun Transaction.isNextPayment(now: Instant) = repeat != null && date <= now

/** [upcoming] for a row of Upcoming, which stands for the payment after this one. [repeating] is everything that repeats. */
fun Transaction.repeatRole(repeating: List<Transaction>, now: Instant, zone: ZoneId, upcoming: Boolean = false): RepeatRole {
    val day = date.atZone(zone).toLocalDate()
    val repeat = repeat ?: return if (fromRepeat) RepeatRole.Past(nextOfSameRepeat(day, repeating, now, zone)) else RepeatRole.None
    val later = Recurrence.after(day, repeat).drop(if (upcoming && isNextPayment(now)) 1 else 0).firstOrNull()
    return if (later == null) RepeatRole.Last else RepeatRole.Repeating
}

/**
 * The next payment of the repeat that logged this one. Payments aren't tied to each other, so it's found by the name,
 * account and dates; one that was renamed since isn't, and then nothing is said about it.
 */
private fun Transaction.nextOfSameRepeat(day: LocalDate, repeating: List<Transaction>, now: Instant, zone: ZoneId): LocalDate? {
    for (later in repeating) {
        val repeat = later.repeat ?: continue
        val laterDay = later.date.atZone(zone).toLocalDate()
        val same = later.id != id && later.income == income && later.accountId == accountId && later.isTransfer == isTransfer &&
            later.note == note && (note.isNotBlank() || later.amount.compareTo(amount) == 0)
        if (!same || laterDay <= day) continue
        val anchor = if (repeat.monthDay != null) repeat.copy(until = null) else repeat.copy(until = null, monthDay = laterDay.dayOfMonth)
        if (Recurrence.after(day, anchor).takeWhile { it <= laterDay }.lastOrNull() != laterDay) continue
        return if (later.date > now) laterDay else Recurrence.next(laterDay, repeat)
    }
    return null
}

/** Payments still to come, or null when it goes on without an end. */
fun Transaction.paymentsLeft(now: Instant, zone: ZoneId): Int? {
    val repeat = repeat?.takeIf { it.until != null } ?: return null
    return Recurrence.after(date.atZone(zone).toLocalDate(), repeat).count() + if (date > now) 1 else 0
}

object RepeatNote {
    val laterPaymentsChange get() = t("This payment and later ones change. Past payments stay as they are.")
    val laterPaymentsStop get() = t("Later payments stop. Past payments stay as they are.")
    val asks get() = t("It repeats. Past payments stay as they are.")
    val repeatsStop get() = t("Transactions that repeat will stop.")
    val repeatsContinue get() = t("Transactions that repeat will keep going.")

    fun day(day: LocalDate): String {
        val locale = Locale.getDefault()
        return DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "dMMMyyyy"), locale).format(day)
    }

    private fun stillRepeats(next: LocalDate) = t("It still repeats, next on %@.", day(next))

    /** Shown while editing. Null when there's nothing to say, or when saving asks which payments to change. */
    fun editing(role: RepeatRole, repeats: Boolean, asksOnSave: Boolean): String? = when (role) {
        RepeatRole.None -> null
        // Turning a repeat on here starts a second one beside the first.
        is RepeatRole.Past -> if (repeats) role.next?.let(::stillRepeats) else
            listOfNotNull(t("Only this payment changes."), role.next?.let(::stillRepeats)).joinToString(" ")
        RepeatRole.Last -> if (repeats) laterPaymentsChange else t("Only this payment changes.")
        RepeatRole.Repeating -> if (!repeats) laterPaymentsStop else if (asksOnSave) null else laterPaymentsChange
    }

    /** Before deleting one. */
    fun deleting(role: RepeatRole, transfer: Boolean): String {
        if (role == RepeatRole.Repeating && !transfer) return asks
        if (role == RepeatRole.None && !transfer) return t("This action cannot be undone.")
        val whatGoes = if (transfer) t("Both of its accounts lose it. This action cannot be undone.") else t("Only this payment is deleted.")
        val rest = when (role) {
            RepeatRole.Repeating -> laterPaymentsStop
            is RepeatRole.Past -> role.next?.let(::stillRepeats)
            else -> null
        }
        return listOfNotNull(whatGoes, rest).joinToString(" ")
    }
}
