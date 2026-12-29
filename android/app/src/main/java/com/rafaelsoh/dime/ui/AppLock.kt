package com.rafaelsoh.dime.ui

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.components.CapsuleButton
import com.rafaelsoh.dime.ui.theme.Dime

/** iOS `AppLockGracePeriod`, in seconds. */
val GracePeriods = listOf(0 to "Immediately", 60 to "1 minute", 300 to "5 minutes", 900 to "15 minutes")

/** iOS `AppLockViewModel`: whether Dime is locked. The period runs from the last unlock, on a clock that changes to the date can't move. */
class AppLock(private val now: () -> Long = SystemClock::elapsedRealtime) {
    var enabled by mutableStateOf(false)
        private set
    var locked by mutableStateOf(true)
        private set
    private var graceSeconds = 0
    private var authenticatedAt: Long? = null
    /** The phone's own unlock screen covers Dime; that isn't leaving it. */
    internal var authenticating = false

    fun update(enabled: Boolean, graceSeconds: Int) {
        this.graceSeconds = graceSeconds
        this.enabled = enabled
        if (!enabled) {
            authenticatedAt = null
            locked = false
        } else if (authenticatedAt == null) locked = true
    }

    fun unlocked() {
        authenticatedAt = now()
        locked = false
    }

    /** On leaving Dime and on coming back. */
    fun lockIfExpired() {
        val at = authenticatedAt ?: return
        if (!enabled || authenticating || now() - at < graceSeconds * 1000L) return
        authenticatedAt = null
        locked = true
    }
}

/** Asks for the fingerprint, face or screen lock. Made as the activity is, so an answer can reach it. */
class Authenticator(private val activity: ComponentActivity, private val lock: AppLock) {
    private var answer: ((Boolean) -> Unit)? = null
    private val confirm = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { finish(it.resultCode == Activity.RESULT_OK) }
    private val keyguard = activity.getSystemService(KeyguardManager::class.java)

    /** False when the phone has no screen lock, and so nothing to ask for. */
    val isAvailable get() = keyguard.isDeviceSecure

    private fun finish(success: Boolean) {
        lock.authenticating = false
        val waiting = answer
        answer = null
        waiting?.invoke(success)
    }

    fun authenticate(title: String, onResult: (Boolean) -> Unit) {
        if (answer != null) return
        answer = onResult
        lock.authenticating = true
        if (Build.VERSION.SDK_INT < 29) {
            @Suppress("DEPRECATION")
            val intent = keyguard.createConfirmDeviceCredentialIntent(title, null) ?: return finish(true)
            confirm.launch(intent)
            return
        }
        val prompt = BiometricPrompt.Builder(activity).setTitle(title).apply {
            if (Build.VERSION.SDK_INT >= 30) setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL)
            else @Suppress("DEPRECATION") setDeviceCredentialAllowed(true)
        }.build()
        prompt.authenticate(CancellationSignal(), activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) = finish(true)
            override fun onAuthenticationError(errorCode: Int, message: CharSequence?) = finish(false)
        })
    }
}

/** What Settings asks of the lock. */
class AppLockControl(private val settings: SettingsStore, private val lock: AppLock, private val authenticator: Authenticator) {
    /** Turns the lock on or off once the person has unlocked, as on iOS. */
    fun change(on: Boolean, save: (suspend () -> Unit) -> Unit) {
        if (!authenticator.isAvailable) {
            if (on) Problems.report(t("Enable App Lock"), "Set a PIN, pattern, password, fingerprint or face in your phone's settings first.")
            else save { settings.set(Keys.appLockEnabled, false) }
            return
        }
        authenticator.authenticate(t(if (on) "Enable App Lock" else "Unlock App")) { success ->
            if (!success) return@authenticate
            if (on) lock.unlocked()
            save { settings.set(Keys.appLockEnabled, on) }
        }
    }

    fun unlock() {
        // Without a screen lock there's nothing to ask for, and nobody should lose their data for having removed it.
        if (!authenticator.isAvailable) lock.unlocked()
        else authenticator.authenticate(t("Unlock App")) { if (it) lock.unlocked() }
    }
}

/** Null where there's no activity to ask from, such as in a screenshot. */
val LocalAppLock = staticCompositionLocalOf<AppLockControl?> { null }

/** Covers Dime while it's locked: a window of its own, so it's over any sheet that was open. */
@Composable
fun LockScreen(control: AppLockControl) {
    Dialog(onDismissRequest = {}, DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        LockContent(control::unlock)
    }
    LaunchedEffect(Unit) { control.unlock() }
}

@Composable
internal fun LockContent(onUnlock: () -> Unit) {
    val colors = Dime.colors
    Box(Modifier.fillMaxSize().background(colors.primaryBackground).systemBarsPadding().padding(28.dp), contentAlignment = Alignment.Center) {
        Icon(painterResource(R.drawable.ic_sf_lock_fill), null, tint = colors.subtitleText, modifier = Modifier.size(44.dp))
        Column(verticalArrangement = Arrangement.Bottom, modifier = Modifier.align(Alignment.BottomCenter).widthIn(max = 420.dp)) {
            CapsuleButton(t("Unlock App"), colors.lightIcon, colors.darkBackground, onUnlock)
        }
    }
}

/** Keeps amounts out of the recent apps screen while the lock is on. */
fun Activity.hideFromRecents(hide: Boolean) {
    if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!hide)
    else if (hide) window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
}
