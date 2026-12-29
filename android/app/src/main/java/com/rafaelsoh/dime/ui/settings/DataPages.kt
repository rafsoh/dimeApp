package com.rafaelsoh.dime.ui.settings

import android.icu.text.DateIntervalFormat
import android.icu.util.DateInterval
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.backup.BackupSummary
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.ExportCatalog
import com.rafaelsoh.dime.domain.ExportPeriod
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.labelHighlight
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale

/** iOS `.formatted(date: .abbreviated, time: .shortened)`. */
internal fun dateTimeText(instant: Instant, zone: ZoneId): String =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withLocale(Locale.getDefault()).format(instant.atZone(zone))

/**
 * iOS `SettingsBackupsView`, and, as Android's own way to move data between phones, a backup saved to or restored
 * from a file.
 */
@Composable
internal fun BackupsPage(state: SettingsState, actions: SettingsActions, back: () -> Unit) {
    val idle = !state.working
    SettingsPage(t("Backups"), back) {
        Section { ButtonRow(t("Back Up Now"), actions::backUpNow, enabled = idle) { if (state.working) Spinner() } }
        SectionFooter(t("Dime backs up your data on this device once a day and keeps the last 14 backups. Restoring adds back anything that's missing and can't be undone. Backups are deleted if you delete Dime."))

        Section(Modifier.padding(top = SectionSpacing)) {
            ButtonRow(t("Export Backup"), actions::exportBackup, enabled = idle, divider = true)
            ButtonRow(t("Import Backup"), actions::importBackup, enabled = idle)
        }

        val folder = state.values[Keys.backupFolder]
        val folderFailed = state.values[Keys.backupFolderFailed]
        Section(Modifier.padding(top = SectionSpacing)) {
            if (folder.isEmpty()) ButtonRow("Choose Backup Folder", actions::chooseBackupFolder, enabled = idle)
            else {
                ValueRow("Backup Folder", state.folderName ?: "Not found", divider = true)
                ButtonRow("Change Folder", actions::chooseBackupFolder, enabled = idle, divider = true)
                ButtonRow("Stop Copying to Folder", actions::stopBackupFolder, enabled = idle, color = Dime.colors.alertRed)
            }
        }
        SectionFooter(
            when {
                folder.isEmpty() -> "Dime also copies each automatic backup to a folder you choose, such as Documents or a memory card. Those copies stay if you delete Dime. To get one back, use Import Backup."
                folderFailed || state.folderName == null -> "The last backup couldn't be copied to this folder. It may have been moved, or be full. Choose it again to carry on."
                else -> "Each automatic backup is copied here too, and stays if you delete Dime. To get one back, use Import Backup."
            },
        )

        if (state.backups.isNotEmpty()) {
            Section(Modifier.padding(top = SectionSpacing)) {
                state.backups.forEachIndexed { index, backup ->
                    BackupRow(backup, state.zone, idle, { actions.askToRestore(backup) }, divider = index < state.backups.lastIndex)
                }
            }
        }
    }
}

@Composable
private fun BackupRow(backup: BackupSummary, zone: ZoneId, enabled: Boolean, onRestore: () -> Unit, divider: Boolean) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).divider(divider).padding(vertical = 8.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f)) {
            Text(dateTimeText(backup.createdAt, zone), style = appFont(17), color = colors.primaryText)
            Text(t("%lld transactions", backup.transactionCount), style = appFont(13), color = colors.subtitleText)
        }
        Text(
            t("Restore"),
            style = appFont(17, FontWeight.Medium),
            color = colors.incomeGreen,
            modifier = Modifier.alpha(if (enabled) 1f else 0.4f).clickable(interactionSource = null, indication = labelHighlight(), enabled = enabled, role = Role.Button, onClick = onRestore),
        )
    }
}

/** iOS `SettingsEraseView`, and its long-press confirmation (`DeleteAllAlert`). */
@Composable
internal fun ErasePage(actions: SettingsActions, back: () -> Unit, confirming: Boolean = false) {
    var asking by rememberSaveable { mutableStateOf(confirming) }
    SettingsPage(t("Erase Data"), back) {
        Section { ButtonRow(t("Permanently Delete Everythin'"), { asking = true }, color = Dime.colors.alertRed) }
        SectionFooter(t("This action would delete all existing transactions, categories, and budgets, and cannot be undone."))
    }
    if (asking) {
        ConfirmationSheet(
            title = t("Danger Zone"),
            message = t("This action genuinely cannot be undone. Long press to confirm."),
            onDismiss = { asking = false },
            icon = R.drawable.ic_sf_exclamationmark_triangle_fill,
        ) { dismiss ->
            HoldToErase {
                actions.eraseAll()
                dismiss()
            }
            CapsuleButton(t("Back Out"), Dime.colors.primaryText, Dime.colors.glassTint, dismiss)
        }
    }
}

