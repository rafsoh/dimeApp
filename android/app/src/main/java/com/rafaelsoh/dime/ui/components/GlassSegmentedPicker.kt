package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

/** iOS `GlassSegmentedPicker`: titled segments in a glass capsule, the selected one on a darker capsule. */
@Composable
fun <T> GlassSegmentedPicker(
    selection: T,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    segmentPadding: Dp = 16.dp,
) {
    val colors = Dime.colors
    Row(modifier.glass(CircleShape).padding(4.dp)) {
        options.forEach { (value, title) ->
            val selected = value == selection
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .height(36.dp)
                    .clip(CircleShape)
                    .background(colors.primaryText.copy(alpha = if (selected) 0.18f else 0f))
                    .clickable(role = Role.Tab) { onSelect(value) }
                    .semantics { this.selected = selected }
                    .padding(horizontal = segmentPadding),
            ) {
                BasicText(
                    title,
                    style = appFont(17, FontWeight.SemiBold).copy(color = if (selected) colors.primaryText else colors.subtitleText),
                    maxLines = 1,
                    // iOS shrinks it to 80% before cutting it short.
                    autoSize = TextAutoSize.StepBased(minFontSize = 13.6.sp, maxFontSize = 17.sp, stepSize = 0.5.sp),
                )
            }
        }
    }
}
