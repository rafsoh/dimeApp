package com.rafaelsoh.dime.ui.log

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch

/** iOS `DeleteTransactionAlert`: a sheet that confirms deleting a transaction, or stopping a repeat. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DeleteConfirmation(deletion: Deletion, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val colors = Dime.colors
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun close(then: () -> Unit = {}) = scope.launch { sheet.hide() }.invokeOnCompletion {
        onDismiss()
        then()
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheet, containerColor = colors.primaryBackground, dragHandle = null) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 24.dp, bottom = 16.dp)) {
            Text(
                if (deletion.stopsRepeating) "Stop Recurring?" else "Delete '${deletion.title}'?",
                style = appFont(20, FontWeight.SemiBold),
                color = colors.primaryText,
            )
            Text(
                if (deletion.stopsRepeating) "The transaction will no longer be automatically logged." else "This action cannot be undone.",
                style = appFont(17),
                color = colors.subtitleText,
                modifier = Modifier.padding(top = 6.dp),
            )
            Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(top = 24.dp)) {
                CapsuleButton(if (deletion.stopsRepeating) "Confirm" else "Delete", Color.White, colors.alertRed) { close(onConfirm) }
                CapsuleButton("Cancel", colors.primaryText, colors.glassTint) { close() }
            }
        }
    }
}

@Composable
private fun CapsuleButton(title: String, color: Color, background: Color, onClick: () -> Unit) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .height(50.dp)
            .clip(CircleShape)
            .background(background)
            .clickable(role = Role.Button, onClick = onClick),
    ) {
        Text(title, style = appFont(17, FontWeight.SemiBold), color = color)
    }
}
