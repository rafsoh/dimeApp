package com.rafaelsoh.dime.ui.settings

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withLink
import androidx.compose.ui.unit.dp
import androidx.core.content.pm.PackageInfoCompat
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.components.glassSource
import com.rafaelsoh.dime.data.backup.BackupSummary
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.Setting
import com.rafaelsoh.dime.domain.ExportPeriod
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.dimeApp
import com.rafaelsoh.dime.ui.LocalAppLock
import com.rafaelsoh.dime.ui.components.pageColumn
import com.rafaelsoh.dime.ui.home.tabBarClearance
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.appFont

/** The pages Settings opens. */
enum class SettingsPage { Appearance, Currency, ExchangeRates, NumberEntry, TimeFrames, Upcoming, Haptics, Notifications, AppLock, FeatureLab, Backups, Erase }

/** Where Settings' links go. */
enum class Link { ReportBug, FeatureRequest, Rate, Share, FollowDime, FollowRafael, PrivacyPolicy }

/** The Settings tab (iOS `SettingsView`). [onCategories] and [onAccounts] push those pages. */
@Composable
fun SettingsScreen(onCategories: () -> Unit, onAccounts: () -> Unit, onQuickAdd: () -> Unit = {}) {
    val app = dimeApp()
    val context = LocalContext.current
    val viewModel = viewModel { SettingsViewModel(app.dao, app.settings, app.backups, app.exchangeRates, app.contentResolver) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    var page by rememberSaveable { mutableStateOf<SettingsPage?>(null) }

    val saveFile = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("*/*")) { viewModel.save(it) }
    val openBackup = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { viewModel.importBackup(it) }
    val openCsv = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { viewModel.importCsv(it) }

    val openFolder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { viewModel.chooseBackupFolder(it) }

    val lock = LocalAppLock.current
    val actions = remember(viewModel, lock, onCategories, onAccounts, onQuickAdd) {
        object : SettingsActions {
            override fun <T> set(setting: Setting<T>, value: T) = viewModel.set(setting, value)
            override fun categories() = onCategories()
            override fun accounts() = onAccounts()
            override fun quickAdd() = onQuickAdd()
            override suspend fun refreshRates() = viewModel.refreshRates()
            override fun backUpNow() = viewModel.backUpNow()
            override fun askToRestore(backup: BackupSummary) = viewModel.askToRestore(backup)
            override fun confirm() = viewModel.confirm()
            override fun dismissPrompt() = viewModel.dismissPrompt()
            override fun exportBackup() = save(Outgoing.Backup(backupFileName()))
            // Any file: one shared from an iPhone can arrive without a JSON type.
            override fun importBackup() = openBackup.launch(arrayOf("*/*"))
            override fun importCsv() = openCsv.launch(arrayOf("text/*"))
            override fun openExport() = viewModel.openExport()
            override fun closeExport() = viewModel.closeExport()
            override fun exportCsv(period: ExportPeriod) = save(Outgoing.Csv(period))
            override fun eraseAll() = viewModel.eraseAll()
            override fun changeCurrency(code: String) = viewModel.changeCurrency(code)
            override fun confirmCurrency(relabel: Boolean) = viewModel.confirmCurrency(relabel)
            override fun chooseBackupFolder() = openFolder.launch(null)
            override fun stopBackupFolder() = viewModel.stopBackupFolder()
            override fun setAppLock(on: Boolean) = lock?.change(on, viewModel::perform) ?: Unit
            override fun open(link: Link) = context.open(link)

            private fun save(file: Outgoing) {
                viewModel.prepare(file)
                saveFile.launch(file.fileName)
            }
        }
    }

    SettingsContent(state, page, { page = it; viewModel.reload() }, actions, context.appVersion())
}

