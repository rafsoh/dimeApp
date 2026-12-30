package com.rafaelsoh.dime.ui.transaction

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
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
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.category.CategoriesSheet
import com.rafaelsoh.dime.ui.category.NewCategorySheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.glass
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import com.rafaelsoh.dime.ui.theme.hexColor
import com.rafaelsoh.dime.ui.theme.labelHighlight

/** iOS `Category.tokenColour`: income categories are always green. */
@Composable
private fun Category.tokenColour(): Color = if (income) Dime.colors.incomeGreen else hexColor(colour)

/** iOS `CategoryToken`: the category's emoji and name in its colour, or a grey "Category" to pick one. */
@Composable
internal fun CategoryToken(category: Category?, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Text(
        text = category?.let { "${it.emoji} ${it.name}" } ?: "Category",
        style = appFont(17, FontWeight.SemiBold),
        color = category?.tokenColour() ?: Dime.colors.subtitleText.copy(alpha = 0.6f),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .clickable(interactionSource = null, indication = labelHighlight(), role = Role.Button, onClick = onClick)
            .semantics { contentDescription = category?.let { "Category, ${it.name}" } ?: "Choose category" }
            .padding(vertical = 11.dp, horizontal = 4.dp),
    )
}

/**
 * iOS `CategoryPickerSheet` with a None tile: the kind's categories as tinted tiles, three to a row. The pencil
 * opens the categories page.
 */
@Composable
internal fun CategoryPickerSheet(
    categories: List<Category>,
    selected: Category?,
    income: Boolean,
    onSelect: (Category?) -> Unit,
    onDismiss: () -> Unit,
    allowsEditing: Boolean = true,
) {
    DimeSheet(onDismiss) { dismiss ->
        CategoryPicker(categories, selected, income, onSelect = { onSelect(it); dismiss() }, onClose = dismiss, allowsEditing = allowsEditing)
    }
}

/** The sheet's content, apart from the sheet. */
@Composable
internal fun CategoryPicker(
    categories: List<Category>,
    selected: Category?,
    income: Boolean,
    onSelect: (Category?) -> Unit,
    onClose: () -> Unit,
    allowsEditing: Boolean = true,
) {
    val colors = Dime.colors
    // iOS's pencil opens the categories page; New Category, when there are none, opens the editor.
    var editing by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    if (editing) CategoriesSheet(income, onDismiss = { editing = false })
    if (adding) NewCategorySheet(income, onDismiss = { adding = false })

    SheetHeader(
        if (income) "Income Category" else "Expense Category",
        onClose,
        Modifier.padding(start = 20.dp, end = 20.dp, top = 20.dp),
    ) {
        if (allowsEditing) GlassIconButton(R.drawable.ic_sf_pencil, t("Edit Categories"), { editing = true })
    }
    if (categories.isEmpty()) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.fillMaxWidth().padding(20.dp),
        ) {
            Text(
                t(if (income) "no_income_categories" else "no_expense_categories"),
                style = appFont(17, FontWeight.Medium),
                color = colors.subtitleText,
                textAlign = TextAlign.Center,
            )
            // iOS `NewCategoryCapsule`.
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier
                    .height(44.dp)
                    .glass(CircleShape)
                    .clip(CircleShape)
                    .clickable(role = Role.Button) { adding = true }
                    .padding(horizontal = 18.dp),
            ) {
                Icon(painterResource(R.drawable.ic_sf_plus), null, tint = colors.primaryText, modifier = Modifier.size(15.dp))
                Text(t("New Category"), style = appFont(17, FontWeight.SemiBold), color = colors.primaryText)
            }
        }
        return
    }

    Column(
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .verticalScroll(rememberScrollState())
            .padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 16.dp),
    ) {
        // None comes first.
        (listOf(null) + categories).chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                row.forEach { category ->
                    Box(Modifier.weight(1f)) {
                        if (category == null) {
                            PickerTile("None", hexColor("#8E8E93"), selected == null, "No Category", { onSelect(null) }) {
                                Icon(
                                    painterResource(R.drawable.ic_sf_arrow_up_right),
                                    contentDescription = null,
                                    tint = colors.primaryText,
                                    // arrow.down.left for income.
                                    modifier = Modifier.rotate(if (income) 180f else 0f),
                                )
                            }
                        } else {
                            PickerTile(category.name, category.tokenColour(), category.id == selected?.id, category.name, { onSelect(category) }) {
                                // Emoji in the system font, at iOS title2.
                                Text(category.emoji, style = TextStyle(fontSize = 22.sp))
                            }
                        }
                    }
                }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/**
 * iOS `PickerTile`: an icon over a name on a tinted rounded rectangle, filled more and outlined when selected, or, when
 * it [inverts], filled dark with light text.
 */
@Composable
internal fun PickerTile(
    name: String,
    tint: Color,
    selected: Boolean,
    contentDescription: String,
    onClick: () -> Unit,
    fill: Float = 0.25f,
    selectedFill: Float = 0.45f,
    inverts: Boolean = false,
    icon: @Composable () -> Unit,
) {
    val shape = RoundedCornerShape(18.dp)
    val inverted = selected && inverts
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 84.dp)
            .clip(shape)
            .background(if (inverted) Dime.colors.darkBackground else tint.copy(alpha = if (selected) selectedFill else fill))
            .then(if (selected && !inverts) Modifier.border(2.dp, tint, shape) else Modifier)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics {
                this.contentDescription = contentDescription
                this.selected = selected
            }
            .padding(horizontal = 8.dp),
    ) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.height(28.dp)) { icon() }
        BasicText(
            name,
            style = appFont(15, FontWeight.SemiBold).copy(color = if (inverted) Dime.colors.lightIcon else Dime.colors.primaryText),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            // iOS shrinks it to 80% before cutting it short.
            autoSize = TextAutoSize.StepBased(minFontSize = 12.sp, maxFontSize = 15.sp, stepSize = 0.5.sp),
        )
    }
}

/** iOS `NewPickerTile`: the dashed New tile that ends a picker's tiles. */
@Composable
internal fun NewPickerTile(contentDescription: String, onClick: () -> Unit) {
    val colour = Dime.colors.subtitleText
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 84.dp)
            .clip(RoundedCornerShape(18.dp))
            .drawBehind {
                val width = 1.5.dp.toPx()
                drawRoundRect(
                    colour.copy(alpha = 0.4f),
                    Offset(width / 2, width / 2),
                    Size(size.width - width, size.height - width),
                    CornerRadius(18.dp.toPx() - width / 2),
                    Stroke(width, pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx()))),
                )
            }
            .clickable(role = Role.Button, onClick = onClick)
            .clearAndSetSemantics { this.contentDescription = contentDescription }
            .padding(horizontal = 8.dp),
    ) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.height(28.dp)) {
            Icon(painterResource(R.drawable.ic_sf_plus), contentDescription = null, tint = colour, modifier = Modifier.size(20.dp))
        }
        Text(t("New"), style = appFont(15, FontWeight.SemiBold), color = colour, maxLines = 1)
    }
}
