package com.rafaelsoh.dime.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.ui.theme.hexColor

/** iOS `Uncategorised.colour`: the grey of transactions without a category, and of transfers. */
const val UNCATEGORISED_COLOUR = "#8E8E93"

/**
 * iOS `EmojiLogView`: an emoji on a tile of its category's colour, or [symbol] drawn in that colour. An
 * upcoming ([future]) tile is outlined and faded. [huge] is the large tile of Insights and shared photos.
 */
@Composable
fun CategoryIcon(
    emoji: String,
    colour: String,
    modifier: Modifier = Modifier,
    @DrawableRes symbol: Int? = null,
    future: Boolean = false,
    huge: Boolean = false,
) {
    val color = hexColor(colour)
    val shape = RoundedCornerShape(if (huge) 18.dp else 12.dp)
    Box(
        contentAlignment = Alignment.Center,
        // iOS sizes the tile from a .title3 (or .title) emoji with 8 points around it.
        modifier = modifier
            .size(if (huge) 50.dp else 41.dp)
            .alpha(if (future) 0.6f else 1f)
            .then(
                if (future) Modifier.border(2.dp, color.copy(alpha = 0.73f), shape)
                else Modifier.background(color.copy(alpha = 0.25f), shape),
            ),
    ) {
        if (symbol != null) {
            Icon(painterResource(symbol), contentDescription = null, tint = color, modifier = Modifier.size(if (huge) 23.dp else 18.dp))
        } else {
            BasicText(emoji, style = TextStyle(fontSize = if (huge) 28.sp else 20.sp))
        }
    }
}

/** A transaction's tile: its category's, an arrow when it has none, two arrows for a [transfer], or plus and minus for an [adjustment]. */
@Composable
fun CategoryIcon(
    category: Category?,
    income: Boolean,
    modifier: Modifier = Modifier,
    transfer: Boolean = false,
    adjustment: Boolean = false,
    future: Boolean = false,
    huge: Boolean = false,
) {
    val symbol = when {
        adjustment -> R.drawable.ic_sf_plusminus
        transfer -> R.drawable.ic_sf_arrow_left_arrow_right
        category != null -> null
        income -> R.drawable.ic_sf_arrow_down_left
        else -> R.drawable.ic_sf_arrow_up_right
    }
    val emoji = category?.emoji.takeIf { symbol == null } ?: ""
    val colour = category?.colour.takeIf { symbol == null } ?: UNCATEGORISED_COLOUR
    CategoryIcon(emoji, colour, modifier, symbol, future, huge)
}
