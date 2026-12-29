package com.rafaelsoh.dime

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.ui.AppLockControl
import com.rafaelsoh.dime.ui.Authenticator
import com.rafaelsoh.dime.ui.LocalAppLock
import com.rafaelsoh.dime.ui.LockScreen
import com.rafaelsoh.dime.ui.ProblemSheet
import com.rafaelsoh.dime.ui.hideFromRecents
import com.rafaelsoh.dime.ui.home.HomeScreen
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.Dime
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

        val lock = app.appLock
        val control = AppLockControl(settings, lock, Authenticator(this, lock))

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) { app.catchUp() }
        }

        setContent {
            // Nothing shows until the settings are read, so neither the wrong theme nor a locked log flashes up first.
            // The bars' sizes are asked for right away: they come a frame later, and would nudge the first page down.
            WindowInsets.systemBars.asPaddingValues()
            val values by settings.all.collectAsStateWithLifecycle(initialValue = null)
            val shown = values ?: return@setContent
            val lockEnabled = shown[Keys.appLockEnabled]
            val grace = shown[Keys.appLockGracePeriod]
            LaunchedEffect(lockEnabled, grace) {
                lock.update(lockEnabled, grace)
                hideFromRecents(lockEnabled)
            }
            // What's locked at the start isn't drawn at all until it's unlocked; later locks only cover it.
            var opened by remember { mutableStateOf(false) }
            if (!lock.locked) opened = true

            // The first launch shows onboarding in place of the app, as on iOS; null until that's known.
            var welcome by rememberSaveable { mutableStateOf<Boolean?>(null) }
            var savingsIntro by rememberSaveable { mutableStateOf(false) }
            LaunchedEffect(Unit) {
                if (welcome != null) return@LaunchedEffect
                welcome = settings.takeFirstLaunch()
                if (welcome == false && route == null && !settings.flow(Keys.savingsIntroSeen).first()) {
                    savingsIntro = true
                    settings.set(Keys.savingsIntroSeen, true)
                }
            }

            DimeTheme(colourScheme = ColourScheme.fromRaw(shown[Keys.colourScheme])) {
                Box(Modifier.fillMaxSize().background(Dime.colors.primaryBackground))
                CompositionLocalProvider(LocalAppLock provides control) {
                    // Onboarding fades into the home screen, as on iOS. Any other start just shows it.
                    if (opened) AnimatedContent(
                        welcome,
                        transitionSpec = { if (initialState == true) fadeIn(tween(300)) togetherWith fadeOut(tween(300)) using null else EnterTransition.None togetherWith ExitTransition.None using null },
                        label = "start",
                    ) {
                        when (it) {
                            true -> WelcomeScreen(onFinish = { welcome = false })
                            false -> HomeScreen(
                                route, onRouted = { route = null },
                                savingsIntro = savingsIntro, onIntroClosed = { savingsIntro = false },
                            )
                            null -> Unit
                        }
                    }
                    ProblemSheet()
                }
                if (lock.enabled && lock.locked) LockScreen(control)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        (application as DimeApplication).appLock.lockIfExpired()
    }

    override fun onStop() {
        super.onStop()
        // Turning the phone isn't leaving Dime.
        if (!isChangingConfigurations) (application as DimeApplication).appLock.lockIfExpired()
    }
}
