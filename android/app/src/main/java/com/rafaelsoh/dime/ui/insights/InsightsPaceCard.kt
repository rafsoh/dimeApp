package com.rafaelsoh.dime.ui.insights

import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsPace
import com.rafaelsoh.dime.domain.PaceMonth
import com.rafaelsoh.dime.domain.PaceState
import com.rafaelsoh.dime.domain.percentDone
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAccessor
import java.util.Locale
import kotlin.math.abs

/** iOS `InsightsPaceCard`: where the goal or debt Insights shows is heading. */
@Composable
internal fun PaceCard(pace: InsightsPace, formatter: InsightsFormatter) {
    val colors = Dime.colors
    val caption = appFont(13, FontWeight.Medium)
    // Goals fill green and debts with the text colour, as on the Goals tab; anything finished is green.
    val colour = if (pace.isDebt && !pace.isDone) colors.primaryText else colors.incomeGreen

    InsightsCard(PaddingValues(16.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.heightIn(min = 26.dp)) {
                CardTitle(t("Pace"))
                Spacer(Modifier.weight(1f))
                Badge(pace)
            }
            BasicText(
                headline(pace, formatter),
                style = appFont(22, FontWeight.SemiBold).copy(color = colors.primaryText),
                maxLines = 1,
                autoSize = TextAutoSize.StepBased(minFontSize = 15.4.sp, maxFontSize = 22.sp),
                modifier = Modifier.padding(top = 4.dp),
            )
            paceDetail(pace, formatter)?.let {
                Text(it, style = appFont(15, FontWeight.Medium), color = colors.subtitleText, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
            }
            Spacer(Modifier.height(14.dp))
            when (pace.months.size) {
                0 -> {
                    PaceMeter(pace.share, pace.projected, colour)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 6.dp)) {
                        Text(progressText(pace), style = caption, color = colors.subtitleText, maxLines = 1)
                        Text(targetText(pace, formatter), style = caption, color = colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.End, modifier = Modifier.weight(1f))
                    }
                }
                // A monthly goal's first month: its bar alone, with nothing to tell apart.
                1 -> PaceMeter(pace.months[0].share, pace.months[0].share, colors.incomeGreen)
                else -> MonthStrip(pace.months)
            }
        }
    }
}

@Composable
private fun Badge(pace: InsightsPace) {
    val done = R.drawable.ic_sf_checkmark
    when (val state = pace.state) {
        is PaceState.OnTrack -> InsightsPill(Pill(t("On track"), PillTone.Good))
        is PaceState.Behind -> InsightsPill(Pill(t("Behind"), PillTone.Bad))
        is PaceState.NotStarted -> InsightsPill(Pill(t("Not started"), PillTone.Neutral))
        is PaceState.Paused -> InsightsPill(Pill(t("Paused"), PillTone.Neutral))
        is PaceState.Overdue -> InsightsPill(Pill(t("Overdue"), PillTone.Bad))
        is PaceState.Reached -> InsightsPill(Pill(t("Reached"), PillTone.Good, done))
        is PaceState.MonthDone -> InsightsPill(Pill(t("Done"), PillTone.Good, done))
        is PaceState.PaidOff -> InsightsPill(Pill(t("Paid off"), PillTone.Good, done))
        is PaceState.Month -> InsightsPill(Pill(t("%lld days left", state.daysLeft), PillTone.Neutral))
        is PaceState.Adding -> BadgeNote(t("with no deadline"))
        is PaceState.Debt -> if (pace.account.interestRate.signum() > 0) {
            BadgeNote(t("%@%% a year", yearlyRate(pace.account.interestRate)))
        }
    }
}

@Composable
private fun BadgeNote(text: String) = Text(text, style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)

private fun month(date: TemporalAccessor): String = DateTimeFormatter.ofPattern("MMMM yyyy", Locale.getDefault()).format(date)

private fun shortMonth(date: TemporalAccessor): String = DateTimeFormatter.ofPattern("MMM", Locale.getDefault()).format(date)

private fun yearlyRate(rate: BigDecimal): String = NumberFormat.getNumberInstance(Locale.getDefault()).apply { maximumFractionDigits = 2 }.format(rate)

private fun headline(pace: InsightsPace, formatter: InsightsFormatter): String {
    val left = t("%@ left", formatter.rounded(pace.remaining))
    fun saved(amount: BigDecimal) = formatter.rounded(amount) + " / " + formatter.rounded(pace.target)
    return when (val state = pace.state) {
        is PaceState.OnTrack -> month(state.reach)
        is PaceState.Behind -> state.reach?.let(::month) ?: left
        is PaceState.Overdue -> state.reach?.let(::month) ?: left
        is PaceState.Adding -> state.reach?.let(::month) ?: left
        is PaceState.NotStarted -> state.needed?.let { rate(it, formatter) } ?: left
        is PaceState.Paused -> left
        is PaceState.Reached -> month(state.on)
        is PaceState.Month -> saved(state.saved)
        is PaceState.MonthDone -> saved(state.saved)
        is PaceState.Debt -> month(state.payoff)
        is PaceState.PaidOff -> month(state.lastPayment)
    }
}

