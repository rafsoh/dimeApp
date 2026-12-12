package com.rafaelsoh.dime.integration

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class WidgetConfigurationActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val info = AppWidgetManager.getInstance(this).getAppWidgetInfo(id)
        val type = WidgetType.entries.firstOrNull { it.receiver.name == info?.provider?.className }
        if (type == null) { finish(); return }

        Strings.load(assets, resources.configuration.locales[0])
        val app = application as DimeApplication
        val initial = WidgetOptions.read(this, id)
        setContent {
            val scope = rememberCoroutineScope()
            val scheme by remember(app) { app.settings.flow(Keys.colourScheme) }.collectAsStateWithLifecycle(initialValue = 0)
            var selected by rememberSaveable { mutableStateOf(initial.selected) }
            var frame by rememberSaveable { mutableIntStateOf(initial.frame) }
            var total by rememberSaveable { mutableIntStateOf(initial.total) }
            var saving by remember { mutableStateOf(false) }
            DimeTheme(ColourScheme.fromRaw(scheme)) {
                Column(Modifier.fillMaxSize().background(Dime.colors.primaryBackground).statusBarsPadding().navigationBarsPadding().padding(horizontal = 20.dp)) {
                    SheetHeader(t(type.title), ::finish, Modifier.padding(vertical = 14.dp))
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        when (type) {
                            WidgetType.Recent, WidgetType.Insights -> {
                                val insights = type == WidgetType.Insights
                                val frames = if (insights) listOf(LogTimeFrame.Week, LogTimeFrame.Month, LogTimeFrame.Year)
                                    else LogTimeFrame.entries
                                Text(t("Time Frame"), style = appFont(16, FontWeight.SemiBold), color = Dime.colors.primaryText)
                                frames.forEach { value ->
                                    WidgetChoice(t(frameLabel(value)), frame == value.raw) { frame = value.raw }
                                }
                                val totals = if (insights) listOf(1 to "Spent", 2 to "Income") else listOf(1 to "Net", 2 to "Income", 3 to "Spent")
                                totals.forEach { (value, label) ->
                                    WidgetChoice(t(label), total == value) { total = value }
                                }
                            }
                            WidgetType.Budget, WidgetType.LockBudget -> {
                                val budgets by remember(app) { app.dao.budgets() }.collectAsStateWithLifecycle(initialValue = emptyList())
                                val categories by remember(app) { app.dao.categories() }.collectAsStateWithLifecycle(initialValue = emptyList())
                                WidgetChoice(t("Automatic"), selected.isEmpty()) { selected = "" }
                                budgets.forEach { budget ->
                                    val category = categories.firstOrNull { it.id == budget.categoryId }
                                    WidgetChoice(category?.let { "${it.emoji} ${it.name}" } ?: t("Overall Budget"), selected == budget.id) {
                                        selected = budget.id
                                    }
                                }
                            }
                            WidgetType.Savings -> {
                                val accounts by remember(app) { app.dao.accounts() }.collectAsStateWithLifecycle(initialValue = emptyList())
                                WidgetChoice(t("Automatic"), selected.isEmpty()) { selected = "" }
                                accounts.filter { it.kind != AccountKind.Everyday }.forEach { account ->
                                    val kind = t(if (account.kind == AccountKind.Debt) "Debt" else "Goal")
                                    WidgetChoice("${account.name} · $kind", selected == account.id) { selected = account.id }
                                }
                            }
                            else -> Unit
                        }
                    }
                    Button(
                        onClick = {
                            saving = true
                            scope.launch {
                                WidgetOptions(selected, frame, total).store(app, id)
                                try {
                                    withContext(Dispatchers.IO) { refreshWidgets(app, type, intArrayOf(id)) }
                                    setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                                    finish()
                                } finally {
                                    saving = false
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        enabled = !saving,
                    ) { Text(t("Save")) }
                }
            }
        }
    }
}

@Composable
private fun WidgetChoice(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.RadioButton, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected, onClick = null, Modifier.padding(12.dp))
        Text(label, style = appFont(16, FontWeight.Medium), color = Dime.colors.primaryText)
    }
}
