//
//  ContentView.swift
//
//  Created by Rafael Soh on 3/6/22.
//

import Foundation
import StoreKit
import SwiftUI
import WidgetKit

struct ContentView: View {
    @EnvironmentObject var appLockVM: AppLockViewModel
    @ObservedObject var dataController = DataController.shared
    @ObservedObject private var backupManager = BackupManager.shared

    @AppStorage("colourScheme", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var colourScheme: Int = 0
    @Environment(\.scenePhase) var scenePhase
    @AppStorage("showNotifications", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showNotifications: Bool = false
    @AppStorage("notificationsEnabled", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var notificationsEnabled: Bool = true

    @AppStorage("firstLaunch", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var firstLaunch: Bool = true

    // adds category orders
    @AppStorage("dataMigration1", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var dataMigration1: Bool = true

    // converts category colors to hex codes
    @AppStorage("dataMigration2", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var dataMigration2: Bool = true

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"

    /// Onboarding stands in for the home screen rather than covering it: iOS drops a cover asked for while an alert,
    /// such as the one about paused iCloud Sync, is on screen.
    @State private var showIntro = Onboarding.showsAtLaunch
    /// What the restore from the "data may be missing" offer added back, shown once it finishes.
    @State private var restoredFromOffer: RestoredFromOffer?
    /// The offer handed to its alert, once nothing else covers the screen. See `RestoreOfferGate`.
    @State private var shownRestoreOffer: URL?
    @State private var preparedStartup = false
    @State private var checkedStartupIntros = false
    @State private var startupIntro: StartupIntro?

    private var canPresentStartupIntro: Bool {
        preparedStartup && !showIntro && scenePhase == .active &&
            backupManager.suggestedRestore == nil && dataController.saveFailure == nil &&
            dataController.syncPausedNotice == nil && backupManager.unrecoverableLoss == nil &&
            (!appLockVM.isAppLockEnabled || appLockVM.isAppUnLocked)
    }

    private var forcedStartupIntro: StartupIntro? {
        #if DEBUG
        if autoCategoriseScreenshot != nil {
            return .autoCategorise
        }

        let arguments = ProcessInfo.processInfo.arguments
        // `-savingsIntro loop|still` opens the goals and debts intro, playing or on its finished frame.
        if arguments.contains("-savingsIntro") {
            return .savings
        }

        if let index = arguments.firstIndex(of: "-accountsScreen"),
           arguments.dropFirst(index + 1).first == "intro" {
            return .accounts
        }
        #endif

        return nil
    }

    private var autoCategoriseScreenshot: AutoCategorisePreview.Screenshot? {
        #if DEBUG
        // Capture the intro on a simulator, with a fixed frame or with the loop playing.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-autoCategoriseIntro"),
           let phase = arguments.dropFirst(index + 1).first {
            return AutoCategorisePreview.Screenshot(argument: phase)
        }
        #endif

        return nil
    }

    private var savingsIntroIsStill: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-savingsIntro") {
            return arguments.dropFirst(index + 1).first == "still"
        }
        #endif

        return false
    }

    var center = UNUserNotificationCenter.current()

    private var isUsingDemoData: Bool {
        #if DEBUG
        DemoDataset(arguments: ProcessInfo.processInfo.arguments) != nil
        #else
        false
        #endif
    }

    /// Set on a fresh install to the currency it started with, until iCloud's copy of the main currency arrives.
    private static let awaitingICloudCurrencyKey = "currencyAwaitingICloud"

    /// Takes the main currency from iCloud key-value storage, or stores `fallback` there when it has none.
    /// With no `fallback`, nothing is stored: a fresh install's copy of the store is often still empty, and
    /// writing the region's currency there would replace the one the user's other devices already use.
    ///
    /// Reading it can wait on the system's sync daemon; at launch on the main thread, that ended in the
    /// watchdog killing the app (DIME-IOS-W). It's read on a background queue, and the currency changes on the
    /// main thread only if nobody picked one meanwhile, such as during onboarding.
    private func adoptICloudCurrency(storingIfMissing fallback: String?) {
        let currencyBefore = currency

        DispatchQueue.global(qos: .userInitiated).async {
            let store = NSUbiquitousKeyValueStore.default

            guard let stored = store.string(forKey: "currency") else {
                if let fallback {
                    store.set(fallback, forKey: "currency")
                    UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.removeObject(forKey: Self.awaitingICloudCurrencyKey)
                }
                return
            }

            DispatchQueue.main.async {
                UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.removeObject(forKey: Self.awaitingICloudCurrencyKey)
                guard currency == currencyBefore, stored != currency else { return }
                currency = stored
                dataController.refreshExchangeRates()
            }
        }
    }

    /// Adopts iCloud's main currency when it arrives after a fresh install's first launch, unless the user
    /// picked one in the meantime. Called on the queue that posted the change, so the read stays off the main thread.
    private func adoptArrivingICloudCurrency(_ notification: Notification) {
        let changed = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
        guard changed.contains("currency"),
              let startedWith = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: Self.awaitingICloudCurrencyKey),
              let stored = NSUbiquitousKeyValueStore.default.string(forKey: "currency")
        else {
            return
        }

        DispatchQueue.main.async {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.removeObject(forKey: Self.awaitingICloudCurrencyKey)
            guard currency == startedWith, stored != currency else { return }
            currency = stored
            dataController.refreshExchangeRates()
        }
    }

    @AppStorage("topEdge", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var savedTopEdge: Double = 30
    @AppStorage("bottomEdge", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var savedBottomEdge: Double = 15

    var body: some View {
        GeometryReader { proxy in
            let topEdge = proxy.safeAreaInsets.top
            let bottomEdge = proxy.safeAreaInsets.bottom

            Group {
                if showIntro {
                    WelcomeSheetView(onFinish: finishOnboarding)
                        .transition(.opacity)
                } else {
                    HomeView(topEdge: topEdge, bottomEdge: bottomEdge == 0 ? 15 : bottomEdge)
                        .environment(\.windowSafeAreaBottom, proxy.frame(in: .global).maxY)
                        .ignoresSafeArea(.all, edges: .bottom)
                }
            }
                .preferredColorScheme(colourScheme == 1 ? .light : colourScheme == 2 ? .dark : nil)
                .sheet(item: $startupIntro) { intro in
                    startupSheet(intro)
                        .onAppear {
                            if forcedStartupIntro == nil {
                                intro.markSeen()
                            }
                        }
                }
                .alert(item: Binding(get: { dataController.saveFailure }, set: { if $0 == nil { dataController.acknowledgeSaveFailure() } })) { failure in
                    // The changes are still in memory and are saved again when Dime comes back to the
                    // foreground; closing the app before then loses them.
                    Alert(
                        title: Text("Dime couldn't save your changes"),
                        message: Text(failure.isOutOfSpace
                            ? LocalizedStringKey("This device is out of storage. Free up some space in the Settings app, and Dime will save your changes when you come back.")
                            : LocalizedStringKey("Dime will try again. If this keeps happening, contact support.")),
                        dismissButton: .default(Text("OK"))
                    )
                }
                .onAppear {
                    savedTopEdge = topEdge
                    savedBottomEdge = bottomEdge
                }
        }
        .background {
            if canPresentStartupIntro, checkedStartupIntros, !StartupIntroQueue.shared.usedSlot {
                ReviewInvitation()
            }
        }
        .ignoresSafeArea(.keyboard)
        .alert(item: Binding(get: {
            shownRestoreOffer != nil && shownRestoreOffer == backupManager.suggestedRestore?.id ? backupManager.suggestedRestore : nil
        }, set: { suggestion in
            guard shownRestoreOffer != nil else { return }
            backupManager.suggestedRestore = suggestion
        })) { suggestion in
            Alert(
                title: Text("Some of your data may be missing"),
                message: Text("Backup from \(suggestion.backup.createdAt.formatted(date: .abbreviated, time: .shortened)): \(suggestion.backup.transactionCount) transactions. On this device now: \(suggestion.currentTransactionCount). Restore what's missing? That includes entries you deleted since. Entries in \(MainAccount.name) go back to the account they were in then. This happens on every device and can't be undone.")
                    + (backupManager.restoreMayDuplicate ? Text(verbatim: " ") + Text("This device hadn't finished syncing when iCloud Sync was turned off, so if you turn it on again, these entries may appear twice.") : Text(verbatim: "")),
                primaryButton: .default(Text("Restore")) {
                    backupManager.restore(suggestion.backup) { result in
                        // Said either way: repeating entries already due come back without repeating, and a restore
                        // that waits for iCloud would otherwise look like it did nothing.
                        switch result {
                        case let .success(restored):
                            restoredFromOffer = .restored(count: restored.total, stoppedRepeating: restored.stoppedRepeating)
                        case .failure(BackupManager.RestoreError.waitingForICloud):
                            restoredFromOffer = .waitingForICloud
                        case .failure(BackupManager.RestoreError.currencyChangeInProgress):
                            restoredFromOffer = .currencyChangeInProgress
                        case .failure:
                            restoredFromOffer = .failed
                        }
                    }
                },
                secondaryButton: .cancel(Text("Not Now")) {
                    backupManager.dismissSuggestion(suggestion)
                }
            )
        }
        .background(
            Color.clear.alert(item: $restoredFromOffer) { outcome in
                switch outcome {
                case let .restored(count, stoppedRepeating):
                    return Alert(
                        title: count == 0 ? Text("Nothing was missing") : Text("Restore complete"),
                        message: count == 0 ? Text("Everything in this backup is already in Dime.") : Text("Items added back: \(count).") + (stoppedRepeating == 0 ? Text(verbatim: "") : Text(verbatim: " ") + Text("Repeating entries that were already due came back without repeating, so nothing extra is logged. Turn repeating on again for any you still want.")),
                        dismissButton: .default(Text("OK"))
                    )
                case .waitingForICloud:
                    return Alert(
                        title: Text("Waiting for iCloud"),
                        message: Text("You can restore once iCloud finishes syncing, so nothing gets added twice."),
                        dismissButton: .default(Text("OK"))
                    )
                case .currencyChangeInProgress:
                    return Alert(
                        title: Text("Can't restore yet"),
                        message: Text("Dime is still finishing your last currency change. Try again in a moment."),
                        dismissButton: .default(Text("OK"))
                    )
                case .failed:
                    return Alert(
                        title: Text("Something went wrong"),
                        message: Text("Dime couldn't finish. Please try again."),
                        dismissButton: .default(Text("OK"))
                    )
                }
            }
        )
        .modifier(UploadBacklogAlert(status: dataController.syncStatus, isBlocked: backupManager.suggestedRestore != nil))
        .modifier(DataSafetyAlerts(dataController: dataController, backupManager: backupManager, holdsSyncNotice: !preparedStartup || showIntro))
        .onAppear {
//            UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.set(false, forKey: "newTransactionAdded")
//            WidgetCenter.shared.reloadTimelines(ofKind: "TemplateTransactions")

            // A restore also waits until iCloud has brought everything in, as on the Mac, so it can't add what's
            // still on its way (see RestoreReadiness).
            backupManager.requiresFinishedSync = true
            backupManager.start()

            if appLockVM.isAppLockEnabled {
                appLockVM.appLockValidation()
            }

            let defaults =
                UserDefaults(suiteName: "group.com.rafaelsoh.dime") ?? UserDefaults.standard

            if defaults.object(forKey: "firstDayOfMonth") == nil {
                defaults.set(1, forKey: "firstDayOfMonth")
            }

            if forcedStartupIntro != nil {
                showIntro = false
            }
            if showIntro {
                StartupIntroQueue.shared.skipForOnboarding()
            }

            if firstLaunch {
                if forcedStartupIntro == nil {
                    // Until Continue on Accounts, onboarding shows again at the next launch.
                    defaults.set(showIntro, forKey: Onboarding.pendingKey)
                    firstLaunch = false
                    StartupIntroQueue.shared.skipForOnboarding()
                    WhatsNew.markSeen()
                    // Onboarding has its own accounts step.
                    AccountsIntro.markSeen()
                    SavingsIntro.markSeen()
                }

                // Fresh installs have no legacy data, and running these on categories that are still
                // arriving from iCloud would overwrite the user's order and colours on every device.
                dataMigration1 = false
                dataMigration2 = false

                defaults.set(1, forKey: "firstWeekday")
                defaults.set(1, forKey: "haptics")
                defaults.set(1, forKey: "firstDayOfMonth")
                defaults.set(1, forKey: "notificationOption")
                defaults.set(false, forKey: "chromatic")
                defaults.set(true, forKey: "showCents")
                defaults.set(true, forKey: "animated")

                if isUsingDemoData {
                    // Demo data sets its own currency, and must not reach iCloud's copy.
                } else {
                    // Don't store the region's currency yet: iCloud's copy may not have arrived, and the user's
                    // other devices would adopt it. It's adopted when it arrives, and the next launch stores
                    // this device's currency if iCloud still has none.
                    defaults.set(currency, forKey: Self.awaitingICloudCurrencyKey)
                    adoptICloudCurrency(storingIfMissing: nil)
                }

                defaults.set(2, forKey: "numberEntryType")
            } else if isUsingDemoData {
                // Demo data sets its own currency, and must not reach iCloud's copy.
            } else {
                // Before iCloud's copy arrives, keep this device's currency rather than the locale's:
                // transactions name their currency, so a silent switch would make them all foreign.
                adoptICloudCurrency(storingIfMissing: currency)
            }

            #if DEBUG
            // `-firstDayOfMonth <day>` sets the start of month, for screenshots: 31 is the last day of each month.
            let launchArguments = ProcessInfo.processInfo.arguments
            if let index = launchArguments.firstIndex(of: "-firstDayOfMonth"), index + 1 < launchArguments.count,
               let day = Int(launchArguments[index + 1]) {
                defaults.set(day, forKey: "firstDayOfMonth")
            }
            #endif

            // Demo data sets its own, and must not reach iCloud's copy.
            if !isUsingDemoData {
                PeriodStarts.start()
            }

            dataController.refreshExchangeRates()
            MainCurrencyChangeManager.shared.resumeIfNeeded()

            if dataMigration1 {
                let categoryFetch = dataController.fetchRequestForCategoriesMigration(income: false)
                let categories = dataController.results(for: categoryFetch)

                categories.forEach { category in
                    category.order = Int64(categories.firstIndex(of: category) ?? 0)
                }

                dataController.save()

                dataMigration1 = false
            }

            if dataMigration2 {
                let categoryFetch = dataController.fetchRequestForCategoriesMigration()
                let categories = dataController.results(for: categoryFetch)

                categories.forEach { category in
                    if category.income {
                        category.colour = "#76FBB1"
                    } else {
                        if Double(category.wrappedColour) != nil {
                            category.colour = Color.colourMigrationDictionary[category.wrappedColour] ?? "#FFFFFF"
                        }
                    }
                }

                dataController.save()

                dataMigration2 = false
            }

            #if DEBUG
            // `-skipOnboarding` and `-onboarding welcome|accounts|categories|reminders` are read in Onboarding. UI tests
            // skip it on a fresh simulator; the first launch still sets everything else up as usual.
            if launchArguments.contains("-onboarding") {
                // Leaves nothing behind for a later launch without the argument.
                defaults.set(false, forKey: Onboarding.pendingKey)
                defaults.removeObject(forKey: Onboarding.seededDateKey)
            }
            #endif

            preparedStartup = true

            center.getNotificationSettings { settings in
                if settings.authorizationStatus == .authorized {
                    if !showNotifications && notificationsEnabled == false {
                        showNotifications = true
                        notificationsEnabled = true
                    }

                    // Upcoming charge reminders only look a couple of months ahead, so top them up on every launch.
                    if showNotifications {
                        NotificationScheduler.shared.reschedule()
                    }
                } else if settings.authorizationStatus == .denied {
                    notificationsEnabled = false

                    if showNotifications {
                        showNotifications = false
                        center.removeAllPendingNotificationRequests()
                    }
                }
            }
        }
        .task(id: backupManager.suggestedRestore?.id) {
            await showRestoreOfferWhenFree()
        }
        .task(id: canPresentStartupIntro) {
            await presentStartupIntroIfReady()
        }
        // Only the default store posts this, so it isn't named here: naming it would create it on the main thread.
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { notification in
            adoptArrivingICloudCurrency(notification)
        }
        .onReceive(NotificationCenter.default.publisher(for: DataController.dataIsCurrentNotification)) { _ in
            MainCurrencyChangeManager.shared.resumeIfNeeded()
            Onboarding.removeRepeatedStartingCategories()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .background {
                FirstLogTip.shared.appWentToBackground()
                dataController.save()
                backupManager.backUpIfNeeded()
                // Widgets should show the last change while the app is suspended.
                WidgetReloader.flush()
            } else if newPhase == .active {
                dataController.refreshExchangeRates()
                MainCurrencyChangeManager.shared.resumeIfNeeded()

                center.getNotificationSettings { settings in
                    if settings.authorizationStatus == .authorized {
                        if !showNotifications && notificationsEnabled == false {
                            showNotifications = true
                            notificationsEnabled = true
                        }

                        if showNotifications {
                            NotificationScheduler.shared.reschedule()
                        }
                    } else if settings.authorizationStatus == .denied {
                        notificationsEnabled = false

                        if showNotifications {
                            showNotifications = false
                            center.removeAllPendingNotificationRequests()
                        }
                    }
                }
            }
        }
    }

    /// Lands on the home screen with nothing open, unless a link that arrived meanwhile has somewhere to go.
    private func finishOnboarding() {
        FirstLogTip.shared.waitForFirstLog()

        withAnimation(.easeInOut(duration: 0.3)) {
            showIntro = false
        }
    }

    @ViewBuilder
    private func startupSheet(_ intro: StartupIntro) -> some View {
        switch intro {
        case .accounts:
            AccountsIntroSheet()
                .environmentObject(dataController)
        case .autoCategorise:
            AutoCategoriseIntroSheet(screenshot: autoCategoriseScreenshot)
        case .savings:
            SavingsIntroSheet(isStill: savingsIntroIsStill)
        case .whatsNew(let releases):
            WhatsNewSheet(releases: releases)
        }
    }

    @MainActor
    private func showRestoreOfferWhenFree() async {
        let id = backupManager.suggestedRestore?.id
        guard id == nil || id != shownRestoreOffer else { return }
        shownRestoreOffer = nil
        guard let id else { return }

        // Free for a whole moment: a sheet asked for at the same time, as by a widget's link at launch, isn't up yet.
        var wasCovered = true
        while wasCovered || RestoreOfferGate.isCovered {
            wasCovered = RestoreOfferGate.isCovered
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch {
                return
            }
        }
        guard !Task.isCancelled, backupManager.suggestedRestore?.id == id else { return }
        shownRestoreOffer = id
    }

    /// Start the delay only when the home screen is ready. If it goes away, or a lock or restore
    /// offer appears, the task is cancelled and can try again without consuming the presentation slot.
    @MainActor
    private func presentStartupIntroIfReady() async {
        guard canPresentStartupIntro else { return }

        do {
            try await Task.sleep(nanoseconds: 600_000_000)
        } catch {
            return
        }

        // Restore and save failures can arrive while the task is suspended.
        guard !Task.isCancelled, canPresentStartupIntro else { return }

        if let intro = StartupIntroQueue.shared.takeNext(
            appVersion: UIApplication.appVersion ?? "",
            accountsSeen: AccountsIntro.isSeen,
            autoCategoriseSeen: StartupIntro.hasSeenAutoCategorise,
            supportsAutoCategorise: AutoCategorizer.availability != .unsupported,
            savingsSeen: SavingsIntro.isSeen,
            unseenReleases: WhatsNew.unseenReleases,
            forcedIntro: forcedStartupIntro
        ) {
            DataIntegrityLog.breadcrumb("presenting sheet", tokens: ["sheet": intro.id])
            startupIntro = intro
        }
        checkedStartupIntros = true
    }
}

/// iOS drops an alert asked for while a sheet is up, and SwiftUI doesn't ask again. The restore offer often comes
/// then: iCloud finishes its first import after a startup intro, or the add sheet a widget opened, is on screen
/// (DIME-IOS-76, DIME-IOS-6A). The offer waits until the screen has been free for a second.
enum RestoreOfferGate {
    @MainActor
    static var isCovered: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController?.presentedViewController != nil }
    }
}

/// Tells the person when iCloud sync was paused to protect what's on this device, and when entries went missing
/// that no backup here can bring back. The restore offer, when there is one, goes first.
/// How the restore from the "data may be missing" offer ended.
private enum RestoredFromOffer: Identifiable {
    case restored(count: Int, stoppedRepeating: Int)
    case waitingForICloud
    case currencyChangeInProgress
    case failed

    var id: String {
        switch self {
        case let .restored(count, stoppedRepeating): return "restored-\(count)-\(stoppedRepeating)"
        case .waitingForICloud: return "waiting"
        case .currencyChangeInProgress: return "currency"
        case .failed: return "failed"
        }
    }
}

private struct DataSafetyAlerts: ViewModifier {
    @ObservedObject var dataController: DataController
    @ObservedObject var backupManager: BackupManager
    /// The sync notice waits for the welcome flow, so a new user isn't met by an alert.
    let holdsSyncNotice: Bool
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .background(
                Color.clear.alert(item: Binding(get: { backupManager.suggestedRestore == nil && !holdsSyncNotice ? dataController.syncPausedNotice : nil }, set: { if $0 == nil { dataController.syncPausedNotice = nil } })) { notice in
                    switch notice.reason {
                    case .noAccount:
                        return Alert(
                            title: Text("iCloud Sync is paused"),
                            message: Text("You're not signed in to iCloud, so your entries are kept only on this iPhone. Sign in to iCloud in the Settings app to sync them. Please don't delete Dime: that would remove them."),
                            dismissButton: .default(Text("OK"))
                        )
                    case .accountChanged:
                        return Alert(
                            title: Text("A different iCloud account is signed in"),
                            message: Text("To keep your entries safe, Dime has paused iCloud Sync and left everything on this iPhone as it was. To sync with this account, Dime backs up this iPhone first and starts syncing the next time you open it. If anything goes missing then, Dime offers to restore it."),
                            primaryButton: .default(Text("Sync With This Account")) {
                                backupManager.backUpNow { succeeded in
                                    // Without a fresh backup, switching could lose what only this iPhone has.
                                    if succeeded {
                                        dataController.useCurrentICloudAccount()
                                    }
                                }
                            },
                            secondaryButton: .cancel(Text("Not Now"))
                        )
                    }
                }
            )
            .background(
                Color.clear.alert(item: Binding(get: { backupManager.suggestedRestore == nil && dataController.syncPausedNotice == nil ? backupManager.unrecoverableLoss : nil }, set: { if $0 == nil { backupManager.acknowledgeUnrecoverableLoss() } })) { loss in
                    Alert(
                        title: Text("Some of your entries are missing"),
                        message: Text("Dime found \(loss.after) transactions, down from \(loss.before), and no backup on this iPhone has the rest. Please don't delete Dime or erase your data. Contact support, and we'll help get them back."),
                        primaryButton: .default(Text("Contact Support")) {
                            backupManager.acknowledgeUnrecoverableLoss()
                            SupportEmail(toAddress: "rafasohhh@gmail.com", subject: "Dime is missing entries (\(loss.source) \(loss.before)→\(loss.after))").send(openURL: openURL)
                        },
                        secondaryButton: .cancel(Text("OK"))
                    )
                }
            )
    }
}

/// Tells the person when their changes aren't reaching iCloud, so they don't believe iCloud has a copy it doesn't.
/// Its own modifier, because ContentView observes DataController and not the sync status inside it.
///
/// On a view of its own, like `DataSafetyAlerts`. Chained after the restore offer's `.alert(item:)` on the same
/// view, it replaced that one: from 3.1.1 the offer was never shown, so nobody could answer it and the same
/// backups were reported again at every update (DIME-IOS-76, DIME-IOS-6A).
private struct UploadBacklogAlert: ViewModifier {
    @ObservedObject var status: CloudSyncStatus
    /// The missing-data alert goes first; only one alert can show at a time.
    let isBlocked: Bool

    func body(content: Content) -> some View {
        content.background(Color.clear.alert(item: Binding(get: { isBlocked ? nil : status.uploadAlert }, set: { if $0 == nil { status.acknowledgeUploadAlert() } })) { alert in
            let since = alert.pendingSince.formatted(date: .abbreviated, time: .omitted)

            if alert.isQuotaExceeded {
                return Alert(
                    title: Text("Your iCloud storage is full"),
                    message: Text("Changes since \(since) are only on this device. They aren't syncing to your other devices or being kept in iCloud. Free up iCloud storage in the Settings app. Dime also keeps backups on this device in Settings › Data & Sync."),
                    dismissButton: .default(Text("OK"))
                )
            }

            return Alert(
                title: Text("Your changes aren't reaching iCloud"),
                message: Text("Changes since \(since) haven't synced to iCloud yet, so they're only on this device. Dime will keep trying, and keeps backups on this device in Settings › Data & Sync."),
                dismissButton: .default(Text("OK"))
            )
        })
    }
}

/// Installation-local progress from explicit, successfully saved creations in the app.
enum ReviewEngagement {
    enum Action {
        case expense, budget, template
    }

    static let scoreKey = "reviewEngagementScore"
    static let lastInvitationKey = "reviewLastInvitation"
    static let invitationsKey = "reviewInvitations"

    /// Total points needed for each invitation in turn. The score keeps counting across invitations.
    static let thresholds = [3, 30, 100]

    static func record(_ action: Action, defaults: UserDefaults = .standard) {
        guard defaults.integer(forKey: invitationsKey) < thresholds.count else { return }
        let points = action == .expense ? 1 : 2
        defaults.set(defaults.integer(forKey: scoreKey) + points, forKey: scoreKey)
    }

    static func isEligible(defaults: UserDefaults = .standard) -> Bool {
        let count = defaults.integer(forKey: invitationsKey)
        guard count < thresholds.count else { return false }
        return defaults.integer(forKey: scoreKey) >= thresholds[count]
    }

    static func markShown(defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(defaults.integer(forKey: invitationsKey) + 1, forKey: invitationsKey)
        defaults.set(now, forKey: lastInvitationKey)
    }
}

private struct ReviewInvitation: View {
    @Environment(\.openURL) private var openURL
    @AppStorage(ReviewEngagement.scoreKey) private var score = 0
    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .task(id: score) {
                guard score > 0, ReviewEngagement.isEligible() else { return }
                // Let the editor finish dismissing before presenting another modal.
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled, ReviewEngagement.isEligible(),
                      let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                          .first(where: { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }),
                      let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController,
                      root.presentedViewController == nil, root.viewIfLoaded?.window != nil else { return }

                let alert = UIAlertController(title: NSLocalizedString("Are you enjoying using Dime so far?", comment: ""), message: nil, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("Yes", comment: ""), style: .default) { [weak alert] _ in
                    guard let alert else { return }
                    afterDismissal(of: alert) {
                        guard scene.activationState == .foregroundActive else { return }
                        SKStoreReviewController.requestReview(in: scene)
                    }
                })
                alert.addAction(UIAlertAction(title: NSLocalizedString("No", comment: ""), style: .default) { [weak alert] _ in
                    guard let alert else { return }
                    afterDismissal(of: alert) {
                        guard scene.activationState == .foregroundActive, root.presentedViewController == nil else { return }
                        let feedback = UIAlertController(title: NSLocalizedString("Would you like to tell us what we could improve?", comment: ""), message: nil, preferredStyle: .alert)
                        feedback.addAction(UIAlertAction(title: NSLocalizedString("Send feedback", comment: ""), style: .default) { _ in
                            SupportEmail(toAddress: "rafasohhh@gmail.com", subject: String(localized: "Dime feedback")).send(openURL: openURL)
                        })
                        feedback.addAction(UIAlertAction(title: NSLocalizedString("Done", comment: ""), style: .cancel))
                        root.present(feedback, animated: true)
                    }
                })
                root.present(alert, animated: true) { ReviewEngagement.markShown() }
            }
    }

    private func afterDismissal(of alert: UIAlertController, perform action: @escaping () -> Void) {
        DispatchQueue.main.async {
            if let transition = alert.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { _ in action() }
            } else {
                action()
            }
        }
    }
}
