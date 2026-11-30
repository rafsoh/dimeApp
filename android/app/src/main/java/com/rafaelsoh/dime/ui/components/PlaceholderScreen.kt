package com.rafaelsoh.dime.ui.components

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

/** Stands in for a screen that hasn't been ported yet. */
@Composable
fun PlaceholderScreen(title: String) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(horizontal = 20.dp, vertical = 10.dp),
    ) {
        Text(title, style = appFont(20, FontWeight.SemiBold), color = Dime.colors.primaryText)
        Text("Not ported yet", style = appFont(15), color = Dime.colors.subtitleText, modifier = Modifier.padding(top = 8.dp))
    }
}
