package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeColors
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch

/** What iOS 26's glass sheets look like over the dimmed page. */
val DimeColors.sheetBackground: Color get() = primaryText.copy(alpha = 0.07f).compositeOver(primaryBackground)

/** The dimming behind a sheet, as on iOS. */
val SheetScrim = Color.Black.copy(alpha = 0.12f)

/**
 * An iOS 26 sheet that fits its content: a card with large rounded corners, inset from the screen's edges.
 * [content] gets `dismiss`, which slides the sheet away before calling [onDismiss].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DimeSheet(onDismiss: () -> Unit, content: @Composable ColumnScope.(dismiss: () -> Unit) -> Unit) {
    val state = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    val dismiss: () -> Unit = { scope.launch { state.hide() }.invokeOnCompletion { onDismiss() } }
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = state,
        shape = RectangleShape,
        containerColor = Color.Transparent,
        tonalElevation = 0.dp,
        scrimColor = SheetScrim,
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        Column(
            modifier = Modifier
                .padding(start = 8.dp, end = 8.dp, bottom = max(8.dp, bottomInset))
                .clip(RoundedCornerShape(38.dp))
                .background(Dime.colors.sheetBackground),
        ) {
            content(dismiss)
        }
    }
}

/**
 * iOS sheets' header: a close button (a back button with [back]), a centred title (`CategoryEditorTitle`), and an
 * optional trailing button.
 */
@Composable
fun SheetHeader(title: String, onClose: () -> Unit, modifier: Modifier = Modifier, back: Boolean = false, trailing: @Composable () -> Unit = {}) {
    Box(contentAlignment = Alignment.Center, modifier = modifier.fillMaxWidth().height(44.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
            if (back) GlassIconButton(R.drawable.ic_sf_chevron_left, "Back", onClose) else GlassIconButton(R.drawable.ic_sf_xmark, "Close", onClose)
            Spacer(Modifier.weight(1f))
            trailing()
        }
        Text(
            title,
            style = appFont(20, FontWeight.SemiBold),
            color = Dime.colors.primaryText,
            modifier = Modifier.semantics { heading() },
        )
    }
}

/** iOS `GlassIconButton` with a checkmark on a dark circle: a sheet's Done or Save. */
@Composable
fun SheetConfirmButton(contentDescription: String, onClick: () -> Unit) {
    GlassIconButton(
        R.drawable.ic_sf_checkmark,
        contentDescription,
        onClick,
        foreground = Dime.colors.lightIcon,
        tint = Dime.colors.darkBackground,
        iconSize = 20.dp,
    )
}

/**
 * iOS `confirmationSheet`: a title, a message, then Delete over Cancel. A confirmation that isn't [destructive]
 * (an iOS alert's default button) is dark rather than red. [choices] go above the buttons.
 */
@Composable
fun ConfirmationSheet(
    title: String,
    message: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    destructiveTitle: String = "Delete",
    destructive: Boolean = true,
    choices: @Composable ColumnScope.() -> Unit = {},
) {
    val colors = Dime.colors
    DimeSheet(onDismiss) { dismiss ->
        Column(modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 24.dp, bottom = 16.dp)) {
            Text(title, style = appFont(20, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.semantics { heading() })
            Text(message, style = appFont(17), color = colors.subtitleText, modifier = Modifier.padding(top = 6.dp))
            Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(top = 24.dp)) {
                choices()
                if (destructive) CapsuleButton(destructiveTitle, Color.White, colors.alertRed, onConfirm)
                else CapsuleButton(destructiveTitle, colors.lightIcon, colors.darkBackground, onConfirm)
                CapsuleButton("Cancel", colors.primaryText, colors.glassTint, dismiss)
            }
        }
    }
}

@Composable
private fun CapsuleButton(title: String, foreground: Color, tint: Color, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .height(50.dp)
            .glass(CircleShape, tint)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClick = onClick),
    ) {
        Text(title, style = appFont(17, FontWeight.SemiBold), color = foreground)
    }
}
