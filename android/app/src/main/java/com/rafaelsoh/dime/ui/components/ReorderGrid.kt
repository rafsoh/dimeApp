package com.rafaelsoh.dime.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector2D
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.round
import com.rafaelsoh.dime.t
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** How the cards make room as the dragged one passes (iOS `ReorderState.reflow`). */
private val Reflow = spring<IntOffset>(dampingRatio = 0.86f, stiffness = 385f)

/**
 * A grid of cards that can be reordered (iOS `Reordering.swift`): hold a card, then drag it to a new spot. The cards
 * around it make room as it moves, and it settles into its new spot when let go, which calls [onReorder] with every
 * item in its new order. Screen readers get Move Earlier and Move Later instead.
 *
 * [scroll] is the page's scrolling, which moves along while a card is held within [topEdge] or [bottomEdge] of the
 * window's top or bottom. Taps and scrolling are untouched.
 */
@Composable
fun <T> ReorderGrid(
    items: List<T>,
    id: (T) -> String,
    columns: Int,
    onReorder: (List<T>) -> Unit,
    modifier: Modifier = Modifier,
    spacing: Dp = 12.dp,
    scroll: ScrollState? = null,
    topEdge: Dp = 80.dp,
    bottomEdge: Dp = 80.dp,
    content: @Composable (T) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val state = remember { ReorderState(scope) }
    val byId = items.associateBy(id)
    val ids = items.map(id)
    val shown = state.arranged(ids)
    val reorder by rememberUpdatedState { order: List<String> -> onReorder(order.mapNotNull { byId[it] }) }
    val windowHeight by rememberUpdatedState(LocalWindowInfo.current.containerSize.height)

    // The order dropped stays until the page's own order catches up with it, or it turns out it won't.
    LaunchedEffect(state.dropped, ids) {
        val dropped = state.dropped ?: return@LaunchedEffect
        if (dropped != ids) delay(1_500)
        state.dropped = null
    }

    LaunchedEffect(state.lifted != null) {
        if (state.lifted == null || scroll == null) return@LaunchedEffect
        while (true) {
            withFrameNanos { }
            val y = state.fingerInWindow ?: continue
            val top = topEdge.value * state.density
            val bottom = windowHeight - bottomEdge.value * state.density
            val edge = 80 * state.density
            val depth = when {
                y < top + edge -> -(top + edge - y) / edge
                y > bottom - edge -> (y - (bottom - edge)) / edge
                else -> 0f
            }.coerceIn(-1f, 1f)
            if (depth == 0f) continue
            // The page moves under the finger, so the finger moves over the cards.
            val moved = scroll.dispatchRawDelta(depth * 12 * state.density)
            if (moved != 0f && state.moveTo(state.finger + Offset(0f, moved))) haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        }
    }

    Layout(
        modifier = modifier
            .onGloballyPositioned { state.coordinates = it }
            // Letting go of a held card isn't a tap on it.
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (state.lifted != null) event.changes.forEach { if (it.changedToUp()) it.consume() }
                    }
                }
            }
            .pointerInput(Unit) {
                val drop = { state.drop { reorder(it) } }
                detectDragGesturesAfterLongPress(
                    onDragStart = { if (state.lift(it)) haptics.performHapticFeedback(HapticFeedbackType.LongPress) },
                    onDragEnd = drop,
                    onDragCancel = drop,
                    onDrag = { change, _ ->
                        if (state.lifted != null) {
                            change.consume()
                            if (state.moveTo(change.position)) haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        }
                    },
                )
            },
        content = {
            shown.forEachIndexed { index, itemId ->
                val item = byId[itemId] ?: return@forEachIndexed
                key(itemId) {
                    val scale by animateFloatAsState(if (state.lifted == itemId) 1.03f else 1f)
                    fun step(by: Int): Boolean {
                        val order = state.step(shown, index, by) ?: return false
                        reorder(order)
                        return true
                    }
                    Box(
                        propagateMinConstraints = true,
                        modifier = Modifier
                            .graphicsLayer {
                                scaleX = scale
                                scaleY = scale
                            }
                            .semantics {
                                customActions = listOfNotNull(
                                    CustomAccessibilityAction(t("Move Earlier")) { step(-1) }.takeIf { index > 0 },
                                    CustomAccessibilityAction(t("Move Later")) { step(1) }.takeIf { index < shown.lastIndex },
                                )
                            },
                    ) { content(item) }
                }
            }
        },
    ) { measurables, constraints ->
        val gap = spacing.roundToPx()
        val width = constraints.maxWidth
        val cell = ((width - gap * (columns - 1)) / columns).coerceAtLeast(0)
        val cards = measurables.map { it.measure(Constraints(minWidth = cell, maxWidth = cell)) }
        val slots = ArrayList<IntRect>(cards.size)
        var y = 0
        cards.chunked(columns).forEachIndexed { row, line ->
            if (row > 0) y += gap
            line.forEachIndexed { column, card ->
                val start = column * (cell + gap)
                val x = if (layoutDirection == LayoutDirection.Rtl) width - start - cell else start
                slots += IntRect(IntOffset(x, y), IntSize(card.width, card.height))
            }
            y += line.maxOf { it.height }
        }
        state.density = density
        state.slots = shown.zip(slots)
        layout(width, y) {
            cards.forEachIndexed { index, card ->
                val itemId = shown[index]
                val lifted = state.liftedPosition(itemId)
                card.place(lifted ?: state.position(itemId, slots[index].topLeft), zIndex = if (lifted != null) 1f else 0f)
            }
        }
    }
}

