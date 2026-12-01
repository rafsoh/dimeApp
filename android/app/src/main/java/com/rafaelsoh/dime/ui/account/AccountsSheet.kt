package com.rafaelsoh.dime.ui.account

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.ConfirmationSheet
import com.rafaelsoh.dime.ui.components.DimeSheet
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.components.glassTint
import com.rafaelsoh.dime.ui.components.SheetHeader
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.launch

@Composable
internal fun AccountsSheet(onDismiss: () -> Unit) {
    val dao = dimeApp().dao
    val accounts by remember(dao) { dao.accounts() }.collectAsStateWithLifecycle(initialValue = emptyList())
    val scope = rememberCoroutineScope()
    var editing by remember { mutableStateOf<Account?>(null) }
    var deleting by remember { mutableStateOf<Account?>(null) }
    var saving by remember { mutableStateOf(false) }

    AccountListSheet(
        accounts = accounts,
        onDismiss = onDismiss,
        onSelect = { editing = it },
        onAdd = { editing = Account(name = "", sortOrder = (accounts.maxOfOrNull { it.sortOrder } ?: 0L) + 1L) },
        onMoveUp = { account ->
            val ordered = accounts.toMutableList()
            val index = ordered.indexOf(account)
            if (index > 1 && !saving) scope.launch {
                saving = true
                try {
                    ordered.add(index - 1, ordered.removeAt(index))
                    dao.reorderAccounts(ordered.drop(1))
                } finally {
                    saving = false
                }
            }
        },
    )

    editing?.let { account ->
        DimeSheet(onDismiss = { editing = null }) { dismiss ->
            var name by remember(account.id) { mutableStateOf(account.name) }
            val duplicate = accounts.any { it.id != account.id && it.name.equals(name.trim(), ignoreCase = true) }
            val existing = accounts.any { it.id == account.id }
            Column(Modifier.fillMaxWidth().imePadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                SheetHeader(t(if (existing) "Edit Account" else "New Account"), dismiss) {
                    GlassIconButton(R.drawable.ic_sf_checkmark, t("Save"), {
                        if (!saving) scope.launch {
                            saving = true
                            try {
                                dao.save(account.copy(name = name.trim()))
                                dismiss()
                            } finally {
                                saving = false
                            }
                        }
                    }, enabled = name.isNotBlank() && !duplicate && !saving)
                }
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text(t("Account Name")) },
                    isError = duplicate,
                    supportingText = if (duplicate) ({ Text(t("Duplicate Name")) }) else null,
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                )
                if (existing && !account.isMain) {
                    Text(
                        t("Delete"),
                        color = Dime.colors.alertRed,
                        modifier = Modifier.clickable(role = Role.Button) { deleting = account }.padding(vertical = 12.dp),
                    )
                }
            }
        }
    }
    deleting?.let { account ->
        val main = accounts.firstOrNull { it.isMain }?.name ?: t("Main")
        ConfirmationSheet(
            title = t("Delete '%@'?", account.name),
            message = t("Its transactions and Quick Add templates move to %@. Its transfers with %@ are deleted, since both sides would be %@.", main, main, main),
            destructiveTitle = t("Delete"),
            onConfirm = {
                deleting = null
                editing = null
                scope.launch { dao.delete(account) }
            },
            onDismiss = { deleting = null },
        )
    }
}

@Composable
internal fun AccountListSheet(
    accounts: List<Account>,
    onDismiss: () -> Unit,
    onSelect: (Account) -> Unit,
    selectedId: String? = null,
    onAdd: (() -> Unit)? = null,
    onMoveUp: ((Account) -> Unit)? = null,
) {
    DimeSheet(onDismiss) { dismiss ->
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SheetHeader(t("Accounts"), dismiss) {
                if (onAdd != null) GlassIconButton(R.drawable.ic_sf_plus, t("New Account"), onAdd)
            }
            LazyColumn(Modifier.fillMaxWidth().heightIn(max = 360.dp)) {
                items(accounts, key = { it.id }) { account ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clickable(role = Role.Button) {
                                onSelect(account)
                                if (onAdd == null) dismiss()
                            }
                            .semantics { if (selectedId != null) selected = account.id == selectedId }
                            .padding(horizontal = 12.dp),
                    ) {
                        Icon(
                            painterResource(R.drawable.ic_sf_banknote),
                            null,
                            Modifier.size(32.dp).background(Dime.colors.glassTint, CircleShape).padding(7.dp),
                            tint = Dime.colors.primaryText,
                        )
                        Text(
                            account.name,
                            style = appFont(17, FontWeight.Medium),
                            color = Dime.colors.primaryText,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (onMoveUp != null && accounts.indexOf(account) > 1) {
                            GlassIconButton(R.drawable.ic_sf_arrow_up, t("Move Earlier"), { onMoveUp(account) })
                        }
                        if (account.id == selectedId) {
                            Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = Dime.colors.primaryText)
                        }
                    }
                }
            }
        }
    }
}
