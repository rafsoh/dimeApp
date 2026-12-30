package com.rafaelsoh.dime.ui.settings

import androidx.annotation.DrawableRes
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.ui.components.headerFade
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.TapHighlight
import com.rafaelsoh.dime.ui.theme.appFont
import java.util.Locale

/*
 * The Settings pages' style (iOS SettingsSubviewModifier.swift): rows 48 points tall in rounded sections, inset 16
 * from the screen and 14 inside, with uppercase headers and footnote footers.
 */

internal val RowHeight = 48.dp
internal val PageInset = 16.dp
internal val RowInset = 14.dp
internal val SectionSpacing = 25.dp

/** The header bar: 20 points below the status bar, 44 tall. */
internal val HeaderBar = 20.dp + 44.dp

/** iOS Settings icons' colours ("Settings Colours" 100–130), the same in light and dark. */
internal object IconColours {
    val blue = Color(0xFF279AF4) // 100, 115
    val green = Color(0xFF6FD298) // 103
    val purple = Color(0xFF8E94F2) // 105
    val red = Color(0xFFFE6663) // 104
    val leaf = Color(0xFF86CD82) // 106
    val salmon = Color(0xFFDF928E) // 107
    val teal = Color(0xFF158AB1) // 108
    val orange = Color(0xFFF39B6D) // 109
    val indigo = Color(0xFF6A7CF9) // 110
    val sage = Color(0xFF6A8E7F) // 112
    val plum = Color(0xFFB1638B) // 113
    val pink = Color(0xFFFF78A3) // 114
    val mint = Color(0xFF7ED99A) // 122
    val coral = Color(0xFFFF6B6B) // 123
    val moss = Color(0xFF7EA172) // 124
    val sky = Color(0xFF77B6F1) // 125
    val gold = Color(0xFFFDD011) // 126
    val crimson = Color(0xFFF73C60) // 127
    val cyan = Color(0xFF23CAFF) // 128
    val rose = Color(0xFFF7717D) // 129
}

/** The iOS toggle's tint, `.green`. */
private val ToggleOn get() = Color(0xFF34C759)
private val ToggleOnDark get() = Color(0xFF30D158)

/** A pushed Settings page: the back button and title over the page's sections, scrolling clear of the tab bar. */
@Composable
internal fun SettingsPage(
    title: String,
    onBack: () -> Unit,
    scroll: ScrollState = rememberScrollState(),
    content: @Composable ColumnScope.() -> Unit,
) {
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    PageHeader(topEdge + HeaderBar, { SheetHeader(title, onBack, back = true) }) {
        Column(
            content = content,
            modifier = Modifier
                .fillMaxSize()
                .glassSource()
                .verticalScroll(scroll)
                .pageColumn()
                .padding(start = PageInset, end = PageInset, top = topEdge + HeaderBar + 12.dp, bottom = tabBarClearance()),
        )
    }
}

/** A page under a header of [height], which fades into what scrolls under it (iOS `tabHeader`). */
@Composable
internal fun PageHeader(height: Dp, header: @Composable () -> Unit, content: @Composable () -> Unit) {
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    Box(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        content()
        Column(Modifier.fillMaxWidth().headerFade()) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .pageColumn()
                    .fillMaxWidth()
                    .height(height)
                    .padding(start = 20.dp, end = 20.dp, top = topEdge + 20.dp),
            ) { header() }
        }
    }
}

@Composable
internal fun SectionHeader(title: String, modifier: Modifier = Modifier, trailing: @Composable RowScope.() -> Unit = {}) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = modifier.fillMaxWidth().padding(start = RowInset, end = RowInset, bottom = 7.dp)) {
        Text(
            title.uppercase(Locale.getDefault()),
            style = appFont(15, FontWeight.SemiBold),
            color = Dime.colors.subtitleText,
            modifier = Modifier.weight(1f).semantics { heading() },
        )
        trailing()
    }
}

/** A section's rounded background, its rows inset 14 points (iOS `settingsSectionRows`). */
@Composable
internal fun Section(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier
            .fillMaxWidth()
            .background(Dime.colors.settings, RoundedCornerShape(22.dp))
            .padding(horizontal = RowInset, vertical = 4.dp),
    ) {
        // Reaches past the rows' text to just inside the card.
        CompositionLocalProvider(LocalIndication provides TapHighlight(Dime.colors.primaryText, corner = 18.dp, outset = RowInset - 4.dp)) { content() }
    }
}

@Composable
internal fun SectionFooter(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = appFont(13, FontWeight.Medium),
        color = Dime.colors.subtitleText,
        modifier = modifier.fillMaxWidth().padding(start = RowInset, end = RowInset, top = 10.dp),
    )
}

/** iOS `Divider` along a row's bottom edge. */
@Composable
internal fun Modifier.divider(shown: Boolean = true): Modifier {
    if (!shown) return this
    val color = if (Dime.colors.isDark) Color(0x99545458) else Color(0x4A3C3C43)
    return drawBehind { drawLine(color, Offset(0f, size.height), Offset(size.width, size.height), strokeWidth = 1f) }
}

