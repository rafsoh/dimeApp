package com.rafaelsoh.dime.ui.settings

import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.activity.compose.LocalActivity
import android.Manifest
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.text.format.DateFormat
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.integration.canNotify
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.GracePeriods
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.ClockDialog
import java.time.LocalTime
import java.time.format.DateTimeFormatter

/**
 * Asks to send notifications, then says whether Dime may, and if not, whether that's `blocked`: Android didn't ask, and
 * only its settings can allow them. Before Android 13 there's nothing to ask.
 */
@Composable
internal fun rememberNotificationRequest(onAnswer: (allowed: Boolean, blocked: Boolean) -> Unit): () -> Unit {
    val context = LocalContext.current
    val activity = LocalActivity.current
    // Android says this only between a first refusal and a second, so it's true before or after any time it asked.
    fun refusedOnce() = Build.VERSION.SDK_INT >= 33 && activity?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS) == true
    var before by remember { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val allowed = canNotify(context)
        onAnswer(allowed, !allowed && (granted || !before && !refusedOnce()))
    }
    return {
        val allowed = canNotify(context)
        if (allowed || Build.VERSION.SDK_INT < 33) onAnswer(allowed, !allowed) else {
            before = refusedOnce()
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

/** iOS `SettingsNotificationsView`. */
@Composable
internal fun NotificationsPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val context = LocalContext.current
    val values = state.values
    // Off here too when they're off in Android's settings, looked at again on the way back from there.
    var allowed by remember { mutableStateOf(canNotify(context)) }
    LifecycleResumeEffect(Unit) {
        allowed = canNotify(context)
        onPauseOrDispose {}
    }
    val shown = values[Keys.showNotifications] && allowed
    val request = rememberNotificationRequest { granted, blocked ->
        allowed = granted
        if (granted) actions.set(Keys.showNotifications, true)
        else if (blocked) runCatching { context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)) }
    }
    SettingsPage(t("Notifications"), back) {
        Section { ToggleRow(t("Enable Notifications"), shown, { on -> if (on) request() else actions.set(Keys.showNotifications, false) }) }
        if (!shown) return@SettingsPage

        val daily = values[Keys.dailyReminder]
        val upcoming = values[Keys.upcomingCharges]
        SectionHeader(t("Reminders"), Modifier.padding(top = SectionSpacing))
        Section { ReminderToggles(daily, { actions.set(Keys.dailyReminder, it) }, upcoming, { actions.set(Keys.upcomingCharges, it) }) }

        if (daily || upcoming) {
            SectionHeader(t("Time"), Modifier.padding(top = SectionSpacing))
            Section {
                ReminderTimeRows(values[Keys.notificationOption], { actions.set(Keys.notificationOption, it) }, LocalTime.of(values[Keys.customHour], values[Keys.customMinute])) {
                    actions.set(Keys.customHour, it.hour)
                    actions.set(Keys.customMinute, it.minute)
                }
            }
            SectionFooter(
                t(
                    when {
                        daily && upcoming -> "Check-ins and charge reminders both arrive at this time."
                        daily -> "Your check-in arrives at this time every day."
                        else -> "Charge reminders arrive at this time."
                    },
                ),
            )
        }
        if (upcoming) {
            SectionHeader(t("Upcoming Charges"), Modifier.padding(top = SectionSpacing))
            Section {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight)) {
                    Text(t("Remind Me"), style = appFont(17), color = Dime.colors.primaryText, modifier = Modifier.weight(1f))
                    LeadDaysStepper(values[Keys.upcomingChargeLeadDays]) { actions.set(Keys.upcomingChargeLeadDays, it) }
                }
            }
        }
    }
}

@Composable
internal fun ReminderToggles(daily: Boolean, onDaily: (Boolean) -> Unit, upcoming: Boolean, onUpcoming: (Boolean) -> Unit) {
    SubtitledToggle(t("Daily Check-in"), t("A nudge to log the day's spending"), daily, onDaily, divider = true)
    SubtitledToggle(t("Upcoming Charges"), t("A heads-up before a recurring expense is logged"), upcoming, onUpcoming, divider = false)
}

/** iOS `NotificationToggleRow`. */
@Composable
private fun SubtitledToggle(title: String, subtitle: String, checked: Boolean, onChange: (Boolean) -> Unit, divider: Boolean) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).divider(divider).toggleable(checked, role = Role.Switch, onValueChange = onChange).padding(vertical = 10.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f)) {
            Text(title, style = appFont(17), color = Dime.colors.primaryText)
            Text(subtitle, style = appFont(13, FontWeight.Medium), color = Dime.colors.subtitleText)
        }
        Toggle(checked)
    }
}

/** iOS `NotificationTimeRows`: the morning, the evening or a time of the person's own. */
@Composable
internal fun ReminderTimeRows(option: Int, onOption: (Int) -> Unit, custom: LocalTime, onCustom: (LocalTime) -> Unit) {
    var picking by remember { mutableStateOf(false) }
    val is24Hour = DateFormat.is24HourFormat(LocalContext.current)
    OptionRow(t("Every morning (8:00 AM)"), option == 1, { onOption(1) }, divider = true)
    OptionRow(t("Every evening (8:00 PM)"), option == 2, { onOption(2) }, divider = true)
    OptionRow(t("Custom Time"), option == 3, { onOption(3); picking = true }, divider = false, trailing = {
        if (option == 3) Text(
            custom.format(DateTimeFormatter.ofPattern(if (is24Hour) "H:mm" else "h:mm a")),
            style = appFont(17),
            color = Dime.colors.subtitleText,
        )
    })
    if (picking) ClockDialog(custom, is24Hour) { onCustom(it); picking = false }
}

@Composable
private fun LeadDaysStepper(days: Int, onChange: (Int) -> Unit) {
    val colors = Dime.colors
    @Composable
    fun Step(icon: Int, label: String, to: Int) {
        val enabled = to in 0..7
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(40.dp).clip(CircleShape).clickable(enabled = enabled, role = Role.Button) { onChange(to) }
                .semantics { contentDescription = label }.alpha(if (enabled) 1f else 0.3f),
        ) { Icon(painterResource(icon), null, tint = colors.primaryText, modifier = Modifier.size(12.dp)) }
    }
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.background(colors.secondaryBackground, CircleShape)) {
        Step(R.drawable.ic_sf_minus, t("Fewer days"), days - 1)
        Text(
            when (days) { 0 -> t("On the day"); 1 -> t("1 day before"); else -> t("%lld days before", days) },
            style = appFont(15, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1, textAlign = TextAlign.Center, modifier = Modifier.widthIn(min = 96.dp),
        )
        Step(R.drawable.ic_sf_plus, t("More days"), days + 1)
    }
}

/** iOS `SettingsAuthenticationView`, without its widgets section: Android has no lock screen widgets to hide amounts in. */
@Composable
internal fun AppLockPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val enabled = state.values[Keys.appLockEnabled]
    SettingsPage(t("Authentication"), back) {
        // Shows the saved state: it only changes once the person has unlocked.
        Section { ToggleRow(t("Enable App Lock"), enabled, actions::setAppLock) }
        if (!enabled) return@SettingsPage
        SectionHeader(t("Grace Period"), Modifier.padding(top = SectionSpacing))
        Section {
            GracePeriods.forEachIndexed { index, (seconds, title) ->
                OptionRow(t(title), state.values[Keys.appLockGracePeriod] == seconds, { actions.set(Keys.appLockGracePeriod, seconds) }, divider = index < GracePeriods.lastIndex)
            }
        }
        SectionFooter(t("How long you can switch back to Dime after authenticating without unlocking again."))
    }
}
