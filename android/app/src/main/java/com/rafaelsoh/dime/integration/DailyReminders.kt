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
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.chargesToAnnounce
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.t
import kotlinx.coroutines.flow.first
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

private const val ALARM = "com.rafaelsoh.dime.DAILY_REMINDER"
private const val DAILY_CHANNEL = "daily"
private const val CHARGES_CHANNEL = "charges"

/** When the daily check-in and charge reminders arrive: 8 AM, 8 PM or a time of the person's own. */
internal fun reminderTime(values: SettingValues): LocalTime = when (values[Keys.notificationOption]) {
    2 -> LocalTime.of(20, 0)
    3 -> LocalTime.of(values[Keys.customHour].coerceIn(0, 23), values[Keys.customMinute].coerceIn(0, 59))
    else -> LocalTime.of(8, 0)
}

/** Whether Dime may notify; always true before Android 13, which has no permission for it. */
fun canNotify(context: Context): Boolean =
    (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

/** iOS's daily check-in and upcoming charges. Android has no repeating calendar alarm, so each one sets the next. */
class DailyReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = runInBackground(context) { app ->
        val values = app.settings.all.first()
        // Set the next first, so a failure below can't end them.
        scheduleDailyReminders(app, values)
        val planned = intent.getLongExtra("planned", 0)
        val today = LocalDate.now()
        val plannedToday = planned > 0 && java.time.Instant.ofEpochMilli(planned).atZone(ZoneId.systemDefault()).toLocalDate() == today
        if (intent.action != ALARM || !plannedToday || !values[Keys.showNotifications] || !canNotify(app)) return@runInBackground
        if (values[Keys.dailyReminder]) checkIn(app)
        if (values[Keys.upcomingCharges]) {
            val lead = values[Keys.upcomingChargeLeadDays].coerceIn(0, 7)
            chargesToAnnounce(app.dao.transactions().first(), today, lead, ZoneId.systemDefault()).forEach { announce(app, it, today, lead, values[Keys.showCents]) }
        }
    }
}

/**
 * Sets the next one. [opening] says Dime is only starting, not that a setting changed: one that came due in the last
 * hour may still be on its way, since Android delivers them late to save power, and setting the next would replace it.
 */
internal fun scheduleDailyReminders(context: Context, values: SettingValues, now: ZonedDateTime = ZonedDateTime.now(), opening: Boolean = false) {
    val alarm = context.getSystemService(AlarmManager::class.java)
    val wanted = values[Keys.showNotifications] && (values[Keys.dailyReminder] || values[Keys.upcomingCharges])
    val today = now.with(reminderTime(values))
    val next = (if (today > now) today else now.plusDays(1).with(reminderTime(values))).toInstant().toEpochMilli()
    val intent = Intent(context, DailyReminderReceiver::class.java).setAction(ALARM).putExtra("planned", next)
    if (opening && wanted && isRecent(today, now) && isSet(context, 1, intent)) return
    val pending = PendingIntent.getBroadcast(context, 1, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    if (wanted) alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending) else alarm.cancel(pending)
}

/** Whether [due] was within the last hour. */
internal fun isRecent(due: ZonedDateTime, now: ZonedDateTime) = due <= now && due > now.minusHours(1)

/** Whether this alarm has been set since the phone started. */
internal fun isSet(context: Context, request: Int, intent: Intent) =
    PendingIntent.getBroadcast(context, request, intent, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE) != null

private fun checkIn(context: Context) = post(
    context, DAILY_CHANNEL, t("Daily Check-in"), DAILY_CHANNEL,
    t("Keep the streak going!"), t("Remember to input your expenses today."), launchDime(context, "newExpense"),
)

private fun announce(context: Context, transaction: Transaction, today: LocalDate, lead: Int, showCents: Boolean) {
    val name = transaction.displayTitle(null)
    val amount = Money.format(transaction.amount, transaction.currency, showCents)
    val (title, body) = when (lead) {
        0 -> t("Due today: %@", name) to t("%@ will be added to your log today.", amount)
        1 -> t("Due tomorrow: %@", name) to t("%@ will be added to your log tomorrow.", amount)
        else -> t("Due in %lld days: %@", lead, name) to
            t("%@ will be added to your log on %@.", amount, today.plusDays(lead.toLong()).format(DateTimeFormatter.ofPattern("EEE d MMM")))
    }
    post(context, CHARGES_CHANNEL, t("Upcoming Charges"), transaction.id, title, body, launchDime(context, "log", "id", transaction.id))
}

private fun post(context: Context, channel: String, channelName: String, tag: String, title: String, text: String, open: PendingIntent) {
    val manager = context.getSystemService(NotificationManager::class.java)
    manager.createNotificationChannel(NotificationChannel(channel, channelName, NotificationManager.IMPORTANCE_DEFAULT))
    manager.notify(tag, 0, Notification.Builder(context, channel)
        .setSmallIcon(R.drawable.ic_goal)
        .setContentTitle(title)
        .setContentText(text)
        .setStyle(Notification.BigTextStyle().bigText(text))
        .setVisibility(Notification.VISIBILITY_PRIVATE)
        .setContentIntent(open)
        .setAutoCancel(true)
        .build())
}