/** iOS `SettingsRowView`'s 30-point coloured square with a white symbol. */
@Composable
internal fun SettingsIcon(@DrawableRes icon: Int, colour: Color, badge: Shape? = null) {
    Box(contentAlignment = Alignment.Center, modifier = Modifier.size(30.dp).background(colour, RoundedCornerShape(8.dp))) {
        if (badge == null) {
            Icon(painterResource(icon), contentDescription = null, tint = Color.White)
        } else {
            // A ".square.fill" or ".circle.fill" symbol: the symbol in the square's colour, cut out of a white badge.
            Box(contentAlignment = Alignment.Center, modifier = Modifier.size(if (badge == CircleShape) 20.dp else 18.dp).background(Color.White, badge)) {
                Icon(painterResource(icon), contentDescription = null, tint = colour, modifier = Modifier.size(10.dp))
            }
        }
    }
}

/** iOS `SettingsRowView`: icon, title, an optional value, and a chevron. */
@Composable
internal fun SettingsRow(
    @DrawableRes icon: Int,
    colour: Color,
    title: String,
    onClick: () -> Unit,
    value: String? = null,
    badge: Shape? = null,
) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).clickable(role = Role.Button, onClick = onClick),
    ) {
        SettingsIcon(icon, colour, badge)
        Text(title, style = appFont(17, FontWeight.Medium), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (value != null) Text(value, style = appFont(17), color = colors.darkIcon.copy(alpha = 0.6f), maxLines = 1, modifier = Modifier.offset(x = 5.dp))
        // .subheadline
        Icon(painterResource(R.drawable.ic_sf_chevron_right), contentDescription = null, tint = colors.darkIcon.copy(alpha = 0.6f), modifier = Modifier.size(8.dp, 14.dp))
    }
}

/** iOS Settings' `ToggleRow`: icon, title and a toggle. */
@Composable
internal fun SettingsToggleRow(@DrawableRes icon: Int, colour: Color, title: String, checked: Boolean, onChange: (Boolean) -> Unit, badge: Shape? = null) {
    ToggleRow(title, checked, onChange, FontWeight.Medium) { SettingsIcon(icon, colour, badge) }
}

/** A title and an iOS toggle; the whole row toggles it. */
@Composable
internal fun ToggleRow(title: String, checked: Boolean, onChange: (Boolean) -> Unit, weight: FontWeight = FontWeight.Normal, modifier: Modifier = Modifier, icon: @Composable () -> Unit = {}) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        modifier = modifier.fillMaxWidth().heightIn(min = RowHeight).toggleable(checked, role = Role.Switch, onValueChange = onChange),
    ) {
        icon()
        Text(title, style = appFont(17, weight), color = Dime.colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Toggle(checked)
    }
}

/** iOS 26's toggle: a 63 by 28 point track with a 38 by 24 point thumb. */
@Composable
internal fun Toggle(checked: Boolean) {
    val colors = Dime.colors
    val on = if (colors.isDark) ToggleOnDark else ToggleOn
    val off = if (colors.isDark) Color(0xFF5A5A5E) else Color(0xFFC2C2C4)
    val track by animateColorAsState(if (checked) on else off, label = "track")
    val thumb by animateDpAsState(if (checked) 63.dp - 38.dp - 2.dp else 2.dp, label = "thumb")
    Box(contentAlignment = Alignment.CenterStart, modifier = Modifier.size(63.dp, 28.dp).background(track, CircleShape)) {
        Box(Modifier.offset(x = thumb).size(38.dp, 24.dp).background(Color.White, CircleShape))
    }
}

/** A choice on a picker page: its title, and a checkmark when [selected]. */
@Composable
internal fun OptionRow(title: String, selected: Boolean, onClick: () -> Unit, divider: Boolean, leading: @Composable RowScope.() -> Unit = {}, trailing: @Composable RowScope.() -> Unit = {}) {
    val colors = Dime.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = RowHeight)
            .divider(divider)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected },
    ) {
        leading()
        Text(title, style = appFont(17), color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        trailing()
        if (selected) Icon(painterResource(R.drawable.ic_sf_checkmark), contentDescription = null, tint = colors.darkIcon.copy(alpha = 0.6f), modifier = Modifier.size(14.dp))
    }
}

/** A row that's a button, in the body font (iOS "Back Up Now", "Refresh Rates"). */
@Composable
internal fun ButtonRow(title: String, onClick: () -> Unit, enabled: Boolean = true, color: Color = Dime.colors.primaryText, divider: Boolean = false, trailing: @Composable () -> Unit = {}) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).divider(divider).clickable(enabled = enabled, role = Role.Button, onClick = onClick),
    ) {
        Text(title, style = appFont(17), color = color, modifier = Modifier.weight(1f))
        trailing()
    }
}

/** A title and its value, as on Exchange Rates. */
@Composable
internal fun ValueRow(title: String, value: String, divider: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().heightIn(min = RowHeight).divider(divider)) {
        Text(title, style = appFont(17), color = Dime.colors.primaryText)
        Spacer(Modifier.weight(1f).size(8.dp))
        Text(value, style = appFont(17), color = Dime.colors.subtitleText, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