private class ReorderState(private val scope: CoroutineScope) {
    /** The card under the finger. */
    var lifted by mutableStateOf<String?>(null)
        private set
    /** The order the drag has the cards in. */
    private var order by mutableStateOf<List<String>?>(null)
    /** The order just dropped, shown until the page has it too. */
    var dropped by mutableStateOf<List<String>?>(null)
    var finger by mutableStateOf(Offset.Zero)
        private set
    private var grab = Offset.Zero
    /** Where a dropped card is on its way to its spot. */
    private var landing by mutableStateOf<Animatable<IntOffset, AnimationVector2D>?>(null)
    /** The card last under the finger, so a card moves once each time the finger reaches it. */
    private var lastHit: String? = null
    private val positions = HashMap<String, Pair<IntOffset, Animatable<IntOffset, AnimationVector2D>>>()

    // From the last layout.
    var slots: List<Pair<String, IntRect>> = emptyList()
    var density = 1f
    var coordinates: LayoutCoordinates? = null

    val fingerInWindow get() = coordinates?.takeIf { it.isAttached }?.let { it.positionInWindow().y + finger.y }

    fun arranged(ids: List<String>): List<String> {
        val order = order ?: dropped ?: return ids
        val known = ids.toSet()
        return order.filter { it in known } + ids.filter { it !in order }
    }

    private fun hit(point: Offset) = slots.firstOrNull { it.second.contains(point.round()) }

    fun lift(at: Offset): Boolean {
        if (lifted != null) return false
        val (id, slot) = hit(at) ?: return false
        finger = at
        grab = at - Offset(slot.left.toFloat(), slot.top.toFloat())
        lastHit = id
        order = slots.map { it.first }
        lifted = id
        return true
    }

    /** Moves the held card to the spot of the card under the finger. True when it took one. */
    fun moveTo(point: Offset): Boolean {
        val id = lifted ?: return false
        if (landing != null) return false
        finger = point
        val current = order ?: return false
        val hit = hit(point)?.first
        if (hit == lastHit) return false
        lastHit = hit
        if (hit == null || hit == id || hit !in current) return false
        order = current.toMutableList().apply {
            val to = indexOf(hit)
            remove(id)
            add(to, id)
        }
        return true
    }

    fun drop(commit: (List<String>) -> Unit) {
        val id = lifted ?: return
        if (landing != null) return
        val final = order ?: return
        val from = (finger - grab).round()
        val card = Animatable(from, IntOffset.VectorConverter)
        landing = card
        commit(final)
        scope.launch {
            // The last move may not be laid out yet.
            withFrameNanos { }
            slots.firstOrNull { it.first == id }?.let { (_, slot) ->
                card.animateTo(slot.topLeft, Reflow)
                positions[id] = slot.topLeft to Animatable(slot.topLeft, IntOffset.VectorConverter)
            }
            dropped = final
            order = null
            lifted = null
            landing = null
        }
    }

    /** The order with the card at [index] moved [by] a spot, for screen readers. */
    fun step(shown: List<String>, index: Int, by: Int): List<String>? {
        val to = index + by
        if (lifted != null || to !in shown.indices) return null
        return shown.toMutableList().apply { add(to, removeAt(index)) }.also { dropped = it }
    }

    fun liftedPosition(id: String): IntOffset? = if (id != lifted) null else landing?.value ?: (finger - grab).round()

    /** Where to draw a card whose spot is [target]: on its way there while cards are being reordered, else there. */
    fun position(id: String, target: IntOffset): IntOffset {
        val (old, card) = positions[id] ?: (null to null)
        if (card != null && old == target) return card.value
        if (card == null || (lifted == null && dropped == null)) {
            positions[id] = target to Animatable(target, IntOffset.VectorConverter)
            return target
        }
        positions[id] = target to card
        scope.launch { card.animateTo(target, Reflow) }
        return card.value
    }
}