private fun rate(amount: BigDecimal, formatter: InsightsFormatter) = t("≈ %@ a month", formatter.rounded(amount))

/** "2 months early", with the months in the user's language, or "On time". */
private fun timing(monthsEarly: Int): String {
    if (monthsEarly == 0) return t("On time")
    val months = MeasureFormat.getInstance(Locale.getDefault(), MeasureFormat.FormatWidth.WIDE).formatMeasures(Measure(abs(monthsEarly), MeasureUnit.MONTH))
    return t(if (monthsEarly > 0) "%@ early" else "%@ late", months)
}

private fun history(met: Int, of: Int): String? = if (of > 0) t("Months on target: %lld/%lld", met, of) else null

/** The rate behind the headline, or how it got there. Null where the headline, pill and caption already say it all. */
private fun paceDetail(pace: InsightsPace, formatter: InsightsFormatter): String? = when (val state = pace.state) {
    is PaceState.OnTrack -> rate(state.perMonth, formatter) + " · " + timing(state.monthsEarly)
    is PaceState.Behind -> rate(state.perMonth, formatter) + if (state.reach == null) "" else " · " + timing(-state.monthsLate)
    is PaceState.NotStarted -> state.needed?.let { t("Needed to make it in time.") }
    is PaceState.Paused -> when {
        state.isRecent -> t("More came out than went in lately.")
        state.lastIn != null -> t("Last contribution: %@", dayMonth(state.lastIn))
        else -> t("No recent contributions.")
    }
    is PaceState.Overdue -> state.perMonth?.takeIf { state.reach != null }?.let { rate(it, formatter) }
    is PaceState.Reached -> state.monthsEarly?.let(::timing)
    is PaceState.Adding -> rate(state.perMonth, formatter)
    is PaceState.Month -> history(state.met, state.of)
    is PaceState.MonthDone -> when {
        state.streak > 1 -> t("Consecutive months: %lld", state.streak)
        state.of == 0 -> null
        else -> history(state.met + 1, state.of + 1)
    }
    is PaceState.Debt -> rate(state.payment, formatter) + if (state.interest < BigDecimal("0.5")) "" else " · " + t("Interest") + " " + formatter.rounded(state.interest)
    is PaceState.PaidOff -> null
}

private fun progressText(pace: InsightsPace): String {
    val share = if (pace.isDone) 100 else percentDone(pace.share)
    val percent = NumberFormat.getPercentInstance(Locale.getDefault()).format(share / 100.0)
    return t(if (pace.isDebt) "%@ paid off" else "%@ saved", percent)
}

private fun targetText(pace: InsightsPace, formatter: InsightsFormatter): String {
    val amount = formatter.rounded(pace.target)
    if (pace.isDebt) return t("%@ borrowed", amount)
    return pace.deadline?.let { t("of %@ by %@", amount, dayMonth(it)) } ?: amount
}

/**
 * iOS `InsightsPaceMeter`: how far along it is and, faded, where it gets to by its deadline, on a track with hairline
 * gaps between the parts.
 */
@Composable
private fun PaceMeter(share: Float, projected: Float, colour: Color) {
    val track = Dime.colors.primaryText.copy(alpha = 0.12f)
    val solid = share.coerceIn(0f, 1f)
    val ghost = projected.coerceIn(solid, 1f) - solid
    val parts = listOf(solid to colour, ghost to colour.copy(alpha = 0.3f), 1 - solid - ghost to track).filter { it.first > 0.0005f }
    Row(horizontalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.fillMaxWidth().height(14.dp).clip(CircleShape).clearAndSetSemantics {}) {
        // The smallest part still shows.
        parts.forEach { (part, colour) -> Box(Modifier.weight(part.coerceAtLeast(0.013f)).fillMaxHeight().background(colour)) }
    }
}

/** A monthly goal's last six months, each filled as far as it got, over their names. */
@Composable
private fun MonthStrip(months: List<PaceMonth>) {
    val colors = Dime.colors
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.clearAndSetSemantics {}) {
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.fillMaxWidth().height(14.dp).clip(CircleShape)) {
            months.forEach { month ->
                Box(Modifier.weight(1f).fillMaxHeight().background(colors.primaryText.copy(alpha = 0.12f))) {
                    Box(Modifier.fillMaxWidth(month.share).fillMaxHeight().background(colors.incomeGreen))
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            months.forEach { month ->
                Text(
                    shortMonth(month.month),
                    style = appFont(13, if (month.isCurrent) FontWeight.SemiBold else FontWeight.Medium),
                    color = if (month.isCurrent) colors.primaryText else colors.subtitleText,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}