/** The list, or the page it opened, sliding in like an iOS push. */
@Composable
fun SettingsContent(state: SettingsState, page: SettingsPage?, onPage: (SettingsPage?) -> Unit, actions: SettingsActions, version: String) {
    val listScroll = rememberScrollState()
    BackHandler(enabled = page != null) { onPage(null) }

    // Number Entry covers the tab bar, as on iOS, so it's over the list rather than in its place.
    AnimatedContent(
        targetState = page.takeUnless { it == SettingsPage.NumberEntry },
        transitionSpec = {
            val forward = targetState != null
            slideInHorizontally(tween(350)) { if (forward) it else -it / 3 } togetherWith slideOutHorizontally(tween(350)) { if (forward) -it / 3 else it }
        },
        label = "page",
    ) { shown ->
        val back = { onPage(null) }
        when (shown) {
            null -> SettingsList(state, onPage, actions, version, listScroll)
            SettingsPage.Appearance -> AppearancePage(state, actions, back)
            SettingsPage.Currency -> CurrencyPage(state, actions, back)
            SettingsPage.ExchangeRates -> ExchangeRatesPage(state, actions, back)
            SettingsPage.TimeFrames -> TimeFramesPage(state, actions, back)
            SettingsPage.Upcoming -> UpcomingPage(state, actions, back)
            SettingsPage.Haptics -> HapticsPage(state, actions, back)
            SettingsPage.Notifications -> NotificationsPage(state, actions, back)
            SettingsPage.AppLock -> AppLockPage(state, actions, back)
            SettingsPage.FeatureLab -> FeatureLabPage(state, actions, back)
            SettingsPage.Backups -> BackupsPage(state, actions, back)
            SettingsPage.Erase -> ErasePage(actions, back)
            SettingsPage.NumberEntry -> Unit
        }
    }
    if (page == SettingsPage.NumberEntry) NumberEntryPage(state, actions) { onPage(null) }

    state.export?.let { ExportSheet(it, actions) }
    state.prompt?.let { PromptSheet(it, state, actions) }
}

