package com.rafaelsoh.dime.ui.transaction

import androidx.compose.foundation.clickable
import androidx.compose.ui.unit.max
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.text.DecimalFormatSymbols

/** The locale's decimal separator, which the pad types and shows. */
private val decimalSeparator get() = DecimalFormatSymbols.getInstance().decimalSeparator

/**
 * An entry page: its [content], then the number [pad]. A window too short for one above the other, such as a phone on
 * its side, has them side by side.
 */
@Composable
internal fun EntryPage(modifier: Modifier = Modifier, pad: @Composable (Modifier) -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val height = LocalWindowInfo.current.containerDpSize.height
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val page = modifier
        .fillMaxSize()
        .background(Dime.colors.primaryBackground)
        .padding(start = 17.dp, end = 17.dp, top = 17.dp, bottom = max(17.dp, bottomInset))
    if (height < 480.dp) Row(horizontalArrangement = Arrangement.spacedBy(17.dp), modifier = page) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.weight(1f).fillMaxHeight(), content = content)
        Box(Modifier.weight(0.9f).fillMaxHeight()) { pad(Modifier.fillMaxHeight()) }
    } else Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = page) {
        content()
        pad(Modifier.height(height / 2.5f))
    }
}

/**
 * iOS `NumberPad`: digits, ✓, and either "." (decimal-point entry) or delete (till entry). It's as tall as iOS's
 * keyboard estimate, so the note's keyboard covers it rather than moving the page.
 */
@Composable
internal fun NumberPad(
    entry: AmountEntry,
    onEntryChange: ((AmountEntry) -> AmountEntry) -> Unit,
    onSubmit: () -> Unit,
    haptic: (HapticFeedbackType) -> Unit,
    keyHaptics: Boolean,
    modifier: Modifier = Modifier.height(LocalWindowInfo.current.containerDpSize.height / 2.5f),
) {
    BoxWithConstraints(modifier.fillMaxWidth().padding(bottom = 15.dp)) {
        val keyWidth = maxWidth * 0.32f
        val keyHeight = maxHeight * 0.22f
        val shape = RoundedCornerShape(keyHeight * 0.4f)

        @Composable
        fun Key(
            contentDescription: String?,
            enabled: Boolean = true,
            tint: Color = Dime.colors.glassTint,
            onClick: () -> Unit,
            content: @Composable () -> Unit,
        ) = Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(keyWidth, keyHeight)
                .glass(shape, tint)
                .clip(shape)
                .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
                .then(if (contentDescription != null) Modifier.semantics { this.contentDescription = contentDescription } else Modifier)
                .alpha(if (enabled) 1f else 0.6f),
        ) { content() }

        @Composable
        fun Digit(digit: Int) = Key(null, enabled = !entry.isFull, onClick = {
            if (keyHaptics) haptic(HapticFeedbackType.KeyboardTap)
            onEntryChange { it.type(digit) }
        }) { KeyText(digit.toString()) }

        val spacing = Arrangement.spacedBy(maxWidth * 0.02f)
        Column(verticalArrangement = Arrangement.spacedBy(maxHeight * 0.04f)) {
            for (row in listOf(1..3, 4..6, 7..9)) {
                Row(horizontalArrangement = spacing) { row.forEach { Digit(it) } }
            }
            Row(horizontalArrangement = spacing) {
                if (entry.decimalPoint) {
                    Key("Decimal point", enabled = entry.acceptsPoint, onClick = {
                        if (keyHaptics) haptic(HapticFeedbackType.KeyboardTap)
                        onEntryChange { it.point() }
                    }) { KeyText(decimalSeparator.toString()) }
                } else {
                    Key("Delete last digit", onClick = { onEntryChange { it.delete() } }) {
                        Icon(painterResource(R.drawable.ic_tag_cross), null, tint = Dime.colors.primaryText, modifier = Modifier.size(32.dp))
                    }
                }
                Digit(0)
                Key(t("Save"), tint = Dime.colors.darkBackground, onClick = onSubmit) {
                    Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = Dime.colors.lightIcon, modifier = Modifier.size(30.dp))
                }
            }
        }
    }
}

@Composable
private fun KeyText(text: String) = Text(text, style = appFont(34), color = Dime.colors.primaryText)

/**
 * iOS `NumberPadTextView`: the amount with the currency symbol in grey, placed as the locale writes it, shrinking to fit. Decimal-point entry
 * has its delete button beside it.
 */
@Composable
internal fun AmountDisplay(
    entry: AmountEntry,
    currency: String,
    /** Tapping the amount picks its currency; null when it can't change. */
    onCurrencyTap: (() -> Unit)? = null,
    negative: Boolean = false,
    onEntryChange: ((AmountEntry) -> AmountEntry) -> Unit,
) {
    val colors = Dime.colors
    val sideButtons: Dp = if (entry.decimalPoint) 52.dp else 0.dp
    Box(contentAlignment = Alignment.CenterEnd, modifier = Modifier.fillMaxWidth()) {
        BasicText(
            text = buildAnnotatedString {
                val layout = Money.layout(currency)
                if (negative) append("−")
                withStyle(SpanStyle(color = colors.subtitleText)) { append(layout.prefix) }
                append(entry.text.replace('.', decimalSeparator))
                withStyle(SpanStyle(color = colors.subtitleText)) { append(layout.suffix) }
            },
            style = appFont(50).copy(color = colors.primaryText, textAlign = TextAlign.Center),
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(minFontSize = 25.sp, maxFontSize = 50.sp),
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = sideButtons)
                .then(
                    if (onCurrencyTap == null) Modifier
                    else Modifier.clickable(interactionSource = null, indication = null, onClickLabel = t("Currency"), role = Role.Button, onClick = onCurrencyTap),
                ),
        )
        if (entry.decimalPoint) {
            GlassIconButton(
                R.drawable.ic_sf_delete_left_fill,
                "Delete last digit",
                onClick = { onEntryChange { it.delete() } },
                enabled = !entry.isEmpty,
                modifier = Modifier.alpha(if (entry.isEmpty) 0.4f else 1f),
            )
        }
    }
}
