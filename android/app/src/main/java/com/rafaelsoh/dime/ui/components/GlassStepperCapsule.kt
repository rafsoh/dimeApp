package com.rafaelsoh.dime.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.t
import java.util.Locale
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

/**
 * iOS `GlassStepperCapsule`, tapped rather than scrubbed: [title] between chevrons that step one period earlier
 * (`onStep(-1)`) or later (`onStep(1)`). It sits over a scrolling page, so [backdrop] stands in for the blur that
 * glass gives on iOS.
 */
@Composable
fun GlassStepperCapsule(
    title: String,
    previousLabel: String,
    nextLabel: String,
    hasPrevious: Boolean,
    hasNext: Boolean,
    onStep: (Int) -> Unit,
    modifier: Modifier = Modifier,
    backdrop: Color = Dime.colors.primaryBackground,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .width(288.dp)
            .height(44.dp)
            .background(backdrop, CircleShape)
            .glass(CircleShape)
            .padding(4.dp),
    ) {
        Chevron(R.drawable.ic_sf_chevron_left, previousLabel, hasPrevious) { onStep(-1) }
        BasicText(
            title,
            style = appFont(17, FontWeight.SemiBold).copy(color = Dime.colors.primaryText, textAlign = TextAlign.Center, fontFeatureSettings = "tnum"),
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(minFontSize = 12.75.sp, maxFontSize = 17.sp),
            modifier = Modifier.weight(1f).padding(horizontal = 4.dp),
        )
        Chevron(R.drawable.ic_sf_chevron_right, nextLabel, hasNext) { onStep(1) }
    }
}

@Composable
private fun Chevron(@DrawableRes icon: Int, description: String, enabled: Boolean, onClick: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(36.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button) {
                haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
                onClick()
            }
            .alpha(if (enabled) 1f else 0.3f)
            .semantics { contentDescription = description },
    ) {
        // The symbol is .subheadline semibold.
        Icon(painterResource(icon), contentDescription = null, tint = Dime.colors.primaryText, modifier = Modifier.size(8.dp, 14.dp))
    }
}

/** The calendar menu and period stepper shared by Log and Insights. */
@Composable
internal fun DatePeriodBar(
    selection: TimeFrame,
    options: List<TimeFrame?>,
    title: String,
    hasPrevious: Boolean,
    hasNext: Boolean,
    onStep: (Int) -> Unit,
    onTimeFrame: (TimeFrame?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val unit = selection.name.lowercase(Locale.ROOT)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        modifier = modifier.fillMaxWidth().padding(horizontal = 16.dp),
    ) {
        DatePeriodMenu(selection, options, onTimeFrame)
        GlassStepperCapsule(
            title,
            t("Previous $unit"),
            t("Next $unit"),
            hasPrevious,
            hasNext,
            onStep,
            modifier = Modifier.weight(1f, fill = false),
        )
    }
}

/** A null selection is Log's custom range. */
@Composable
internal fun DatePeriodMenu(
    selection: TimeFrame?,
    options: List<TimeFrame?>,
    onTimeFrame: (TimeFrame?) -> Unit,
) = PeriodMenu(selection, options, { t(it?.name?.lowercase(Locale.ROOT) ?: "custom") }, onTimeFrame)

/** The calendar button that picks a time frame from [options] (iOS `DatePeriodMenu`). */
@Composable
internal fun <T> PeriodMenu(selection: T, options: List<T>, label: (T) -> String, onSelect: (T) -> Unit) {
    var menuOpen by remember { mutableStateOf(false) }
    Box {
        GlassIconButton(
            R.drawable.ic_sf_calendar,
            t("Time frame"),
            { menuOpen = true },
            Modifier.background(Dime.colors.primaryBackground, CircleShape)
                .semantics { stateDescription = label(selection) },
        )
        if (menuOpen) {
            GlassPopoverMenu(onDismiss = { menuOpen = false }, alignment = Alignment.Start, above = true) {
                options.forEach { frame ->
                    GlassPopoverRow(label(frame), selected = frame == selection, onClick = {
                        menuOpen = false
                        onSelect(frame)
                    })
                }
            }
        }
    }
}
