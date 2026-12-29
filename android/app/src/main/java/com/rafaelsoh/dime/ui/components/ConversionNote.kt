package com.rafaelsoh.dime.ui.components

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.domain.note
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

/** iOS `ConversionNote`: "2 excluded" under a total that leaves out amounts without an exchange rate. */
@Composable
fun ConversionNote(report: ConversionReport, modifier: Modifier = Modifier) {
    val note = report.note ?: return
    Text(
        note,
        style = appFont(13, FontWeight.Medium),
        color = Dime.colors.subtitleText,
        maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = modifier.semantics {
            contentDescription = t("%lld transactions have no exchange rate yet and are left out", report.excludedCount)
        },
    )
}