/** The tab's list of settings. */
@Composable
private fun SettingsList(state: SettingsState, onPage: (SettingsPage?) -> Unit, actions: SettingsActions, version: String, scroll: ScrollState) {
    val values = state.values
    val colors = Dime.colors
    val topEdge = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()

    PageHeader(
        topEdge + HeaderBar,
        { Text(t("Settings"), style = appFont(28, FontWeight.SemiBold), color = colors.primaryText, modifier = Modifier.padding(start = 10.dp, top = 4.dp).semantics { heading() }) },
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .glassSource()
                .verticalScroll(scroll)
                .pageColumn()
                .padding(start = PageInset, end = PageInset, top = topEdge + HeaderBar + 12.dp, bottom = tabBarClearance()),
        ) {
            SectionHeader(t("General"))
            Section {
                SettingsRow(R.drawable.ic_sf_coloncurrencysign, IconColours.green, t("Primary Currency"), { onPage(SettingsPage.Currency) }, values[Keys.currency], RoundedCornerShape(4.5.dp))
                SettingsRow(R.drawable.ic_sf_arrow_left_arrow_right, IconColours.green, t("Exchange Rates"), { onPage(SettingsPage.ExchangeRates) }, badge = RoundedCornerShape(4.5.dp))
                SettingsRow(R.drawable.ic_sf_keyboard_fill, IconColours.red, t("Number Entry"), { onPage(SettingsPage.NumberEntry) }, t(if (values[Keys.numberEntryType] == 1) "Type 1" else "Type 2"))
                SettingsToggleRow(R.drawable.ic_sf_banknote, IconColours.leaf, t("Income Tracking"), values[Keys.incomeTracking], { on ->
                    actions.set(Keys.incomeTracking, on)
                    // As on iOS, the log's header stops offering income.
                    if (!on) actions.set(Keys.logInsightsType, 3)
                })
                SettingsRow(R.drawable.ic_sf_bell_fill, IconColours.salmon, t("Notifications"), { onPage(SettingsPage.Notifications) }, t(if (values[Keys.showNotifications]) "On" else "Off"))
                SettingsRow(R.drawable.ic_sf_lock_fill, IconColours.indigo, t("Authentication"), { onPage(SettingsPage.AppLock) }, t(if (values[Keys.appLockEnabled]) "On" else "Off"))
                SettingsRow(R.drawable.ic_sf_calendar, IconColours.orange, t("Time Frames"), { onPage(SettingsPage.TimeFrames) })
            }

            SectionHeader(t("Appearance"), Modifier.padding(top = SectionSpacing))
            Section {
                SettingsRow(R.drawable.ic_sf_circle_righthalf_filled, IconColours.blue, t("Theme"), { onPage(SettingsPage.Appearance) }, t(SchemeTitles[values[Keys.colourScheme]] ?: "System"))
                SettingsToggleRow(R.drawable.ic_sf_cent, IconColours.salmon, t("Display Cents"), values[Keys.showCents], { actions.set(Keys.showCents, it) }, CircleShape)
                SettingsRow(R.drawable.ic_sf_sun_min_fill, IconColours.teal, t("Upcoming Logs"), { onPage(SettingsPage.Upcoming) }, t(if (values[Keys.showUpcomingTransactions]) "Shown" else "Hidden"))
                SettingsToggleRow(R.drawable.ic_sf_plusminus, IconColours.coral, t("Display +/- Symbol"), values[Keys.showExpenseOrIncomeSign], { actions.set(Keys.showExpenseOrIncomeSign, it) })
            }

            SectionHeader(t("Data"), Modifier.padding(top = SectionSpacing))
            Section {
                SettingsRow(R.drawable.ic_account_wallet_bifold_fill, IconColours.purple, t("Accounts"), actions::accounts)
                SettingsRow(R.drawable.ic_sf_plus, IconColours.gold, t("Quick Add"), actions::quickAdd)
                SettingsRow(R.drawable.ic_sf_square_grid_2x2_fill, IconColours.indigo, t("Categories"), actions::categories)
                SettingsRow(R.drawable.ic_sf_clock_arrow_circlepath, IconColours.leaf, t("Backups"), { onPage(SettingsPage.Backups) })
                SettingsRow(R.drawable.ic_sf_square_and_arrow_down, IconColours.sage, t("Import Data"), actions::importCsv)
                SettingsRow(R.drawable.ic_sf_square_and_arrow_up, IconColours.plum, t("Export Data"), actions::openExport)
                SettingsRow(R.drawable.ic_sf_xmark_bin_fill, IconColours.pink, t("Erase Data"), { onPage(SettingsPage.Erase) })
            }

            SectionHeader(t("Others"), Modifier.padding(top = SectionSpacing))
            Section {
                SettingsRow(R.drawable.ic_sf_hand_tap_fill, IconColours.blue, t("Haptics"), { onPage(SettingsPage.Haptics) }, t(HapticTitles.getOrElse(values[Keys.haptics]) { "Subtle" }))
                SettingsRow(R.drawable.ic_sf_flame_fill, IconColours.mint, t("Feature Lab"), { onPage(SettingsPage.FeatureLab) })
                SettingsRow(R.drawable.ic_sf_ladybug_fill, IconColours.moss, t("Report Bug"), { actions.open(Link.ReportBug) })
                SettingsRow(R.drawable.ic_sf_hand_wave_fill, IconColours.sky, t("Feature Request"), { actions.open(Link.FeatureRequest) })
                SettingsRow(R.drawable.ic_sf_star_fill, IconColours.gold, t("Rate on Google Play"), { actions.open(Link.Rate) })
                SettingsRow(R.drawable.ic_sf_shareplay, IconColours.crimson, t("Share with Friends"), { actions.open(Link.Share) })
                SettingsRow(R.drawable.ic_twitter, IconColours.cyan, t("Follow Dime on X"), { actions.open(Link.FollowDime) })
                SettingsRow(R.drawable.ic_sf_camera_fill, IconColours.rose, t("Follow Rafael on X"), { actions.open(Link.FollowRafael) })
                SettingsRow(R.drawable.ic_sf_lock_fill, IconColours.purple, t("Privacy Policy"), { actions.open(Link.PrivacyPolicy) })
            }

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.fillMaxWidth().padding(top = 15.dp),
            ) {
                val footnote = appFont(13, FontWeight.Medium)
                Text(version, style = footnote, color = colors.subtitleText)
                // The translation around the name, which links to Rafael on X.
                val made = t("Made with ❤️ by %@ from 🇸🇬", "\u0000").split("\u0000")
                Text(
                    buildAnnotatedString {
                        append(made.first())
                        withLink(LinkAnnotation.Url(RAFAEL, TextLinkStyles(SpanStyle(color = colors.primaryText)))) { append("Rafael") }
                        append(made.getOrElse(1) { "" })
                    },
                    style = footnote,
                    color = colors.subtitleText,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/** Settings > Appearance's choices, by `colourScheme`. */
internal val SchemeTitles = mapOf(0 to "System", 1 to "Light", 2 to "Dark")

/** Settings > Haptics' choices, by `haptics`. */
internal val HapticTitles = listOf("None", "Subtle", "Excessive")

private const val RAFAEL = "https://www.x.com/rafsoh"
private const val SUPPORT = "rafasohhh@gmail.com"

/** "Version 1.0 (1)", as iOS shows it. */
private fun Context.appVersion(): String {
    val info = packageManager.getPackageInfo(packageName, 0)
    return t("Version %@ (%@)", info.versionName.orEmpty(), PackageInfoCompat.getLongVersionCode(info).toString())
}

/** A file name for an exported backup, such as dime-backup-2025-02-11.json. */
private fun backupFileName() = "dime-backup-${java.time.LocalDate.now()}.json"

private fun Context.open(link: Link) {
    val play = "https://play.google.com/store/apps/details?id=$packageName"
    val intent = when (link) {
        Link.ReportBug, Link.FeatureRequest -> {
            val info = packageManager.getPackageInfo(packageName, 0)
            // iOS SupportEmail's body: what the developer needs to know about the device.
            val body = """
                Application Name: Dime |
                Android: ${Build.VERSION.RELEASE} |
                Device Model: ${Build.MANUFACTURER} ${Build.MODEL} |
                App Version: ${info.versionName} |
                App Build: ${PackageInfoCompat.getLongVersionCode(info)} |
            --------------------------------------
            """.trimIndent() + "\n"
            Intent(Intent.ACTION_SENDTO, "mailto:".toUri())
                .putExtra(Intent.EXTRA_EMAIL, arrayOf(SUPPORT))
                .putExtra(Intent.EXTRA_SUBJECT, if (link == Link.ReportBug) "Support Email" else "Feature Request")
                .putExtra(Intent.EXTRA_TEXT, body)
        }
        Link.Rate -> Intent(Intent.ACTION_VIEW, "market://details?id=$packageName".toUri())
        Link.Share -> Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, play), null)
        Link.FollowDime -> Intent(Intent.ACTION_VIEW, "https://www.x.com/budgetwithdime".toUri())
        Link.FollowRafael -> Intent(Intent.ACTION_VIEW, RAFAEL.toUri())
        Link.PrivacyPolicy -> Intent(Intent.ACTION_VIEW, "https://github.com/rafsoh/dimeApp/blob/main/docs/privacypolicy.md".toUri())
    }
    try {
        startActivity(intent)
    } catch (_: ActivityNotFoundException) {
        // Without the Play Store app, the store's web page.
        if (link == Link.Rate) runCatching { startActivity(Intent(Intent.ACTION_VIEW, play.toUri())) }
    }
}
