package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

data class SavingsText(val amount: String, val status: String, val detail: String = "")

/** How a goal or debt reads (iOS `SavingsSummary`), in its own currency. */
fun SavingsProgress.text(showCents: Boolean, now: Instant, zone: ZoneId): SavingsText {
    val formatter = BudgetMoney(currency, showCents)
    val money = formatter::money
    val whole = formatter::whole
    val display = money(amount.max(BigDecimal.ZERO))
    val target = whole(account.targetAmount)
    if (account.kind == AccountKind.Debt) {
        val borrowed = account.targetAmount.max(amount)
        val payoff = projection?.takeIf { !reached }
        return when {
            reached -> SavingsText(display, t("Paid off"), t("Nothing left to pay."))
            payoff != null -> {
                val date = payoff.payoffDate(now.atZone(zone).toLocalDate()).format(DateTimeFormatter.ofPattern("MMM yyyy"))
                val payment = whole(account.paymentAmount)
                val detail = if (payoff.interest >= BigDecimal.ONE) {
                    t("Paying %@ a month, it's paid off by %@, with about %@ in interest.", payment, date, formatter.approx(payoff.interest))
                } else t("Paying %@ a month, it's paid off by %@.", payment, date)
                SavingsText(display, t("left till %@", date), detail)
            }
            account.paymentAmount.signum() > 0 && balance.report.isComplete -> SavingsText(
                display, t("left · not going down"),
                t("%@ a month doesn't cover the interest, so this debt won't go down.", whole(account.paymentAmount)),
            )
            account.targetAmount.signum() > 0 -> SavingsText(
                display, t("of %@ left", whole(borrowed)), t("%@ paid off of %@.", whole(borrowed - amount), whole(borrowed)),
            )
            else -> SavingsText(display, t("left"))
        }
    }

    if (account.repeatsMonthly) {
        val saved = whole(balance.value)
        return SavingsText(
            display, t("of %@/mo saved", target),
            if (reached) t("This month's %@ is put aside. %@ saved in all.", target, saved)
            else t("%@ to go this month. %@ saved in all.", money(remaining), saved),
        )
    }
    if (account.targetAmount.signum() == 0) return SavingsText(display, t("saved"))
    val deadline = account.targetDate?.atZone(zone)?.toLocalDate()?.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
    return SavingsText(display, t("of %@ saved", target), when {
        reached -> t("You've saved all %@.", target)
        deadline != null && overdue -> t("%@ to go. It was due %@.", money(remaining), deadline)
        deadline != null && perMonth != null -> t("Put aside about %@ a month to reach it by %@.", formatter.approx(perMonth), deadline)
        else -> t("%@ to go.", money(remaining))
    })
}
