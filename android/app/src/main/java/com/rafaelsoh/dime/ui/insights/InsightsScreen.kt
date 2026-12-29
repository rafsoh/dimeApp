package com.rafaelsoh.dime.ui.insights

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.InsightsPeriod
import com.rafaelsoh.dime.domain.InsightsSide
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.AccountIcon
import com.rafaelsoh.dime.ui.components.EmptyStateView
import com.rafaelsoh.dime.ui.components.GlassCapsuleButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.GlassStepperCapsule
import com.rafaelsoh.dime.ui.components.PeriodMenu
import com.rafaelsoh.dime.ui.components.PopoverIcon
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.log.CustomDatePicker
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate

/** The Insights tab (iOS `InsightsView`). [onEdit] opens a transaction, by id, for editing. */
@Composable
fun InsightsScreen(onEdit: (String) -> Unit) {
    val app = dimeApp()
    val viewModel = viewModel { InsightsViewModel(app.dao, app.settings, app.exchangeRates) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    LifecycleResumeEffect(viewModel) {
        viewModel.refresh()
        onPauseOrDispose {}
    }
    InsightsContent(state, onStep = viewModel::step, onTimeFrame = viewModel::setTimeFrame, onEdit = onEdit, onAccount = viewModel::setAccount, onSide = viewModel::setSide, onCustomDays = viewModel::setCustomDays)
}

/**
 * The dashboard's cards under the tab's header, with the period's time frame and dates in a bar floating over the
 * tab bar. Tapping a bar or a category opens its detail sheet.
 */
@Composable
internal fun InsightsContent(
    state: InsightsState,
    onStep: (Int) -> Unit,
    onTimeFrame: (InsightsTimeFrame) -> Unit,
    onEdit: (String) -> Unit,
    onAccount: (String?) -> Unit = {},
    onSide: (InsightsSide) -> Unit = {},
    onCustomDays: (ClosedRange<LocalDate>) -> Unit = {},
    route: InsightsRoute? = null,
) {
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val clearance = tabBarClearance()
    val dashboard = state.dashboard

    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        when {
            !state.loaded -> Unit
            dashboard == null -> EmptyStateView(R.drawable.ic_sf_chart_bar, "No insights yet", Modifier.padding(top = topEdge + HEADER_HEIGHT, bottom = clearance))
            else -> Column(
                Modifier
                    .fillMaxSize()
                    .glassSource()
                    .verticalScroll(rememberScrollState())
                    // Clear of the floating bar too: its 44 points and the 12 under it.
                    .padding(start = 16.dp, end = 16.dp, top = topEdge + HEADER_HEIGHT + 4.dp, bottom = clearance + 56.dp),
            ) {
                var path by remember(dashboard.period) { mutableStateOf(listOfNotNull(route)) }
                InsightsDashboardCards(dashboard, state, DashboardActions(onRoute = { path = listOf(it) }, onEdit = onEdit, onSide = onSide))
                InsightsDetailSheet(path, dashboard.period, state, onPath = { path = it }, onEdit = onEdit)
            }
        }

        // iOS's tab header, over a fade into the cards.
        Column(Modifier.fillMaxWidth().headerFade()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 30.dp, end = 20.dp, top = topEdge + 20.dp)
                    .heightIn(min = 44.dp),
            ) {
                Text(t("Insights"), style = appFont(28, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.weight(1f).semantics { heading() })
                // Hidden until there's an account besides Main, so Insights looks as it always has for one account.
                if (state.accounts.size > 1) AccountMenu(state, onAccount)
            }
        }

        // Over the tab bar, 12 above it.
        if (dashboard != null) {
            InsightsPeriodBar(
                dashboard.period,
                state,
                onStep,
                onTimeFrame,
                onCustomDays,
                Modifier.align(Alignment.BottomCenter).padding(bottom = clearance - 24.dp + 12.dp),
            )
        }
    }
}

/** The time frame menu beside the period's stepper, or a picker for a custom range, which is picked as a whole. */
@Composable
private fun InsightsPeriodBar(
    period: InsightsPeriod,
    state: InsightsState,
    onStep: (Int) -> Unit,
    onTimeFrame: (InsightsTimeFrame) -> Unit,
    onCustomDays: (ClosedRange<LocalDate>) -> Unit,
    modifier: Modifier,
) {
    Row(
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        modifier = modifier.fillMaxWidth().padding(horizontal = 16.dp),
    ) {
        PeriodMenu(period.timeFrame, InsightsTimeFrame.entries, { t(it.title) }, onSelect = { if (it != period.timeFrame) onTimeFrame(it) })
        val size = Modifier.weight(1f, fill = false)
        if (period.timeFrame == InsightsTimeFrame.Custom) {
            CustomDatePicker(period.start..period.end.minusDays(1), state.pickableDays, state.options.periods.firstWeekday, onCustomDays, size)
        } else {
            val (previous, next) = when (period.timeFrame) {
                InsightsTimeFrame.Week -> t("Previous week") to t("Next week")
                InsightsTimeFrame.Month -> t("Previous month") to t("Next month")
                InsightsTimeFrame.Quarter -> t("Previous quarter") to t("Next quarter")
                else -> t("Previous year") to t("Next year")
            }
            GlassStepperCapsule(period.title(), previous, next, state.canStepBack, state.canStepForward, onStep, size)
        }
    }
}

/** iOS `accountMenu`: which account the dashboard shows, All Accounts first. */
@Composable
private fun AccountMenu(state: InsightsState, onAccount: (String?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val name = state.accountId?.let { state.accountName(it) } ?: t("All Accounts")
    Box(Modifier.widthIn(max = 190.dp)) {
        GlassCapsuleButton(name, R.drawable.ic_sf_chevron_up_chevron_down, { open = true }, Modifier.semantics { contentDescription = t("Account") + ", " + name })
        if (open) {
            var picked by remember { mutableStateOf(state.accountId) }
            // Like the time frame menu: the tick moves, then the menu closes.
            val pick: (String?) -> Unit = { id ->
                if (id == picked) open = false else {
                    picked = id
                    scope.launch {
                        delay(400)
                        open = false
                        onAccount(id)
                    }
                }
            }
            GlassPopoverMenu(onDismiss = { open = false }, alignment = Alignment.End) {
                GlassPopoverRow(t("All Accounts"), { pick(null) }, selected = picked == null, icon = { PopoverIcon(R.drawable.ic_sf_rectangle_stack) })
                Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp).fillMaxWidth().height(0.5.dp).background(Dime.colors.outline))
                state.accounts.forEach { account ->
                    GlassPopoverRow(account.name, { pick(account.id) }, selected = picked == account.id, icon = { AccountIcon(account.icon, Dime.colors.subtitleText) })
                }
            }
        }
    }
}

/** The header: 20 points below the status bar, 44 tall, and 12 above the cards. */
private val HEADER_HEIGHT = 20.dp + 44.dp + 12.dp
