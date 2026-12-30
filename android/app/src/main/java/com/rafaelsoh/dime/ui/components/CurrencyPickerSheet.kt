package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.domain.Currencies
import com.rafaelsoh.dime.domain.CurrencyOption
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.TapHighlight
import com.rafaelsoh.dime.ui.theme.appFont

/** iOS `CurrencyPickerSheet`: [pinned] currencies, the main one and those used lately, then every currency, with search. */
@Composable
fun CurrencyPickerSheet(selected: String, pinned: List<String>, onSelect: (String) -> Unit, onDismiss: () -> Unit) {
    DimePageSheet(onDismiss) { dismiss ->
        CurrencyPicker(selected, pinned, { onSelect(it); dismiss() }, dismiss)
    }
}

@Composable
internal fun CurrencyPicker(selected: String, pinned: List<String>, onSelect: (String) -> Unit, onClose: () -> Unit) {
    val colors = Dime.colors
    val all = remember(selected) { Currencies.all(selected) }
    val recent = remember(all, pinned) { pinned.distinct().mapNotNull { code -> all.firstOrNull { it.code == code } } }
    val query = rememberTextFieldState()
    val style = appFont(17)

    @Composable
    fun Header(title: String) = Text(
        title,
        style = appFont(13, FontWeight.SemiBold),
        color = colors.subtitleText,
        modifier = Modifier.padding(top = 18.dp, bottom = 4.dp).semantics { heading() },
    )

    @Composable
    fun Option(currency: CurrencyOption) = Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clickable(interactionSource = null, indication = TapHighlight(Dime.colors.primaryText, outset = 10.dp), role = Role.Button) { onSelect(currency.code) }
            .semantics { this.selected = currency.code == selected },
    ) {
        Text(currency.code, style = appFont(17, FontWeight.SemiBold), color = colors.subtitleText, maxLines = 1, modifier = Modifier.widthIn(min = 50.dp))
        Text(currency.name, style = style, color = colors.primaryText, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (currency.code == selected) Icon(painterResource(R.drawable.ic_sf_checkmark), null, tint = colors.primaryText, modifier = Modifier.size(15.dp))
    }

    Column(Modifier.fillMaxSize().padding(start = 20.dp, end = 20.dp, top = 20.dp).imePadding()) {
        SheetHeader(t("Currency"), onClose)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(top = 16.dp).fillMaxWidth().height(44.dp).glass(CircleShape).padding(horizontal = 14.dp),
        ) {
            Icon(painterResource(R.drawable.ic_search), contentDescription = null, tint = colors.subtitleText, modifier = Modifier.size(18.dp))
            BasicTextField(
                state = query,
                textStyle = style.copy(color = colors.primaryText),
                lineLimits = TextFieldLineLimits.SingleLine,
                cursorBrush = SolidColor(colors.primaryText),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                modifier = Modifier.weight(1f),
                decorator = { field ->
                    Box {
                        if (query.text.isEmpty()) Text(t("Search"), style = style, color = colors.subtitleText)
                        field()
                    }
                },
            )
        }
        val shown = Currencies.search(all, query.text.toString())
        LazyColumn(contentPadding = PaddingValues(bottom = 24.dp), modifier = Modifier.weight(1f).navigationBarsPadding()) {
            if (query.text.isBlank() && recent.isNotEmpty()) {
                item { Header(t("Recent")) }
                items(recent, key = { "recent-${it.code}" }) { Option(it) }
            }
            item { Header(t("All Currencies")) }
            items(shown, key = { it.code }) { Option(it) }
        }
    }
}