/** A red capsule that fills over the 2 seconds it's held, then erases. */
@Composable
private fun HoldToErase(onErase: () -> Unit) {
    val colors = Dime.colors
    val haptics = LocalHapticFeedback.current
    var holding by remember { mutableStateOf(false) }
    var held by remember { mutableStateOf(false) }
    val fill by animateFloatAsState(if (holding || held) 1f else 0f, tween(2_000), label = "fill")
    val title = t("Delete Literally Everything")

    LaunchedEffect(holding) {
        if (!holding) return@LaunchedEffect
        delay(2_000)
        held = true
    }
    LaunchedEffect(held) {
        if (!held) return@LaunchedEffect
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        delay(500)
        onErase()
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .height(50.dp)
            .glass(CircleShape, colors.alertRed.copy(alpha = 0.35f))
            .clip(CircleShape)
            .pointerInput(Unit) {
                detectTapGestures(onPress = {
                    holding = true
                    tryAwaitRelease()
                    holding = false
                })
            }
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = title
                onLongClick { held = true; true }
            },
    ) {
        Box(Modifier.align(Alignment.CenterStart).fillMaxHeight().fillMaxWidth(fill).background(colors.alertRed))
        Text(title, style = appFont(17, FontWeight.SemiBold), color = Color.White)
    }
}

/** iOS `ExportPeriodSheet`: all of the history, a year or a month, saved as CSV. */
@Composable
internal fun ExportSheet(catalog: ExportCatalog, actions: SettingsActions) {
    val colors = Dime.colors
    val haptics = LocalHapticFeedback.current
    var period by remember { mutableStateOf<ExportPeriod>(ExportPeriod.All) }
    fun select(new: ExportPeriod) {
        if (new == period) return
        haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        period = new
    }

    DimeSheet(actions::closeExport) { dismiss ->
        Column(Modifier.padding(top = 20.dp, bottom = 16.dp)) {
            SheetHeader(t("Export Data"), dismiss, Modifier.padding(horizontal = 20.dp))
            if (catalog.isEmpty) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxWidth().padding(top = 36.dp, bottom = 40.dp),
                ) {
                    Icon(painterResource(R.drawable.ic_sf_tray), contentDescription = null, tint = colors.subtitleText, modifier = Modifier.size(46.dp))
                    Text(t("No transactions to export"), style = appFont(20, FontWeight.Medium), color = colors.subtitleText, textAlign = TextAlign.Center)
                }
                return@Column
            }

            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(horizontal = 20.dp), modifier = Modifier.padding(top = 24.dp)) {
                item { Chip(t("All time"), period == ExportPeriod.All) { select(ExportPeriod.All) } }
                items(catalog.years) { year -> Chip(year.toString(), period.year == year) { select(ExportPeriod.Year(year)) } }
            }

            period.year?.let { year ->
                Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp)) {
                    for (row in (1..12).chunked(4)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            for (month in row) {
                                val yearMonth = YearMonth.of(year, month)
                                val picked = period == ExportPeriod.Month(yearMonth)
                                MonthCell(yearMonth, catalog.count(yearMonth), yearMonth in period, picked, Modifier.weight(1f)) {
                                    select(if (picked) ExportPeriod.Year(year) else ExportPeriod.Month(yearMonth))
                                }
                            }
                        }
                    }
                }
            }

            Text(
                summary(catalog, period),
                style = appFont(15, FontWeight.Medium),
                color = colors.subtitleText,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 24.dp),
            )
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .padding(start = 20.dp, end = 20.dp, top = 12.dp)
                    .fillMaxWidth()
                    .height(50.dp)
                    .glass(CircleShape, colors.darkBackground)
                    .clip(CircleShape)
                    .clickable(role = Role.Button) {
                        haptics.performHapticFeedback(HapticFeedbackType.Confirm)
                        actions.exportCsv(period)
                        dismiss()
                    },
            ) {
                Text(t("Export"), style = appFont(17, FontWeight.SemiBold), color = colors.lightIcon)
            }
        }
    }
}

