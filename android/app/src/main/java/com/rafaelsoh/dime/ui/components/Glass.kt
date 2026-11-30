package com.rafaelsoh.dime.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeColors
import com.rafaelsoh.dime.ui.theme.appFont

/*
 * iOS 26's Liquid Glass controls (ViewExtension.swift). Glass can't be drawn on Android, so these draw what it looks
 * like over a plain background: its tint and a hairline rim.
 */

/** iOS `Color.glassTint`, what most glass is tinted with. */
val DimeColors.glassTint: Color get() = primaryText.copy(alpha = 0.1f)

/** iOS `glassBackground(in:tint:)`. */
@Composable
fun Modifier.glass(shape: Shape, tint: Color = Dime.colors.glassTint): Modifier =
    background(tint, shape).border(0.5.dp, Dime.colors.primaryText.copy(alpha = 0.2f), shape)

/** iOS `GlassIconButton`: a 44 dp glass circle with an icon. */
@Composable
fun GlassIconButton(
    @DrawableRes icon: Int,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    foreground: Color = Dime.colors.primaryText,
    tint: Color = Dime.colors.glassTint,
    enabled: Boolean = true,
    /** Unspecified uses the icon's own size, which is drawn to match the SF Symbol at body size. */
    iconSize: Dp = Dp.Unspecified,
) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .size(44.dp)
            .glass(CircleShape, tint)
            .clip(CircleShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { this.contentDescription = contentDescription },
    ) {
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = foreground,
            modifier = if (iconSize.isSpecified) Modifier.size(iconSize) else Modifier,
        )
    }
}

/**
 * iOS `GlassPopoverMenu`: a menu 10 dp below the 44 dp button it's placed beside (in a box the button's size),
 * centred under it or, with [alignEnd], lined up with its trailing edge.
 */
@Composable
fun GlassPopoverMenu(
    onDismiss: () -> Unit,
    alignEnd: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = Dime.colors
    val shape = RoundedCornerShape(22.dp)
    // The padding that leaves room for the shadow is taken back off the offset.
    val offset = with(LocalDensity.current) { IntOffset(if (alignEnd) 16.dp.roundToPx() else 0, (44 + 10 - 16).dp.roundToPx()) }
    Popup(
        alignment = if (alignEnd) Alignment.TopEnd else Alignment.TopCenter,
        offset = offset,
        onDismissRequest = onDismiss,
        properties = PopupProperties(focusable = true),
    ) {
        Column(
            content = content,
            modifier = Modifier
                // Room for the shadow, which the popup's window would otherwise cut off.
                .padding(16.dp)
                .shadow(16.dp, shape, ambientColor = Color.Black, spotColor = Color.Black.copy(alpha = if (colors.isDark) 0.3f else 0.12f))
                .background(if (colors.isDark) colors.alwaysDarkBackground else colors.alwaysLightBackground, shape)
                .border(1.dp, colors.primaryText.copy(alpha = 0.1f), shape)
                .padding(vertical = 4.dp)
                .width(IntrinsicSize.Max),
        )
    }
}

/** iOS `GlassPopoverRow`: a title, an optional detail, and a tick when it's the current choice. */
@Composable
fun GlassPopoverRow(title: String, selected: Boolean, onClick: () -> Unit, detail: String? = null) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .widthIn(min = 220.dp)
            .heightIn(min = 44.dp)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 16.dp),
    ) {
        Text(title, style = appFont(18.5.sp, FontWeight.Medium), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.weight(1f).widthIn(min = 16.dp))
        if (detail != null) Text(detail, style = appFont(18.5.sp), color = colors.subtitleText, maxLines = 1)
        Icon(
            painterResource(R.drawable.ic_sf_checkmark),
            contentDescription = null,
            tint = colors.primaryText,
            modifier = Modifier.size(17.dp).alpha(if (selected) 1f else 0f),
        )
    }
}
