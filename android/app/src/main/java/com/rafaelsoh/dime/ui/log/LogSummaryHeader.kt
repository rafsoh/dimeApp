package com.rafaelsoh.dime.ui.log

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConversionNote
import com.rafaelsoh.dime.ui.components.GlassCapsuleButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.math.BigDecimal
import java.math.RoundingMode

private val LogTimeFrame.title
    get() = when (this) {
        LogTimeFrame.Today -> t("today")
        LogTimeFrame.Week -> t("this week")
        LogTimeFrame.Month -> t("this month")
        LogTimeFrame.Year -> t("this year")
        LogTimeFrame.AllTime -> "all time"
    }

/**
 * iOS `LogInsightsView`: the net total, income or spending of the chosen time frame, in large type. A long
 * press picks which total; the net total adds income and spending under it.
 */
@Composable
internal fun LogSummaryHeader(state: LogState, onTimeFrame: (LogTimeFrame) -> Unit, onTotal: (LogTotal) -> Unit, modifier: Modifier = Modifier) {
    val summary = state.summary ?: return
    val options = state.options
    val colors = Dime.colors
    val shown = options.shownTotal
    val total = when (shown) {
        LogTotal.Net -> summary.net
        LogTotal.Income -> summary.income
        LogTotal.Spent -> summary.spent
    }
    var pickTimeFrame by remember { mutableStateOf(false) }
    var pickTotal by remember { mutableStateOf(false) }

    Box(contentAlignment = Alignment.Center, modifier = modifier.fillMaxWidth().height(225.dp)) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy((-3).dp),
            modifier = Modifier.padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier
                    .combinedClickable(
                        interactionSource = null,
                        indication = null,
                        enabled = options.incomeTracking,
                        onLongClick = { pickTotal = true },
                        onClick = {},
                    )
                    .padding(7.dp),
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    val style = appFont(20, FontWeight.Medium)
                    val heading = when (shown) {
                        LogTotal.Net -> t("Net total")
                        LogTotal.Income -> t("Earned")
                        LogTotal.Spent -> t("Spent")
                    }
                    Text(heading, style = style, color = colors.subtitleText, maxLines = 1)
                    Box {
                        GlassCapsuleButton(options.timeFrame.title, R.drawable.ic_sf_chevron_up_chevron_down, { pickTimeFrame = true }, style = style)
                        if (pickTimeFrame) {
                            GlassPopoverMenu(onDismiss = { pickTimeFrame = false }) {
                                LogTimeFrame.entries.forEach { frame ->
                                    GlassPopoverRow(frame.title, selected = frame == options.timeFrame, onClick = {
                                        pickTimeFrame = false
                                        onTimeFrame(frame)
                                    })
                                }
                            }
                        }
                    }
                }

                BasicText(
                    buildAnnotatedString {
                        val layout = Money.layout(options.currency)
                        val sign = if (shown != LogTotal.Net) "" else if (total.value.signum() >= 0) "+" else "-"
                        withStyle(SpanStyle(color = colors.subtitleText)) { append(sign + layout.prefix) }
                        withStyle(SpanStyle(color = colors.primaryText)) { append(plainNumber(total.value.abs(), options.showCents && hasCents(total.value))) }
                        withStyle(SpanStyle(color = colors.subtitleText)) { append(layout.suffix) }
                    },
                    style = appFont(65),
                    maxLines = 1,
                    autoSize = TextAutoSize.StepBased(minFontSize = 32.5.sp, maxFontSize = 65.sp),
                )

                ConversionNote(total.report)

                if (pickTotal) {
                    GlassPopoverMenu(onDismiss = { pickTotal = false }) {
                        listOf(LogTotal.Spent to t("Total Spent"), LogTotal.Income to t("Total Income"), LogTotal.Net to t("Net Total"))
                            .filter { it.first != options.total }
                            .forEach { (choice, title) ->
                                GlassPopoverRow(title, onClick = {
                                    pickTotal = false
                                    onTotal(choice)
                                })
                            }
                    }
                }
            }

            if (shown == LogTotal.Net && summary.income.value.signum() != 0 && summary.spent.value.signum() != 0) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(bottom = 13.dp),
                ) {
                    val style = appFont(22, FontWeight.Medium)
                    Text("+" + plainNumber(summary.income.value, options.showCents, RoundingMode.FLOOR), style = style, color = colors.incomeGreen, maxLines = 1)
                    Box(Modifier.size(1.7.dp, 15.dp).background(colors.outline, CircleShape))
                    Text("-" + plainNumber(summary.spent.value, options.showCents, RoundingMode.FLOOR), style = style, color = colors.alertRed, maxLines = 1)
                }
            }
        }
    }
}

/** Whether [value] has cents worth showing; whole amounts drop them. */
private fun hasCents(value: BigDecimal) = value.movePointRight(2).setScale(0, RoundingMode.HALF_UP).remainder(BigDecimal(100)).signum() != 0

/** iOS's "%.2f", or "%.0f" without cents (rounded with [noCents]): plain digits, without grouping. */
private fun plainNumber(value: BigDecimal, cents: Boolean, noCents: RoundingMode = RoundingMode.HALF_UP): String =
    if (cents) value.setScale(2, RoundingMode.HALF_UP).toPlainString() else value.setScale(0, noCents).toPlainString()