@Composable
private fun Chip(title: String, selected: Boolean, onClick: () -> Unit) {
    val colors = Dime.colors
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .height(40.dp)
            .clip(CircleShape)
            .background(if (selected) colors.darkBackground else colors.primaryText.copy(alpha = 0.08f))
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 16.dp),
    ) {
        Text(title, style = appFont(17, if (selected) FontWeight.SemiBold else FontWeight.Medium), color = if (selected) colors.lightIcon else colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun MonthCell(month: YearMonth, count: Int, inPeriod: Boolean, picked: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = Dime.colors
    val included = count > 0 && inPeriod
    val shape = RoundedCornerShape(14.dp)
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .height(48.dp)
            .alpha(if (count == 0) 0.4f else 1f)
            .clip(shape)
            .background(colors.primaryText.copy(alpha = if (included) 0.16f else 0.05f))
            .then(if (picked) Modifier.border(2.dp, colors.primaryText, shape) else Modifier)
            .clickable(enabled = count > 0, role = Role.Button, onClick = onClick)
            .semantics { selected = included },
    ) {
        Text(
            month.month.getDisplayName(TextStyle.SHORT_STANDALONE, Locale.getDefault()),
            style = appFont(17, if (included) FontWeight.SemiBold else FontWeight.Normal),
            color = if (included) colors.primaryText else colors.subtitleText,
            maxLines = 1,
        )
    }
}

/** "12 transactions · January – March 2025". */
private fun summary(catalog: ExportCatalog, period: ExportPeriod): String {
    val count = t("%lld transactions", catalog.count(period))
    val (first, last) = catalog.span(period) ?: return count
    fun millis(month: YearMonth) = month.atDay(15).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
    val months = DateIntervalFormat.getInstance("yMMMM", Locale.getDefault()).format(DateInterval(millis(first), millis(last)))
    return "$count · $months"
}

/** iOS says this too, in a sentence about iCloud and Main that isn't true here: a restore only ever adds. */
private const val DELETED_COME_BACK = " Entries you deleted since then come back too."

/** A question about restoring, or how something went. */
@Composable
internal fun PromptSheet(prompt: Prompt, state: SettingsState, actions: SettingsActions) {
    val colors = Dime.colors
    when (prompt) {
        is Prompt.Restore -> ConfirmationSheet(
            title = t("Restore this backup?"),
            message = t("Anything missing from Dime will be added back from the backup made %@. Nothing you have now will be removed or changed.", dateTimeText(prompt.backup.createdAt, state.zone)) + DELETED_COME_BACK,
            onConfirm = actions::confirm,
            onDismiss = actions::dismissPrompt,
            destructiveTitle = t("Restore"),
            destructive = false,
        )
        is Prompt.Import -> ConfirmationSheet(
            title = t("Restore this backup?"),
            message = t(
                "Backup from %@: %lld transactions. On this device now: %lld. Restore what's missing? Nothing you have now will be removed or changed.",
                dateTimeText(prompt.file.createdAt, state.zone), prompt.file.transactions.size, prompt.transactionsNow,
            ) + DELETED_COME_BACK,
            onConfirm = actions::confirm,
            onDismiss = actions::dismissPrompt,
            destructiveTitle = t("Restore"),
            destructive = false,
        )
        is Prompt.Currency -> ConfirmationSheet(
            t("Change your primary currency?"),
            t(
                "Relabelling keeps every amount as it is and treats your %@ transactions as %@. Converting keeps them in %@ and shows them in %@ at each day's rate. Budgets and templates keep their amounts. Dime backs up your data first.",
                prompt.old, prompt.new, prompt.old, prompt.new,
            ),
            actions::dismissPrompt,
        ) { dismiss ->
            CapsuleButton(t("My transactions were actually in %@", prompt.new), colors.primaryText, colors.glassTint) { actions.confirmCurrency(relabel = true) }
            CapsuleButton(t("Convert to %@", prompt.new), colors.primaryText, colors.glassTint) { actions.confirmCurrency(relabel = false) }
            CapsuleButton(t("Cancel"), colors.primaryText, colors.glassTint, dismiss)
        }
        is Prompt.Notice -> ConfirmationSheet(prompt.title, prompt.message, actions::dismissPrompt) { dismiss ->
            CapsuleButton(t("OK"), colors.lightIcon, colors.darkBackground, dismiss)
        }
    }
}
