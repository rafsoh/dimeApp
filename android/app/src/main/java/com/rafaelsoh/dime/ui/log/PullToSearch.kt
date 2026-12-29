package com.rafaelsoh.dime.ui.log

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * iOS `PullToSearchModel`: how far the list is pulled down past its top. Letting go once it's [armed] opens search; a
 * fling that reaches the top does nothing. [threshold] is in pixels.
 */
internal class PullToSearch(private val threshold: Float, private val scope: CoroutineScope, private val onArm: () -> Unit, private val onTrigger: () -> Unit) : NestedScrollConnection {
    /** How far the list has moved down, in pixels. */
    var pull by mutableFloatStateOf(0f)
        private set
    var armed by mutableStateOf(false)
        private set
    val progress get() = (pull / threshold).coerceIn(0f, 1f)
    private var settling: Job? = null

    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
        if (source != NestedScrollSource.UserInput || pull <= 0f || available.y >= 0f) return Offset.Zero
        // Pushed back up, the list returns to its top before it scrolls.
        val used = maxOf(available.y, -pull / RESISTANCE)
        moveTo(pull + used * RESISTANCE)
        return Offset(0f, used)
    }

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        if (source != NestedScrollSource.UserInput || available.y <= 0f) return Offset.Zero
        moveTo(pull + available.y * RESISTANCE)
        return Offset(0f, available.y)
    }

    override suspend fun onPreFling(available: Velocity): Velocity {
        if (pull <= 0f) return Velocity.Zero
        val opens = armed
        armed = false
        settling = scope.launch { animate(pull, 0f, animationSpec = spring(stiffness = Spring.StiffnessMediumLow)) { value, _ -> pull = value } }
        if (opens) onTrigger()
        return available
    }

    private fun moveTo(value: Float) {
        settling?.cancel()
        pull = value.coerceIn(0f, threshold * 2)
        val past = pull >= threshold
        if (past && !armed) onArm()
        armed = past
    }

    private companion object {
        /** The list follows the finger at half its speed, as iOS's does past its edge. */
        const val RESISTANCE = 0.5f
    }
}

@Composable
internal fun rememberPullToSearch(onTrigger: () -> Unit): PullToSearch {
    val threshold = with(LocalDensity.current) { 60.dp.toPx() }
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val trigger by rememberUpdatedState(onTrigger)
    return remember(threshold) {
        PullToSearch(threshold, scope, onArm = { haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate) }, onTrigger = { trigger() })
    }
}

/** Moves the list down as it's pulled. */
internal fun Modifier.pullToSearch(pull: PullToSearch) = nestedScroll(pull).graphicsLayer { translationY = pull.pull }

/** Grows the search button as the list is pulled, with a pop once letting go would open search. */
@Composable
internal fun Modifier.pullToSearchScale(pull: PullToSearch): Modifier {
    val pop by animateFloatAsState(if (pull.armed) 1.08f else 1f, spring(dampingRatio = 0.55f, stiffness = 630f), label = "pop")
    return graphicsLayer {
        val scale = (1 + 0.25f * pull.progress) * pop
        scaleX = scale
        scaleY = scale
    }
}
