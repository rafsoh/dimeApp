package com.rafaelsoh.dime.ui.components

import android.view.WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
import android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
import android.view.WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.TapHighlight
import com.rafaelsoh.dime.ui.theme.appFont

/** Room around the menu for its shadow, which a popup window would otherwise clip. */
private val ShadowRoom = 24.dp

/**
 * iOS `GlassPopoverMenu`: a rounded menu that pops up 10 points below its anchor ([above] it for a control at
 * the bottom of the screen), [alignment] to it. Put [GlassPopoverRow]s in it, or other content with [padding].
 */
@Composable
fun GlassPopoverMenu(
    onDismiss: () -> Unit,
    alignment: Alignment.Horizontal = Alignment.CenterHorizontally,
    above: Boolean = false,
    cornerRadius: Dp = 22.dp,
    padding: PaddingValues = PaddingValues(vertical = 4.dp),
    focusable: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = Dime.colors
    val density = LocalDensity.current
    val position = remember(alignment, above, density) {
        Anchored(alignment, gap = with(density) { 10.dp.roundToPx() }, room = with(density) { ShadowRoom.roundToPx() }, above)
    }
    val shape = RoundedCornerShape(cornerRadius)

    val flags = FLAG_HARDWARE_ACCELERATED or FLAG_WATCH_OUTSIDE_TOUCH or
        (if (focusable) 0 else FLAG_NOT_FOCUSABLE)
    Popup(popupPositionProvider = position, onDismissRequest = onDismiss, properties = PopupProperties(flags = flags)) {
        Column(
            modifier = Modifier
                .padding(ShadowRoom)
                .width(IntrinsicSize.Max)
                .dropShadow(shape, Shadow(radius = 16.dp, color = Color.Black.copy(alpha = if (colors.isDark) 0.3f else 0.12f), offset = DpOffset(0.dp, 6.dp)))
                .glassBackdrop(shape, colors.primaryBackground.copy(alpha = 0.48f), popover = true)
                .border(1.dp, colors.primaryText.copy(alpha = 0.1f), shape)
                .padding(padding),
        ) {
            CompositionLocalProvider(LocalIndication provides TapHighlight(colors.primaryText, corner = 18.dp, outset = (-4).dp)) { content() }
        }
    }
}

/** iOS `GlassPopoverRow`: an optional [icon], a title, an optional detail, and a checkmark when [selected]. */
@Composable
fun GlassPopoverRow(title: String, onClick: () -> Unit, selected: Boolean = false, detail: String? = null, icon: (@Composable () -> Unit)? = null) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .widthIn(min = 220.dp)
            .defaultMinSize(minHeight = 44.dp)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 16.dp),
    ) {
        if (icon != null) Box(Modifier.width(24.dp), contentAlignment = Alignment.Center) { icon() }
        Text(title, style = appFont(18.5.sp, FontWeight.Medium), color = Dime.colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.weight(1f).widthIn(min = 16.dp))
        if (detail != null) Text(detail, style = appFont(18.5.sp), color = Dime.colors.subtitleText, maxLines = 1)
        // iOS: the checkmark is 88% of the title size, semibold.
        Icon(
            painterResource(R.drawable.ic_sf_checkmark),
            contentDescription = null,
            tint = Dime.colors.primaryText,
            modifier = Modifier.size(17.dp).alpha(if (selected) 1f else 0f),
        )
    }
}

private class Anchored(val alignment: Alignment.Horizontal, val gap: Int, val room: Int, val above: Boolean) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val menuWidth = popupContentSize.width - 2 * room
        val x = anchorBounds.left + alignment.align(menuWidth, anchorBounds.width, layoutDirection) - room
        val y = if (above) anchorBounds.top - gap - popupContentSize.height + room else anchorBounds.bottom + gap - room
        return IntOffset(x.coerceIn(-room, (windowSize.width - popupContentSize.width + room).coerceAtLeast(-room)), y)
    }
}

/** A [GlassPopoverRow] icon: [icon] in the subtitle colour at the title's size. */
@Composable
fun PopoverIcon(icon: Int) = Icon(painterResource(icon), contentDescription = null, tint = Dime.colors.subtitleText, modifier = Modifier.size(19.dp))
