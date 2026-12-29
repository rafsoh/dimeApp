package com.rafaelsoh.dime.ui.welcome

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.EaseOutCubic
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.Accounts
import com.rafaelsoh.dime.ui.account.AccountsMode
import com.rafaelsoh.dime.ui.account.rememberAccountBalances
import com.rafaelsoh.dime.ui.account.rememberAccounts
import com.rafaelsoh.dime.ui.category.CategoriesViewModel
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.saving
import com.rafaelsoh.dime.ui.settings.PromptSheet
import com.rafaelsoh.dime.ui.settings.SettingsActions
import com.rafaelsoh.dime.ui.settings.SettingsViewModel
import com.rafaelsoh.dime.ui.settings.rememberNotificationRequest
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont
import kotlinx.coroutines.flow.first

private class Feature(val icon: Int, val colour: Color, val header: String, val subtitle: String)

/** iOS's, without its mention of Apple Pay. */
private val Features = listOf(
    Feature(R.drawable.ic_sf_list_bullet_rectangle_fill, Color(0xFFEC7A58), "Log in seconds", "Type an amount and pick a category."),
    Feature(R.drawable.ic_sf_chart_bar_xaxis, Color(0xFF279AF4), "See where it goes", "Spending by day, category and account, over any period."),
    Feature(R.drawable.ic_goal, Color(0xFF6FD298), "Plan ahead", "Budgets, savings goals and debts, in any currency."),
)

/** Onboarding's pages, in order. */
private enum class Step { Welcome, Accounts, Categories, Reminders }

/**
 * iOS `WelcomeSheetView`, in place of the home screen until it's done: welcome, accounts, categories, reminders.
 * [onFinish] closes it. Leaving before Continue on Accounts shows it again next time.
 */
@Composable
fun WelcomeScreen(onFinish: () -> Unit) {
    val app = dimeApp()
    val scope = rememberCoroutineScope()
    var step by rememberSaveable { mutableStateOf(Step.Welcome) }
    var greeted by rememberSaveable { mutableStateOf(false) }
    // Read from the start, so each page slides in complete instead of filling in once it's there.
    val accounts = rememberAccounts()
    val balances = rememberAccountBalances(accounts)
    val categories = viewModel { CategoriesViewModel(app.dao, app.settings) }
    val categoriesState by categories.state.collectAsStateWithLifecycle()
    BackHandler(enabled = step != Step.Welcome) { step = Step.entries[step.ordinal - 1] }

    // Someone who already has Dime can bring their data in first. The next pages then show what came, to tidy up.
    val importer = viewModel { SettingsViewModel(app.dao, app.settings, app.backups, app.exchangeRates, app.contentResolver) }
    val importState by importer.state.collectAsStateWithLifecycle()
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? -> importer.importFile(uri) }
    val importActions = remember(importer) {
        object : SettingsActions {
            override fun confirm() = importer.confirm()
            override fun dismissPrompt() {
                importer.dismissPrompt()
                scope.saving { if (app.dao.transactionCount() > 0 && step == Step.Welcome) step = Step.Accounts }
            }
        }
    }
    var choice by remember { mutableStateOf<ReminderChoice?>(null) }
    val request = rememberNotificationRequest { allowed, _ ->
        val picked = choice
        scope.saving {
            if (allowed && picked != null) {
                app.settings.set(Keys.dailyReminder, picked.daily)
                app.settings.set(Keys.upcomingCharges, picked.upcoming)
                app.settings.set(Keys.customHour, picked.custom.hour)
                app.settings.set(Keys.customMinute, picked.custom.minute)
                app.settings.set(Keys.notificationOption, picked.option)
                app.settings.set(Keys.showNotifications, true)
            }
            onFinish()
        }
    }

    AnimatedContent(
        step,
        transitionSpec = {
            val forward = targetState > initialState
            slideInHorizontally(tween(350)) { if (forward) it else -it / 3 } togetherWith slideOutHorizontally(tween(350)) { if (forward) -it / 3 else it }
        },
        label = "onboarding",
    ) { shown ->
        when (shown) {
            Step.Welcome -> WelcomePage(animated = !greeted, onStart = { greeted = true; step = Step.Accounts }, onImport = { open.launch(arrayOf("*/*")) })
            Step.Accounts -> Accounts(AccountsMode.Welcome, onClose = { step = Step.Welcome }, accounts, balances) {
                scope.saving {
                    // Past here onboarding doesn't come back, so whoever leaves now still has categories to log with.
                    if (app.settings.flow(Keys.onboardingPending).first() && app.dao.categories().first().isEmpty()) {
                        startingCategories().forEach { app.dao.save(it) }
                        categories.state.first { it.categories.size == startingCategories().size }
                    }
                    app.settings.set(Keys.onboardingPending, false)
                    step = Step.Categories
                }
            }
            Step.Categories -> OnboardingCategories(categoriesState, categories, onBack = { step = Step.Accounts }, onContinue = { step = Step.Reminders })
            Step.Reminders -> OnboardingReminders(onBack = { step = Step.Categories }, onSkip = onFinish, onTurnOn = { choice = it; request() })
        }
    }
    importState.prompt?.let { PromptSheet(it, importState, importActions) }
}

