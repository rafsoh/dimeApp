package com.rafaelsoh.dime.ui.transaction

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BasicAlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerDefaults
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.SheetConfirmButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.sheetBackground
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.labelHighlight
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.time.temporal.TemporalAdjusters
import java.util.Locale

/** iOS `DateTimePickerSheet`: the calendar and the time. Picking a day closes it. */
@Composable
internal fun DateTimePickerSheet(
    date: LocalDateTime,
    today: LocalDate,
    firstWeekday: Int,
    onDateChange: (LocalDateTime) -> Unit,
    haptic: (HapticFeedbackType) -> Unit,
    onDismiss: () -> Unit,
    days: ClosedRange<LocalDate>? = null,
    title: String = "Date & Time",
    showsTime: Boolean = true,
) {
    val scope = rememberCoroutineScope()
    DimeSheet(onDismiss) { dismiss ->
        Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
            SheetHeader(title, dismiss) { SheetConfirmButton(t("Done"), dismiss) }
            GlassDatePicker(
                selection = date,
                today = today,
                firstWeekday = firstWeekday,
                days = days,
                // Every week of a range that runs further ahead than the calendar does by itself.
                scrollBounds = days,
                showsTime = showsTime,
                onSelect = onDateChange,
                onPick = {
                    haptic(HapticFeedbackType.SegmentTick)
                    scope.launch {
                        delay(300)
                        dismiss()
                    }
                },
                modifier = Modifier.padding(top = 8.dp),
            )
        }
    }
}

private const val VISIBLE_WEEKS = 6
private val RowHeight = 46.dp
/** Room above the top row for a month name on its top edge. */
private val LabelOverhang = 5.dp

/**
 * iOS `GlassDatePicker`: weeks that scroll without month pages, one filled circle on the chosen day and a dot under
 * today, the month's name above each 1st; then the time, when [showsTime]. Days outside [days] are faded and can't
 * be picked.
 */
@Composable
internal fun GlassDatePicker(
    selection: LocalDateTime,
    today: LocalDate,
    firstWeekday: Int,
    onSelect: (LocalDateTime) -> Unit,
    onPick: () -> Unit,
    modifier: Modifier = Modifier,
    visibleWeeks: Int = VISIBLE_WEEKS,
    days: ClosedRange<LocalDate>? = null,
    showsTime: Boolean = true,
    highlightedRange: ClosedRange<LocalDate>? = null,
    scrollBounds: ClosedRange<LocalDate>? = days.takeIf { highlightedRange != null },
) {
    val colors = Dime.colors
    val weekStart = PeriodSettings(firstWeekday = firstWeekday).weekStart
    fun startOfWeek(day: LocalDate) = day.with(TemporalAdjusters.previousOrSame(weekStart))

    val chosen = selection.toLocalDate()
    // Thirty years back and two ahead of today and the chosen day, worked out once so picking doesn't move the rows.
    val weeks = remember(scrollBounds, weekStart) {
        val last = startOfWeek(scrollBounds?.endInclusive ?: maxOf(chosen, today).plusYears(2))
        val first = startOfWeek(scrollBounds?.start ?: minOf(chosen, today).minusYears(30))
        generateSequence(first) { it.plusWeeks(1) }.takeWhile { it <= last }.toList()
    }
    // The chosen day's week opens on the bottom row, with the weeks before it in view.
    val initialWeek = startOfWeek(highlightedRange?.endInclusive ?: chosen)
    val listState = rememberLazyListState(maxOf(0, weeks.indexOf(initialWeek) - (visibleWeeks - 1)))

    Column(modifier) {
        Row(Modifier.height(20.dp).clearAndSetSemantics {}) {
            repeat(7) { column ->
                Text(
                    weekStart.plus(column.toLong()).getDisplayName(TextStyle.NARROW_STANDALONE, Locale.getDefault()),
                    style = appFont(13, FontWeight.SemiBold),
                    color = colors.subtitleText,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.weight(1f),
                )
            }
        }

        LazyColumn(
            state = listState,
            flingBehavior = rememberSnapFlingBehavior(listState),
            contentPadding = PaddingValues(top = LabelOverhang),
            modifier = Modifier.height(LabelOverhang + RowHeight * visibleWeeks),
        ) {
            items(weeks) { week ->
                Row {
                    repeat(7) { column ->
                        val day = week.plusDays(column.toLong())
                        val start = day == highlightedRange?.start
                        val end = day == highlightedRange?.endInclusive
                        val endpoint = if (highlightedRange == null) day == chosen else start || end
                        Day(
                            day, endpoint, day == today, Modifier.weight(1f),
                            enabled = days == null || day in days,
                            connectsBefore = highlightedRange != null && day in highlightedRange && !start,
                            connectsAfter = highlightedRange != null && day in highlightedRange && !end,
                        ) {
                            onSelect(day.atTime(selection.toLocalTime()))
                            onPick()
                        }
                    }
                }
            }
        }

        if (showsTime) TimeRow(selection.toLocalTime(), onTimeChange = { onSelect(chosen.atTime(it)) }, Modifier.padding(top = 8.dp))
    }
}

