package com.rafaelsoh.dime.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeColors
import com.rafaelsoh.dime.ui.theme.appFont

/** iOS `Color.glassTint`, the fill of Liquid Glass controls; Android draws it flat. */
val DimeColors.glassTint: Color get() = primaryText.copy(alpha = 0.1f)

/** iOS `GlassCapsuleButton`: a title and a trailing symbol in a 44-point glass capsule. */
@Composable
fun GlassCapsuleButton(
    title: String,
    @DrawableRes trailingIcon: Int,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    style: TextStyle = appFont(17, FontWeight.Medium),
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .height(44.dp)
            .clip(CircleShape)
            .background(Dime.colors.glassTint)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp),
    ) {
        Text(title, style = style, color = Dime.colors.primaryText, maxLines = 1)
        // The symbol is .subheadline semibold.
        Icon(painterResource(trailingIcon), contentDescription = null, tint = Dime.colors.subtitleText, modifier = Modifier.size(14.dp))
    }
}
