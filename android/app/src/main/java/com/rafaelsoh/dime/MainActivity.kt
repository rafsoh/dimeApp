package com.rafaelsoh.dime

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.ui.ProblemSheet
import com.rafaelsoh.dime.ui.home.HomeScreen
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.welcome.WelcomeScreen
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first

class MainActivity : ComponentActivity() {
    private var route by mutableStateOf<Uri?>(null)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        route = intent.data
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Edge to edge with transparent bars, like iOS; screens pad for the insets themselves.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        // Recreated when the language changes, so this follows it.
        Strings.load(assets, resources.configuration.locales[0])
        if (savedInstanceState == null) route = intent.data
        val app = application as DimeApplication
        val settings = app.settings

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { app.catchUp() }
        }

        setContent {
            val scheme by settings.flow(Keys.colourScheme).collectAsStateWithLifecycle(initialValue = 0)

            // The first launch shows onboarding over the app, as iOS's full-screen cover does.
            var welcome by rememberSaveable { mutableStateOf(false) }
            var savingsIntro by rememberSaveable { mutableStateOf(false) }
            LaunchedEffect(Unit) {
                if (settings.takeFirstLaunch()) welcome = true
                else if (route == null && !settings.flow(Keys.savingsIntroSeen).first()) {
                    savingsIntro = true
                    settings.set(Keys.savingsIntroSeen, true)
                }
            }

            DimeTheme(colourScheme = ColourScheme.fromRaw(scheme)) {
                if (welcome) WelcomeScreen(onFinish = { welcome = false }) else HomeScreen(
                    route, onRouted = { route = null },
                    savingsIntro = savingsIntro, onIntroClosed = { savingsIntro = false },
                )
                ProblemSheet()
            }
        }
    }
}
