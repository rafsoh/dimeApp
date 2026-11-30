package com.rafaelsoh.dime.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.theme.Dime

/**
 * iOS `CustomTabBar`: Log, Insights, a capsule add button, Budget, Settings, over a fade to the background.
 */
@Composable
fun CustomTabBar(
    currentTab: Tab,
    onSelect: (Tab) -> Unit,
    onAdd: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Dime.colors
    val haptics = LocalHapticFeedback.current

    Box(
        modifier = modifier
            .fillMaxWidth()
            .background(
                Brush.verticalGradient(
                    0f to colors.primaryBackground.copy(alpha = 0f),
                    0.45f to colors.primaryBackground.copy(alpha = 0.85f),
                    1f to colors.primaryBackground,
                ),
            )
            // Swallows taps so they don't reach the list behind the bar.
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {},
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 30.dp)
                .padding(horizontal = 15.dp)
                .padding(bottom = bottomPadding()),
        ) {
            TabButton(Tab.Log, currentTab, onSelect)
            TabButton(Tab.Insights, currentTab, onSelect)

            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .padding(15.dp)
                    .size(width = 65.dp, height = 38.dp)
                    .clip(CircleShape)
                    .background(colors.darkBackground)
                    .clickable(role = Role.Button) {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onAdd()
                    }
                    .semantics { contentDescription = "Add New Transaction" },
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_plus_bold),
                    contentDescription = null,
                    tint = colors.lightIcon,
                    modifier = Modifier.size(20.dp),
                )
            }

            TabButton(Tab.Budget, currentTab, onSelect)
            TabButton(Tab.Settings, currentTab, onSelect)
        }
    }
}

@Composable
private fun RowScope.TabButton(tab: Tab, currentTab: Tab, onSelect: (Tab) -> Unit) {
    val selected = tab == currentTab
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .weight(1f)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Tab,
            ) { onSelect(tab) }
            .semantics {
                contentDescription = "${tab.title} tab"
                this.selected = selected
            },
    ) {
        Icon(
            painter = painterResource(tab.icon),
            contentDescription = null,
            tint = if (selected) Dime.colors.darkIcon else Dime.colors.greyIcon,
            modifier = Modifier.size(28.dp),
        )
    }
}

/** iOS pads `bottomEdge - 10`, with 15 for `bottomEdge` where there's no home indicator. */
@Composable
private fun bottomPadding(): Dp {
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    return max(0.dp, (if (bottomInset == 0.dp) 15.dp else bottomInset) - 10.dp)
}

/**
 * How far a tab's list pads its bottom to scroll clear of the tab bar (iOS `tabBarClearance`): the bar's
 * height and 24 more.
 */
@Composable
fun tabBarClearance(): Dp = 30.dp + 15.dp + 38.dp + 15.dp + bottomPadding() + 24.dp