@Composable
private fun Day(
    day: LocalDate,
    selected: Boolean,
    today: Boolean,
    modifier: Modifier,
    enabled: Boolean,
    connectsBefore: Boolean,
    connectsAfter: Boolean,
    onClick: () -> Unit,
) {
    val colors = Dime.colors
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .height(RowHeight)
            .alpha(if (enabled) 1f else 0.3f)
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics {
                contentDescription = day.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL))
                this.selected = selected || connectsBefore || connectsAfter
            },
    ) {
        if (connectsBefore || connectsAfter) {
            val side = if (connectsBefore) Alignment.CenterStart else Alignment.CenterEnd
            Box(
                Modifier.align(side)
                    .fillMaxWidth(if (connectsBefore && connectsAfter) 1f else 0.5f)
                    .height(36.dp)
                    .background(colors.primaryText.copy(alpha = 0.12f)),
            )
        }
        if (selected) Box(Modifier.size(36.dp).background(colors.darkBackground, CircleShape))
        if (today && !selected) Box(Modifier.offset(y = 13.dp).size(4.dp).background(colors.primaryText, CircleShape))
        Text(
            day.dayOfMonth.toString(),
            style = appFont(19, if (selected || today) FontWeight.SemiBold else FontWeight.Normal).copy(fontFeatureSettings = "tnum"),
            color = if (selected) colors.lightIcon else colors.primaryText,
        )
        if (day.dayOfMonth == 1) {
            // The short month, or the year where one starts, centred on the row's top edge.
            Text(
                if (day.monthValue == 1) day.year.toString() else day.format(DateTimeFormatter.ofPattern("MMM")).trim('.').uppercase(),
                style = appFont(11, FontWeight.SemiBold),
                color = colors.subtitleText,
                maxLines = 1,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .layout { measurable, constraints ->
                        val label = measurable.measure(constraints.copy(minWidth = 0, maxWidth = Int.MAX_VALUE))
                        layout(label.width, label.height) { label.place(0, -label.height / 2) }
                    },
            )
        }
    }
}

/** "Time", then the time; tapping it opens the clock. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TimeRow(time: LocalTime, onTimeChange: (LocalTime) -> Unit, modifier: Modifier) {
    val colors = Dime.colors
    val context = LocalContext.current
    val is24Hour = DateFormat.is24HourFormat(context)
    var picking by rememberSaveable { mutableStateOf(false) }

    Row(verticalAlignment = Alignment.CenterVertically, modifier = modifier.fillMaxWidth().height(52.dp).padding(horizontal = 14.dp)) {
        Text(t("Time"), style = appFont(18.5.sp, FontWeight.Medium), color = colors.primaryText, maxLines = 1)
        Spacer(Modifier.weight(1f))
        Text(
            time.format(DateTimeFormatter.ofPattern(if (is24Hour) "H:mm" else "h:mm a")),
            style = appFont(17),
            color = colors.primaryText,
            modifier = Modifier
                .glass(CircleShape)
                .clip(CircleShape)
                .clickable(role = Role.Button) { picking = true }
                .padding(horizontal = 12.dp, vertical = 7.dp),
        )
    }

    if (picking) ClockDialog(time, is24Hour) { onTimeChange(it); picking = false }
}

/** The clock, over everything; closing it keeps the time on it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ClockDialog(time: LocalTime, is24Hour: Boolean, onDone: (LocalTime) -> Unit) {
    val colors = Dime.colors
    val state = rememberTimePickerState(time.hour, time.minute, is24Hour)
    val done = { onDone(LocalTime.of(state.hour, state.minute)) }
    BasicAlertDialog(onDismissRequest = done) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier
                .clip(RoundedCornerShape(28.dp))
                .background(colors.sheetBackground)
                .padding(20.dp),
        ) {
            TimePicker(
                state,
                colors = TimePickerDefaults.colors(
                    clockDialColor = colors.primaryText.copy(alpha = 0.06f),
                    selectorColor = colors.darkBackground,
                    timeSelectorSelectedContainerColor = colors.darkBackground,
                    timeSelectorSelectedContentColor = colors.lightIcon,
                    timeSelectorContainerColor = colors.primaryText.copy(alpha = 0.06f),
                    periodSelectorSelectedContainerColor = colors.darkBackground,
                    periodSelectorSelectedContentColor = colors.lightIcon,
                ),
            )
            Text(
                t("Done"),
                style = appFont(17, FontWeight.SemiBold),
                color = colors.primaryText,
                modifier = Modifier
                    .align(Alignment.End)
                    .clickable(interactionSource = null, indication = labelHighlight(), role = Role.Button, onClick = done)
                    .padding(12.dp),
            )
        }
    }
}
