package com.rafaelsoh.dime.ui.transaction

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.SheetConfirmButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.util.Locale

/** The unit as iOS's custom interval shows it, after [count]: "days", or "Tage" and "Tag" in German. */
private fun RepeatUnit.plural(count: Int) = when (this) {
    RepeatUnit.Day -> t("%lld days", count)
    RepeatUnit.Week -> t("%lld weeks", count)
    RepeatUnit.Month -> t("%lld months", count)
}

/** iOS's `localizedCapitalized`, for the menu's lower-case keys. */
private fun String.capitalized() = replaceFirstChar { it.titlecase(Locale.getDefault()) }

/** iOS `RecurringMenu`: the repeat button, green while repeating, and its menu of presets and Custom. */
@Composable
internal fun RepeatMenu(repeat: Repeat?, onRepeatChange: (Repeat?) -> Unit, onCustom: () -> Unit) {
    val colors = Dime.colors
    var open by remember { mutableStateOf(false) }
    val presets = listOf(t("none") to null) + RepeatUnit.entries.map {
        when (it) {
            RepeatUnit.Day -> t("daily")
            RepeatUnit.Week -> t("weekly")
            RepeatUnit.Month -> t("monthly")
        } to Repeat(it, 1)
    }

    Box {
        GlassIconButton(
            R.drawable.ic_sf_repeat,
            when (repeat?.unit) {
                RepeatUnit.Day -> "transaction recurs daily, button to edit recurring duration"
                RepeatUnit.Week -> "transaction recurs weekly, button to edit recurring duration"
                RepeatUnit.Month -> "transaction recurs monthly, button to edit recurring duration"
                null -> "button to make transaction recurring"
            },
            onClick = { open = true },
            foreground = if (repeat != null) colors.incomeGreen else colors.primaryText,
            tint = if (repeat != null) colors.incomeGreen.copy(alpha = 0.2f) else colors.glassTint,
        )
        if (open) {
            GlassPopoverMenu(onDismiss = { open = false }, alignment = Alignment.End) {
                presets.forEach { (title, preset) ->
                    GlassPopoverRow(title.capitalized(), selected = repeat == preset, onClick = {
                        onRepeatChange(preset)
                        open = false
                    })
                }
                val custom = repeat?.takeIf { it.every > 1 }
                GlassPopoverRow(t("custom").capitalized(), selected = custom != null, detail = custom?.let { "${it.every} ${it.unit.plural(it.every)}" }, onClick = {
                    open = false
                    onCustom()
                })
            }
        }
    }
}

/** iOS `CustomRecurringView`: every 2 to 30 days, weeks or months. */
@Composable
internal fun CustomRepeatSheet(repeat: Repeat?, onSave: (Repeat) -> Unit, onDismiss: () -> Unit) {
    val colors = Dime.colors
    val current = repeat?.takeIf { it.every > 1 }
    var every by rememberSaveable { mutableIntStateOf(current?.every ?: 2) }
    var unit by rememberSaveable { mutableStateOf(current?.unit ?: RepeatUnit.Week) }

    DimeSheet(onDismiss) { dismiss ->
        // iOS gives this sheet a fixed 210 pt.
        Column(Modifier.height(210.dp).padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 16.dp)) {
            SheetHeader(t("Custom Interval"), dismiss) {
                SheetConfirmButton(t("Save")) {
                    onSave(Repeat(unit, every))
                    dismiss()
                }
            }
            Text(
                t("Repeats every"),
                style = appFont(17, FontWeight.Medium),
                color = colors.subtitleText,
                modifier = Modifier.padding(start = 4.dp, top = 20.dp, bottom = 10.dp),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Stepper(
                    R.drawable.ic_sf_minus, "Decrease interval", every > 2, { every-- },
                    R.drawable.ic_plus_bold, "Increase interval", every < 30, { every++ },
                ) {
                    Text("$every", style = appFont(22, FontWeight.SemiBold).copy(fontFeatureSettings = "tnum"), color = colors.primaryText)
                }
                Stepper(
                    R.drawable.ic_sf_chevron_right, "Previous unit", unit != RepeatUnit.Day, { unit = RepeatUnit.entries[unit.ordinal - 1] },
                    R.drawable.ic_sf_chevron_right, "Next unit", unit != RepeatUnit.Month, { unit = RepeatUnit.entries[unit.ordinal + 1] },
                    mirrorDecrement = true,
                ) {
                    Text(unit.plural(every), style = appFont(20, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1)
                }
            }
        }
    }
}

/** iOS `CustomRecurringStepper`: a value between two buttons, on a glass field capsule. */
@Composable
private fun RowScope.Stepper(
    @DrawableRes decrementIcon: Int,
    decrementLabel: String,
    canDecrement: Boolean,
    decrement: () -> Unit,
    @DrawableRes incrementIcon: Int,
    incrementLabel: String,
    canIncrement: Boolean,
    increment: () -> Unit,
    mirrorDecrement: Boolean = false,
    value: @Composable () -> Unit,
) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .weight(1f)
            .height(50.dp)
            // iOS `glassField`.
            .background(colors.primaryText.copy(alpha = 0.06f), CircleShape)
            .background(colors.glassTint, CircleShape)
            .border(1.dp, colors.primaryText.copy(alpha = 0.1f), CircleShape)
            .padding(horizontal = 3.dp),
    ) {
        StepButton(decrementIcon, decrementLabel, canDecrement, decrement, Modifier.scale(if (mirrorDecrement) -1f else 1f, 1f))
        Box(contentAlignment = Alignment.Center, modifier = Modifier.weight(1f)) { value() }
        StepButton(incrementIcon, incrementLabel, canIncrement, increment)
    }
}

@Composable
private fun StepButton(@DrawableRes icon: Int, label: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }
            .alpha(if (enabled) 1f else 0.3f),
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = Dime.colors.primaryText, modifier = modifier.size(16.dp))
    }
}
