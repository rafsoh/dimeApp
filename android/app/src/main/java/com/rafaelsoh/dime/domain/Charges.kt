package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Transaction
import java.time.LocalDate
import java.time.ZoneId

/**
 * The recurring expenses that will be logged [leadDays] after [today], to announce today (iOS
 * `NotificationScheduler`). Repeating transfers, such as saving towards a goal, aren't charges.
 */
fun chargesToAnnounce(transactions: List<Transaction>, today: LocalDate, leadDays: Int, zone: ZoneId): List<Transaction> {
    val day = today.plusDays(leadDays.toLong())
    return transactions.filter { transaction ->
        val repeat = transaction.repeat ?: return@filter false
        if (transaction.income || transaction.isTransfer) return@filter false
        val logged = transaction.date.atZone(zone).toLocalDate()
        // One still to come is a charge itself; one already logged comes round again after its date.
        val dates = if (logged.isAfter(today)) sequenceOf(logged) + Recurrence.after(logged, repeat) else Recurrence.after(logged, repeat)
        dates.firstOrNull { !it.isBefore(day) } == day
    }.distinctBy { it.id }
}
