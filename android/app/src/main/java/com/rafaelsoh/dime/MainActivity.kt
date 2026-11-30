package com.rafaelsoh.dime

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.ui.home.HomeScreen
import com.rafaelsoh.dime.ui.theme.AppFont
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Edge to edge with transparent bars, like iOS; screens pad for the insets themselves.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        val settings = (application as DimeApplication).settings

        setContent {
            val scheme by settings.flow(Keys.colourScheme).collectAsStateWithLifecycle(initialValue = 0)
            val font by settings.flow(Keys.appFont).collectAsStateWithLifecycle(initialValue = 0)

            DimeTheme(colourScheme = ColourScheme.fromRaw(scheme), font = AppFont.fromRaw(font)) {
                HomeScreen()
            }
        }
    }
}
