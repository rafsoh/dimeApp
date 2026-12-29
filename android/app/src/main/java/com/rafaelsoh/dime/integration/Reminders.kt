package com.rafaelsoh.dime.integration

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.savingsReminderDays
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.SavingsProgress
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.t
import kotlinx.coroutines.flow.first
import java.time.Instant
import java.math.BigDecimal
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime

private const val CHANNEL = "savings"
private const val ALARM = "com.rafaelsoh.dime.SAVINGS_REMINDER"

class SavingsReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = runInBackground(context) { app ->
        val accounts = app.dao.accounts().first()
        val days = savingsReminderDays(app.settings.flow(Keys.savingsReminderDays).first())
        // Set the next first, so a failure below can't end them.
        scheduleSavingsReminders(app, accounts, days)
        val planned = intent.getLongExtra("planned", 0)
        if (intent.action == ALARM && planned > 0) {
            val due = Instant.ofEpochMilli(planned).atZone(ZoneId.systemDefault()).toLocalDate()
            if (due == ZonedDateTime.now().toLocalDate()) {
                val now = Instant.now()
                val zone = ZoneId.systemDefault()
                val currency = CurrencyConverter(app.settings.flow(Keys.currency).first(), app.exchangeRates)
                val transactions = app.dao.transactions().first().groupBy { it.accountId }
                accounts.filter { it.kind != AccountKind.Everyday && days[it.id] == due.dayOfMonth }
                    .map { savingsProgress(it, transactions[it.id].orEmpty(), currency, now, zone) }
                    .filterNot { it.done }.forEach { notify(app, it, it.currency) }
            }
        }
    }
}

internal fun scheduleSavingsReminders(context: Context, accounts: List<Account>, days: Map<String, Int>, now: ZonedDateTime = ZonedDateTime.now(), opening: Boolean = false) {
    val thisMonths = accounts.filter { it.kind != AccountKind.Everyday }.mapNotNull { days[it.id] }.map { now.withDayOfMonth(it).with(LocalTime.of(9, 0)) }
    val next = thisMonths
        .minOfOrNull { thisMonth ->
            (if (thisMonth > now) thisMonth else thisMonth.plusMonths(1)).toInstant().toEpochMilli()
        }
    val alarm = context.getSystemService(AlarmManager::class.java)
    val intent = Intent(context, SavingsReminderReceiver::class.java).setAction(ALARM).putExtra("planned", next ?: 0)
    // See scheduleDailyReminders.
    if (opening && thisMonths.any { isRecent(it, now) } && isSet(context, 0, intent)) return
    val pending = PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    if (next == null) alarm.cancel(pending) else alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
}

private fun notify(context: Context, progress: SavingsProgress, currency: String) {
    val account = progress.account
    if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
    val manager = context.getSystemService(NotificationManager::class.java)
    manager.createNotificationChannel(NotificationChannel(CHANNEL, t("Goals & Debts"), NotificationManager.IMPORTANCE_DEFAULT))
    val route = if (account.kind == AccountKind.Debt) "debts" else "goals"
    fun money(amount: BigDecimal) = Money.format(amount, currency)
    val label = if (account.kind == AccountKind.Debt) t("%@ payment", account.name)
        else t("Put money towards %@", account.name)
    val description = when {
        account.kind == AccountKind.Debt && account.paymentAmount.signum() > 0 ->
            t("%@ is due. Log it in Dime once it's paid.", money(account.paymentAmount))
        account.kind == AccountKind.Debt -> t("Log a payment in Dime once you've made one.")
        account.repeatsMonthly -> t("%@ this month keeps it on track.", money(account.targetAmount))
        progress.perMonth != null -> t("About %@ this month keeps it on track.", money(progress.perMonth))
        else -> t("%@ to go.", money(progress.remaining))
    }
    manager.notify(account.id, 0, Notification.Builder(context, CHANNEL)
        .setSmallIcon(R.drawable.ic_goal)
        .setContentTitle(label)
        .setContentText(description)
        .setVisibility(Notification.VISIBILITY_PRIVATE)
        .setContentIntent(launchDime(context, route, "id", account.id))
        .setAutoCancel(true)
        .build())
}
