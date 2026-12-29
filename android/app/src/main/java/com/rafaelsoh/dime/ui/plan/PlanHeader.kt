package com.rafaelsoh.dime.ui.plan

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.GlassCapsuleButton
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.PopoverIcon
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

enum class PlanSection(val title: String, val icon: Int, val newLabel: String, val kind: AccountKind) {
    Budgets("Budgets", R.drawable.ic_account_chart_pie, "New Budget", AccountKind.Everyday),
    Goals("Goals", R.drawable.ic_goal, "New Goal", AccountKind.Goal),
    Debts("Debts", R.drawable.ic_account_creditcard, "New Debt", AccountKind.Debt),
}

internal val PlanHeaderHeight = 76.dp

/**
 * How many budgets, goals or debts go across a page [width] wide (iOS `PlanGrid`): two on a phone, three or four on a
 * wide screen, and one per [rows] or with very large text (two on a wide screen).
 */
@Composable
internal fun planColumns(width: Dp, rows: Boolean): Int {
    val oneAcross = rows || LocalDensity.current.fontScale >= 1.3f
    return when {
        width < 680.dp -> if (oneAcross) 1 else 2
        oneAcross -> 2
        width >= 1000.dp -> 4
        else -> 3
    }
}

/** Phones held upright open a card's details at half height, as iOS does; tablets and short screens open them in full. */
@Composable
internal fun expandsFromHalf(): Boolean = LocalWindowInfo.current.containerDpSize.let { it.width < 600.dp && it.height >= 600.dp }

@Composable
internal fun PlanHeader(top: Dp, section: PlanSection, onSection: (PlanSection) -> Unit, add: @Composable () -> Unit) {
    var showMenu by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().headerFade()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(top = top + 20.dp, start = 30.dp, end = 30.dp).heightIn(min = 44.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(t("Plan"), style = appFont(28, FontWeight.SemiBold), color = Dime.colors.primaryText, modifier = Modifier.weight(1f).semantics { heading() })
            Box {
                GlassCapsuleButton(t(section.title), R.drawable.ic_sf_chevron_up_chevron_down, { showMenu = true })
                if (showMenu) GlassPopoverMenu(onDismiss = { showMenu = false }, alignment = Alignment.End) {
                    PlanSection.entries.forEach { item ->
                        GlassPopoverRow(t(item.title), { showMenu = false; onSection(item) }, selected = item == section, icon = { PopoverIcon(item.icon) })
                    }
                }
            }
            add()
        }
    }
}
