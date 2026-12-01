package com.rafaelsoh.dime.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeColors
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState

internal val LocalGlassBlurEnabled = staticCompositionLocalOf { true }

private val LocalGlassBackdrop = staticCompositionLocalOf<HazeState?> { null }
private val LocalPopoverBackdrop = staticCompositionLocalOf<HazeState?> { null }

/** Captures the window content for anchored popovers, including the controls near the anchor. */
@Composable
internal fun GlassWindow(content: @Composable () -> Unit) {
    val glass = rememberHazeState(blurEnabled = true)
    val popovers = rememberHazeState(blurEnabled = true)
    CompositionLocalProvider(LocalGlassBackdrop provides glass, LocalPopoverBackdrop provides popovers) {
        Box(Modifier.hazeSource(popovers)) { content() }
    }
}

@Composable
internal fun Modifier.glassSource(): Modifier =
    LocalGlassBackdrop.current?.let { hazeSource(it) } ?: this

val DimeColors.glassTint: Color get() = primaryText.copy(alpha = 0.1f)

@Composable
internal fun Modifier.glassBackdrop(shape: Shape, tint: Color, popover: Boolean = false): Modifier {
    val colors = Dime.colors
    val state = if (popover) LocalPopoverBackdrop.current else LocalGlassBackdrop.current
    val clipped = clip(shape)
    if (state == null) return clipped.background(tint)
    val base = colors.primaryBackground
    val style = HazeStyle(
        backgroundColor = base,
        tints = emptyList(),
        blurRadius = if (popover) 26.dp else 20.dp,
        noiseFactor = 0f,
        fallbackTint = HazeTint(base.copy(alpha = 0.85f)),
    )
    val canBlur = LocalGlassBlurEnabled.current && LocalView.current.isHardwareAccelerated
    return clipped.hazeEffect(state, style) {
        blurEnabled = canBlur
    }.background(tint)
}

@Composable
fun Modifier.glass(shape: Shape, tint: Color = Dime.colors.glassTint): Modifier =
    glassBackdrop(shape, tint).border(0.5.dp, Dime.colors.primaryText.copy(alpha = 0.2f), shape)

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
