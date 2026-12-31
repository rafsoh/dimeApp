package com.rafaelsoh.dime.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import com.rafaelsoh.dime.domain.DeleteAction
import com.rafaelsoh.dime.domain.RepeatNote
import com.rafaelsoh.dime.domain.RepeatRole
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.Dime

/**
 * Asks before deleting a transaction. One that repeats offers to keep or stop the repeat, and one that a repeat logged
 * says what happens to the others. [upcoming] is for the payment after one that's logged already, which stays.
 */
@Composable
fun DeleteTransactionSheet(
    title: String,
    role: RepeatRole,
    transfer: Boolean,
    onAction: (DeleteAction) -> Unit,
    onDismiss: () -> Unit,
    upcoming: Boolean = false,
) {
    val colors = Dime.colors
    // The logged payment of an upcoming transfer stays, so nothing leaves its accounts.
    val message = if (upcoming && (transfer || role == RepeatRole.Last)) RepeatNote.laterPaymentsStop else RepeatNote.deleting(role, transfer)
    ConfirmationSheet(title, message, onDismiss) { dismiss ->
        if (role == RepeatRole.Repeating && !transfer) {
            CapsuleButton(t("Delete and Keep Recurring"), Color.White, colors.alertRed) { onAction(DeleteAction.KeepRepeat) }
        }
        when {
            upcoming -> CapsuleButton(t("Stop Recurring"), Color.White, colors.alertRed) { onAction(DeleteAction.StopRepeat) }
            role == RepeatRole.Repeating -> CapsuleButton(t("Delete and Stop Recurring"), Color.White, colors.alertRed) { onAction(DeleteAction.Delete) }
            else -> CapsuleButton(t("Delete"), Color.White, colors.alertRed) { onAction(DeleteAction.Delete) }
        }
        CapsuleButton(t("Cancel"), colors.primaryText, colors.glassTint, dismiss)
    }
}
