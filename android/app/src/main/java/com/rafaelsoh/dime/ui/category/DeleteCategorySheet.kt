package com.rafaelsoh.dime.ui.category

import androidx.compose.runtime.produceState
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.domain.RepeatNote
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.CategoryFate
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.TapHighlight
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor

/**
 * iOS `DeleteCategoryAlert`: confirms deleting [category]. When it has transactions ([count]), also asks whether to
 * move them, to one of the [others] of its kind or to none, or to delete them with it.
 */
@Composable
internal fun DeleteCategorySheet(category: Category, count: Int, others: List<Category>, onDelete: (CategoryFate) -> Unit, onDismiss: () -> Unit) {
    val colors = Dime.colors
    val title = t("Delete '%@'?", category.name)
    if (count == 0) {
        ConfirmationSheet(title, t("This action cannot be undone."), onConfirm = { onDelete(CategoryFate.Move(null)) }, onDismiss = onDismiss)
        return
    }

    var deleting by remember { mutableStateOf(false) }
    // Kept while Delete is chosen, so going back to Move restores it.
    var destination by remember { mutableStateOf<Category?>(null) }
    val dao = dimeApp().dao
    val repeats by produceState(false, category.id) { value = dao.repeating().any { it.categoryId == category.id } }
    ConfirmationSheet(
        title = title,
        message = if (count == 1) t("%@ has 1 transaction. What should happen to it?", category.name)
        else t("%@ has %lld transactions. What should happen to them?", category.name, count),
        onConfirm = { onDelete(if (deleting) CategoryFate.Delete else CategoryFate.Move(destination?.id)) },
        onDismiss = onDismiss,
        destructiveTitle = t("Delete Category"),
    ) {
        Column(
            Modifier
                .padding(bottom = 14.dp)
                .fillMaxWidth()
                .background(colors.settings, RoundedCornerShape(22.dp))
                .padding(horizontal = 14.dp, vertical = 4.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FateRow(t("Move to"), selected = !deleting, destructive = false, Modifier.weight(1f)) { deleting = false }
                DestinationChip(destination, category.income, moving = !deleting, others) {
                    destination = it
                    deleting = false
                }
            }
            Box(Modifier.padding(start = 34.dp).fillMaxWidth().height(0.5.dp).background(colors.outline))
            FateRow(t(if (count == 1) "Delete it" else "Delete them"), selected = deleting, destructive = true, Modifier.fillMaxWidth()) { deleting = true }
        }
        if (repeats) Text(
            if (deleting) RepeatNote.repeatsStop else RepeatNote.repeatsContinue,
            style = appFont(15), color = colors.subtitleText, modifier = Modifier.padding(bottom = 14.dp),
        )
    }
}

/** One choice: a selection mark and a title, the whole row tappable. */
@Composable
private fun FateRow(title: String, selected: Boolean, destructive: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = modifier
            .heightIn(min = 48.dp)
            .clickable(interactionSource = null, indication = TapHighlight(Dime.colors.primaryText, outset = 10.dp), role = Role.RadioButton, onClick = onClick)
            .semantics { this.selected = selected },
    ) {
        // checkmark.circle.fill, or circle.
        Box(contentAlignment = Alignment.Center, modifier = Modifier.width(22.dp)) {
            if (selected) {
                Box(contentAlignment = Alignment.Center, modifier = Modifier.size(21.dp).background(if (destructive) colors.alertRed else colors.primaryText, CircleShape)) {
                    Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = colors.settings, modifier = Modifier.size(11.dp))
                }
            } else {
                Box(Modifier.size(21.dp).border(1.5.dp, colors.subtitleText.copy(alpha = 0.5f), CircleShape))
            }
        }
        Text(title, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Where the transactions move, styled like the import's category chip; it opens a menu of the choices. */
@Composable
private fun DestinationChip(destination: Category?, income: Boolean, moving: Boolean, others: List<Category>, onPick: (Category?) -> Unit) {
    val colors = Dime.colors
    var open by remember { mutableStateOf(false) }
    val pick: (Category?) -> Unit = {
        open = false
        onPick(it)
    }
    Box {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .widthIn(max = 220.dp)
                .height(36.dp)
                .alpha(if (moving) 1f else 0.4f)
                .background(destination?.let { hexColor(it.colour).copy(alpha = 0.18f) } ?: Color.Transparent, CircleShape)
                .glass(CircleShape)
                .clip(CircleShape)
                .clickable(role = Role.DropdownList) { open = true }
                .padding(horizontal = 12.dp),
        ) {
            if (destination != null) {
                Text(destination.emoji, style = TextStyle(fontSize = 13.sp))
                Text(
                    destination.name,
                    style = appFont(15, FontWeight.SemiBold),
                    color = hexColor(destination.colour),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
            } else {
                Icon(
                    painterResource(if (income) R.drawable.ic_sf_arrow_down_left else R.drawable.ic_sf_arrow_up_right),
                    null,
                    tint = hexColor(UNCATEGORISED_COLOUR),
                    modifier = Modifier.size(13.dp),
                )
                Text(t("No Category"), style = appFont(15, FontWeight.SemiBold), color = colors.primaryText, maxLines = 1)
            }
            Icon(painterResource(R.drawable.ic_sf_chevron_up_chevron_down), null, tint = colors.subtitleText, modifier = Modifier.height(12.dp))
        }

        if (open) GlassPopoverMenu(onDismiss = { open = false }, alignment = Alignment.End, above = true) {
            Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState())) {
                GlassPopoverRow(t("No Category"), { pick(null) }, selected = moving && destination == null)
                if (others.isNotEmpty()) Text(
                    t(if (income) "Income Categories" else "Expense Categories"),
                    style = appFont(13, FontWeight.SemiBold),
                    color = colors.subtitleText,
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 4.dp),
                )
                others.forEach { other ->
                    GlassPopoverRow("${other.emoji} ${other.name}", { pick(other) }, selected = moving && destination?.id == other.id)
                }
            }
        }
    }
}
