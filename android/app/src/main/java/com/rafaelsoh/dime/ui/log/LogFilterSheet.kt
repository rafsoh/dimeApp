package com.rafaelsoh.dime.ui.log

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

@Composable
internal fun LogFilterSheet(state: LogState, onSelect: (LogFilter) -> Unit, onDismiss: () -> Unit) {
    DimeSheet(onDismiss) { dismiss ->
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SheetHeader(t("Filter"), dismiss)
            val select: (LogFilter) -> Unit = {
                onSelect(it)
                dismiss()
            }
            LazyColumn(Modifier.fillMaxWidth().heightIn(max = 420.dp)) {
                filterRows(
                    listOf(
                        LogFilter.All to t("Everything"),
                        LogFilter.Expense to t("Expenses"),
                        LogFilter.Income to t("Income"),
                        LogFilter.Transfer to t("Transfers"),
                        LogFilter.Recurring to t("recurring"),
                        LogFilter.Upcoming to t("filter-tag-upcoming"),
                    ),
                    state.filter,
                    select,
                )
                section(t("Time Period"))
                filterRows(
                    listOf(
                        LogFilter.DateRange(TimeFrame.Day) to t("today"),
                        LogFilter.DateRange(TimeFrame.Week) to t("this week"),
                        LogFilter.DateRange(TimeFrame.Month) to t("this month"),
                    ),
                    state.filter,
                    select,
                )
                if (state.accountNames.isNotEmpty()) {
                    section(t("Accounts"))
                    filterRows(state.accountNames.map { (id, name) -> LogFilter.Account(id) to name }, state.filter, select)
                }
                if (state.categories.isNotEmpty()) {
                    section(t("Categories"))
                    filterRows(state.categories.values.map { LogFilter.Category(it.id) to "${it.emoji} ${it.name}" }, state.filter, select)
                }
            }
        }
    }
}

private fun LazyListScope.filterRows(
    rows: List<Pair<LogFilter, String>>,
    selected: LogFilter,
    onSelect: (LogFilter) -> Unit,
) {
    items(rows) { (filter, title) ->
        GlassPopoverRow(title, onClick = { onSelect(filter) }, selected = selected == filter)
    }
}

private fun LazyListScope.section(title: String) {
    item {
        Text(
            title,
            style = appFont(14, FontWeight.SemiBold),
            color = Dime.colors.subtitleText,
            modifier = Modifier.padding(start = 16.dp, top = 12.dp, bottom = 4.dp),
        )
    }
}
