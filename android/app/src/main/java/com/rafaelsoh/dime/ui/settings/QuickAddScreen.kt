package com.rafaelsoh.dime.ui.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.category.HeaderButton
import com.rafaelsoh.dime.ui.category.ReorderableRows
import com.rafaelsoh.dime.ui.category.Section
import com.rafaelsoh.dime.ui.category.SectionHeader
import java.time.Instant
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.saving
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.transaction.TransactionScreen
import com.rafaelsoh.dime.ui.transaction.TransactionStart
import kotlinx.coroutines.launch

@Composable
internal fun QuickAddScreen(onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    val app = dimeApp()
    val scope = rememberCoroutineScope()
    val rows by remember(app) { app.dao.quickAdds() }.collectAsStateWithLifecycle(initialValue = null)
    val categories by remember(app) { app.dao.categories() }.collectAsStateWithLifecycle(initialValue = emptyList())
    val cents by remember(app) { app.settings.flow(Keys.showCents) }.collectAsStateWithLifecycle(initialValue = true)
    val transactions by remember(app) { app.dao.transactions() }.collectAsStateWithLifecycle(initialValue = emptyList())
    var reorder by rememberSaveable { mutableStateOf(false) }
    var editor by rememberSaveable { mutableStateOf<String?>(null) }
    var deleting by remember { mutableStateOf<QuickAdd?>(null) }
    val templates = rows.orEmpty()
    Column(Modifier.fillMaxSize().background(Dime.colors.primaryBackground).statusBarsPadding().navigationBarsPadding()) {
        SheetHeader(t("Quick Add"), onClose, Modifier.padding(horizontal = 20.dp, vertical = 16.dp), back = true) {
            if (rows != null && templates.size < QuickAdd.LIMIT) {
                GlassIconButton(R.drawable.ic_sf_plus, t("Add a template"), { editor = "" })
            }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).pageColumn().padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (rows != null && templates.isEmpty()) Text(t("Add templates in Settings to log them from here."),
                Modifier.padding(16.dp), style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText)
            if (templates.isNotEmpty()) {
                SectionHeader(t("Templates")) {
                    if (templates.size > 1) HeaderButton(
                        if (reorder) R.drawable.ic_sf_checkmark else R.drawable.ic_sf_arrow_up_arrow_down,
                        t(if (reorder) "Done" else "Reorder"),
                        Dime.colors.subtitleText,
                    ) { reorder = !reorder }
                }
                Section {
                    ReorderableRows(
                        templates, reordering = reorder, onEdit = { editor = it.id }, onDelete = { deleting = it },
                        onReorder = { order -> scope.saving { app.dao.reorderQuickAdds(order) } },
                    ) { template ->
                        val category = categories.find { it.id == template.categoryId }
                        TemplateLabel(template, category?.emoji, cents, Modifier.weight(1f))
                        if (!reorder) GlassIconButton(R.drawable.ic_sf_trash, t("Delete"), { deleting = template })
                    }
                }
            }
            if (rows != null && templates.size < QuickAdd.LIMIT) {
                val suggestions = remember(transactions, templates) {
                    val taken = templates.mapTo(HashSet()) { it.suggestionKey() }
                    val now = Instant.now()
                    transactions.asSequence().filter { it.date <= now && !it.isTransfer && it.splitId == null }
                        .take(60).map {
                            QuickAdd(id = it.id, amount = it.amount, currency = it.currency, income = it.income,
                                note = it.displayTitle(null), categoryId = it.categoryId, accountId = it.accountId, repeat = it.repeat)
                        }.filter { taken.add(it.suggestionKey()) }.take(5).toList()
                }
                if (suggestions.isNotEmpty()) SectionHeader(t("Suggestions")) {}
                suggestions.forEach { suggestion ->
                    val category = categories.find { it.id == suggestion.categoryId }
                    val shape = RoundedCornerShape(18.dp)
                    Row(Modifier.fillMaxWidth().clip(shape).background(Dime.colors.budgetBackground)
                        .clickable { scope.saving { app.dao.saveQuickAdd(suggestion.copy(id = com.rafaelsoh.dime.data.db.newId())) } }
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        TemplateLabel(suggestion, category?.emoji, cents, Modifier.weight(1f))
                        Text("+", color = Dime.colors.primaryText, style = appFont(21, FontWeight.SemiBold))
                    }
                }
            }
        }
    }
    editor?.let { id ->
        TransactionScreen(null, { editor = null }, TransactionStart(template = true, templateId = id.ifEmpty { null }))
    }
    deleting?.let { template ->
        ConfirmationSheet(t("Delete Template?"), t("This action cannot be undone."),
            onDismiss = { deleting = null }, onConfirm = {
                deleting = null
                scope.saving { app.dao.delete(template) }
            })
    }
}


private fun QuickAdd.suggestionKey() = listOf(note, amount.stripTrailingZeros(), currency, income, categoryId)

@Composable
private fun TemplateLabel(template: QuickAdd, emoji: String?, cents: Boolean, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (!emoji.isNullOrEmpty()) Text(emoji, style = appFont(20, FontWeight.Medium))
        Column {
            Text(template.note.ifBlank { t(if (template.income) "Income" else "Expense") },
                style = appFont(17, FontWeight.SemiBold), color = Dime.colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(Money.format(template.amount, template.currency, cents),
                style = appFont(15, FontWeight.Medium), color = Dime.colors.subtitleText, maxLines = 1)
        }
    }
}
