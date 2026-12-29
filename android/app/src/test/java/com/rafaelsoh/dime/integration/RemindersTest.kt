package com.rafaelsoh.dime.integration

import android.Manifest
import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime

/** Reminders from the alarm to the notification, through the app's own receivers. */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class RemindersTest {
    private val app = ApplicationProvider.getApplicationContext<Application>() as DimeApplication
    private val zone = ZoneId.systemDefault()
    private val alarms = shadowOf(app.getSystemService(AlarmManager::class.java))
    private val shade = shadowOf(app.getSystemService(NotificationManager::class.java))
    private val today = LocalDate.now()

    @Before fun allow() = shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun values(option: Int = 2) = runBlocking {
        app.settings.set(Keys.showNotifications, true)
        app.settings.set(Keys.dailyReminder, true)
        app.settings.set(Keys.upcomingCharges, true)
        app.settings.set(Keys.notificationOption, option)
        app.settings.all.first()
    }

    private fun at(time: String) = today.atTime(LocalTime.parse(time)).atZone(zone)

    private fun alarm(request: Int) = alarms.scheduledAlarms.singleOrNull { shadowOf(it.operation).requestCode == request }
    private fun due(request: Int): ZonedDateTime? = alarm(request)?.let { Instant.ofEpochMilli(it.triggerAtMs).atZone(zone) }

    /** Delivers a reminder planned for now, and waits for what it posts. */
    private fun deliver(receiver: Class<*>, action: String, expected: Int): Map<String, Notification> {
        app.sendBroadcast(Intent(app, receiver).setAction(action).putExtra("planned", System.currentTimeMillis()))
        repeat(100) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            if (shade.size() >= expected) return@repeat
            Thread.sleep(50)
        }
        return shade.allNotifications.associateBy { it.extras.getString(Notification.EXTRA_TITLE).orEmpty() }
    }

    @Test fun setsTheNextDailyReminder() {
        val values = values()
        scheduleDailyReminders(app, values, at("19:00"))
        assertEquals(at("20:00"), due(1))
        scheduleDailyReminders(app, values, at("20:00"))
        assertEquals(at("20:00").plusDays(1), due(1))
        runBlocking { app.settings.set(Keys.showNotifications, false) }
        scheduleDailyReminders(app, runBlocking { app.settings.all.first() }, at("19:00"))
        assertNull(due(1))
    }

    @Test fun openingDimeKeepsOneThatsOnItsWay() {
        val values = values()
        scheduleDailyReminders(app, values, at("19:00"))
        scheduleDailyReminders(app, values, at("20:03"), opening = true)
        assertEquals(at("20:00"), due(1))
        // Long after, it isn't coming any more.
        scheduleDailyReminders(app, values, at("21:30"), opening = true)
        assertEquals(at("20:00").plusDays(1), due(1))
    }

    @Test fun sendsTheCheckInAndTheCharge() {
        values()
        runBlocking {
            app.settings.set(Keys.upcomingChargeLeadDays, 1)
            app.dao.save(Transaction(
                amount = BigDecimal("15"), currency = "USD", income = false, note = "Netflix", repeat = Repeat(RepeatUnit.Day, 1), date = Instant.now(),
            ))
        }
        val sent = deliver(DailyReminderReceiver::class.java, "com.rafaelsoh.dime.DAILY_REMINDER", 2)
        assertEquals(setOf("Keep the streak going!", "Due tomorrow: Netflix"), sent.keys)
        assertTrue(sent.values.all { it.contentIntent != null })
        assertTrue(due(1)!! > ZonedDateTime.now())
    }

    private val goal = Account(name = "Japan", kind = AccountKind.Goal, targetAmount = BigDecimal("500"))

    @Test fun sendsTheGoalReminder() {
        // Reminders are for days every month has.
        assumeTrue(today.dayOfMonth <= 28)
        runBlocking {
            app.dao.save(goal)
            app.settings.set(Keys.savingsReminderDays, "${goal.id}:${today.dayOfMonth}")
        }
        assertEquals(setOf("Put money towards Japan"), deliver(SavingsReminderReceiver::class.java, "com.rafaelsoh.dime.SAVINGS_REMINDER", 1).keys)
    }

    @Test fun openingDimeKeepsAGoalReminderThatsOnItsWay() {
        val nine = ZonedDateTime.of(2027, 1, 5, 9, 0, 0, 0, zone)
        fun schedule(now: ZonedDateTime, opening: Boolean) = scheduleSavingsReminders(app, listOf(goal), mapOf(goal.id to 5), now, opening)
        schedule(nine.minusHours(1), opening = false)
        schedule(nine.plusMinutes(3), opening = true)
        assertEquals(nine, due(0))
        schedule(nine.plusHours(2), opening = true)
        assertEquals(nine.plusMonths(1), due(0))
    }
}