/**
 * The welcome page: the app and its three features, which slide in one after another unless [animated] is false. Only
 * their drawing moves. They're laid out in full from the first frame, so nothing around them ever shifts.
 */
@Composable
fun WelcomePage(onStart: () -> Unit, onImport: () -> Unit, animated: Boolean = true) {
    val colors = Dime.colors
    var shown by rememberSaveable { mutableStateOf(!animated) }
    LaunchedEffect(Unit) {
        // Once the page has been drawn, so the slow first frame of a cold start doesn't swallow the beginning.
        repeat(2) { withFrameNanos {} }
        shown = true
    }
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

    BoxWithConstraints(Modifier.fillMaxSize().background(colors.primaryBackground)) {
        // On a big screen the buttons stay with the text rather than at the far bottom edge.
        val wide = maxWidth >= 600.dp
        val height = maxHeight
        val buttons = @Composable {
            OnboardingButton(t("Get Started"), onStart)
            OnboardingLink("Restore a Backup or CSV", onImport)
        }
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            // Centred when it fits, and scrolls when it doesn't, such as with large text.
            modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).pageColumn(476.dp).heightIn(min = height)
                .padding(start = 28.dp, end = 28.dp, top = top + 24.dp, bottom = bottom + if (wide) 24.dp else 150.dp),
        ) {
            val shape = RoundedCornerShape(21.dp)
            Image(
                painterResource(R.drawable.welcome_app_icon),
                contentDescription = null,
                modifier = Modifier
                    .size(92.dp)
                    .dropShadow(shape, Shadow(radius = 16.dp, color = Color.Black.copy(alpha = 0.25f), offset = DpOffset(0.dp, 8.dp)))
                    .clip(shape),
            )
            Text(t("dime_name"), style = appFont(34, FontWeight.Bold), color = colors.primaryText, modifier = Modifier.padding(top = 22.dp).semantics { heading() })
            Text(t("The simple, private expense tracker"), style = appFont(17), color = colors.subtitleText, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp))

            Column(verticalArrangement = Arrangement.spacedBy(26.dp), modifier = Modifier.fillMaxWidth().padding(top = 44.dp, start = 5.dp, end = 5.dp)) {
                Features.forEachIndexed { index, feature ->
                    val arrival by animateFloatAsState(if (shown) 1f else 0f, tween(500, delayMillis = 150 * (index + 1), easing = EaseOutCubic), label = "feature")
                    FeatureRow(feature, Modifier.graphicsLayer { alpha = arrival; translationX = (arrival - 1) * 16.dp.toPx() })
                }
            }

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp), modifier = Modifier.padding(top = 28.dp)) {
                Icon(painterResource(R.drawable.ic_sf_lock_fill), null, tint = colors.subtitleText, modifier = Modifier.size(13.dp))
                Text(t("No sign-up, no ads. Your data stays yours."), style = appFont(15, FontWeight.Medium), color = colors.subtitleText)
            }
            if (wide) Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 32.dp)) { buttons() }
        }
        if (!wide) OnboardingBar(Modifier.align(Alignment.BottomCenter)) { buttons() }
    }
}

@Composable
private fun FeatureRow(feature: Feature, modifier: Modifier) {
    val colors = Dime.colors
    Row(horizontalArrangement = Arrangement.spacedBy(15.dp), modifier = modifier.semantics(mergeDescendants = true) {}) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.size(48.dp).background(feature.colour.copy(alpha = if (colors.isDark) 0.26f else 0.14f), RoundedCornerShape(14.dp))) {
            Icon(painterResource(feature.icon), null, tint = feature.colour, modifier = Modifier.size(24.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(t(feature.header), style = appFont(20, FontWeight.SemiBold), color = colors.primaryText)
            Text(if (feature.header == "Log in seconds") feature.subtitle else t(feature.subtitle), style = appFont(17), color = colors.subtitleText)
        }
    }
}
