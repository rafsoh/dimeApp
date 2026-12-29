//
//  dimeApp.swift
//  dime
//
//  Created by Rafael Soh on 11/7/22.
//

import Combine
import SwiftUI

@main
struct dimeApp: App {
    @StateObject var dataController: DataController
    @StateObject var unlockManager: UnlockManager
    @StateObject var appLockVM = AppLockViewModel.shared
    @StateObject var tabBarManager = TabBarManager()

    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            Group {
                if let failure = dataController.storeLoadFailure {
                    // Never a crash: people whose store won't open would otherwise delete the app to get past it.
                    StoreLoadFailedView(failure: failure) {
                        dataController.retryLoadingStore()
                    }
                } else if dataController.storeActivity != .ready {
                    // Nothing reads the store until it's open; the status at the top of the window says why.
                    StoreOpeningView()
                } else {
                    ContentView()
                }
            }
            .environment(\.managedObjectContext, dataController.container.viewContext)
            .environmentObject(appLockVM)
            .environmentObject(dataController)
            .environmentObject(unlockManager)
            .environmentObject(tabBarManager)
        }
    }

    init() {
        // Before the store opens, so a migration failure is reported with the crash that follows it.
        SentryBootstrap.start()

        // Read when the store fails to open, so the report says whether the device was still locked.
        DataController.isProtectedDataAvailable = { UIApplication.shared.isProtectedDataAvailable }

        let dataController = DataController.shared
        WatchBridge.shared.start()
//        let dataController = DataController()
        let unlockManager = UnlockManager(dataController: dataController)

        _dataController = StateObject(wrappedValue: dataController)
        _unlockManager = StateObject(wrappedValue: unlockManager)

        // Asking Apple Intelligence whether it's available can block, so the answer is ready before a screen needs it.
        AutoCategorizer.startCheckingAvailability()

        UITableView.appearance().backgroundColor = .clear

        #if DEBUG
        // Launch with `-appFont <AppFont raw value>`, e.g. `-appFont 1` for Allo, `-appFont 0` for SF Pro Rounded.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-appFont"), index + 1 < arguments.count, let font = Int(arguments[index + 1]) {
            UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(font, forKey: AppFont.storageKey)
        }
        #endif

        UINavigationBar.appearance().largeTitleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont.rounded(ofSize: 34, weight: .bold))
        ]
        UINavigationBar.appearance().titleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: UIFont.rounded(ofSize: 17, weight: .semibold))
        ]

        KeyboardHeightCache.shared.start()

        // Categorises transactions queued by Shortcuts, widgets and recurring transactions.
        AutoCategorizer.shared.start()

        // The New Expense control (Control Center, Lock Screen, Action Button) runs
        // OpenNewExpenseIntent in the app; route it through the same dimeapp://newExpense
        // link the widgets use, so app lock and the add sheet behave the same way.
        NewExpenseLauncher.open = {
            UIApplication.shared.open(NewExpenseLauncher.url)
        }

        // A store that failed to open gets another try once the device is unlocked or Dime comes back, so the
        // person isn't left on the error screen when what stopped it has passed (DIME-IOS-2S).
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            DataController.shared.retryLoadingStoreIfItFailed(trigger: "unlocked")
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            DataController.shared.retryLoadingStoreIfItFailed(trigger: "foreground")
        }
    }
}

/// A link that opened the app before its views were ready: a widget's or a Home Screen quick action's, while
/// the store was still opening, or one that arrived during onboarding. The home screen opens it when it appears.
enum PendingLaunchURL {
    private static var url: URL?

    static var isHolding: Bool {
        url != nil
    }

    static func hold(_ url: URL) {
        self.url = url
    }

    static func take() -> URL? {
        defer { url = nil }
        return url
    }
}

/// The window while the store opens: the app's background, so it reads as the launch screen continuing. What's
/// happening is shown at the top of the screen by `DataStatusPresenter`.
struct StoreOpeningView: View {
    var body: some View {
        Color.PrimaryBackground
            .ignoresSafeArea()
            .onOpenURL { url in
                PendingLaunchURL.hold(url)
            }
    }
}

/// What the toast at the top of the screen says while Dime opens its data or brings it up to date with iCloud.
/// It appears only when that lasts long enough to notice, so a quick launch shows nothing. Shown through `Toasts`.
final class DataStatusPresenter {
    enum Status: Equatable {
        case opening
        case updating
        case syncing
        case synced
        case offline
        case syncProblem

        var title: LocalizedStringKey {
            switch self {
            case .opening: return "Opening your data…"
            case .updating: return "Updating your data…"
            case .syncing: return "Syncing"
            case .synced: return "Up to date"
            case .offline: return "Offline: showing this iPhone's data"
            case .syncProblem: return "iCloud sync hit a problem"
            }
        }

        /// Nil shows a spinner.
        var systemImage: String? {
            switch self {
            case .opening, .updating, .syncing: return nil
            case .synced: return "checkmark.icloud.fill"
            case .offline: return "icloud.slash.fill"
            case .syncProblem: return "exclamationmark.icloud.fill"
            }
        }

        var color: Color {
            switch self {
            case .opening, .updating, .syncing, .offline: return Color.SubtitleText
            case .synced: return Color.IncomeGreen
            case .syncProblem: return Color.AlertRed
            }
        }

        var toast: ToastMessage {
            ToastMessage(title, systemImage: systemImage, color: color, id: "data." + token)
        }

        /// A token for breadcrumbs.
        var token: String {
            switch self {
            case .opening: return "opening"
            case .updating: return "updating"
            case .syncing: return "syncing"
            case .synced: return "synced"
            case .offline: return "offline"
            case .syncProblem: return "syncProblem"
            }
        }
    }

    static let shared = DataStatusPresenter()

    /// Shown as the lasting toast; a brief one, such as a missing amount, goes over it for its time.
    private(set) var status: Status? {
        didSet {
            if status != oldValue {
                Toasts.shared.setStatus(status?.toast)
            }
        }
    }

    /// Quicker than this, and nothing is shown.
    private static let appearDelay: TimeInterval = 0.6
    /// Once shown, at least this long, so it can be read.
    private static let minimumVisible: TimeInterval = 1.2
    /// iCloud can take minutes over a big first import. The status goes after this; Settings still shows it.
    private static let syncingLimit: TimeInterval = 45

    private var wanted: Status?
    private var shownAt: Date?
    private var pendingShow: DispatchWorkItem?
    private var pendingHide: DispatchWorkItem?
    private var syncingLimitReached = false
    private var toldOffline = false
    private var toldSyncProblem = false
    private var cancellables: Set<AnyCancellable> = []

    private let syncStatus: CloudSyncStatus

    init(dataController: DataController = .shared) {
        syncStatus = dataController.syncStatus

        Publishers.CombineLatest4(dataController.$storeActivity, dataController.$isWaitingForICloud, dataController.$isOnline, dataController.syncStatus.isImporting)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] activity, waiting, online, importing in
                self?.update(activity: activity, waitingForICloud: waiting, online: online, importing: importing)
            }
            .store(in: &cancellables)

        dataController.$lastSyncFailure
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.showSyncProblem()
            }
            .store(in: &cancellables)
    }

    private func update(activity: DataController.StoreActivity, waitingForICloud: Bool, online: Bool, importing: Bool) {
        if online {
            toldOffline = false
        }

        let next: Status?
        switch activity {
        case .opening:
            next = .opening
        case .updating:
            next = .updating
        case .ready:
            // "Syncing" follows an import CloudKit is actually running. It used to follow the recurring gate,
            // which closes at every launch and return to the foreground and waits for an import that iOS often
            // never runs when nothing changed elsewhere: the status spun until its limit hid it, with no
            // "Up to date".
            if importing {
                next = .syncing
            } else if waitingForICloud, !online {
                next = toldOffline ? nil : .offline
            } else {
                next = nil
            }
        }

        transition(to: next)
    }

    private func transition(to next: Status?) {
        guard next != wanted else {
            return
        }

        wanted = next
        pendingShow?.cancel()
        pendingShow = nil

        if next != .syncing {
            syncingLimitReached = false
        }

        guard let next else {
            // Finished. When the person watched it sync, say so before going, unless the import failed: the
            // sync problem takes its place.
            if status == .syncing, !syncStatus.lastImportFailed {
                show(.synced)
                hide(after: 1.5)
            } else if status != nil, status != .syncProblem, status != .offline {
                hide(after: remainingMinimum)
            }
            return
        }

        if status == .syncProblem {
            // The problem stays up for its time; hiding it then shows what's wanted.
            return
        }

        if status != nil {
            // Already showing: change in place, so it doesn't flicker out and back.
            show(next)
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.wanted == next else {
                    return
                }
                self.show(next)
            }
            pendingShow = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.appearDelay, execute: work)
        }
    }

    private func show(_ next: Status) {
        guard !(next == .syncing && syncingLimitReached) else {
            return
        }

        pendingHide?.cancel()
        pendingHide = nil

        if status == nil {
            shownAt = Date()
        }

        if status != next {
            DataIntegrityLog.breadcrumb("status shown", tokens: ["status": next.token])
        }

        status = next

        switch next {
        case .offline:
            toldOffline = true
            hide(after: 3)
        case .syncProblem:
            hide(after: 4)
        case .syncing:
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.syncingLimit) { [weak self] in
                guard let self, self.status == .syncing else {
                    return
                }
                self.syncingLimitReached = true
                DataIntegrityLog.breadcrumb("status hidden: still syncing", numbers: ["seconds": Int(Self.syncingLimit)])
                self.hide(after: 0)
            }
        default:
            break
        }
    }

    /// Once per launch: Settings › iCloud Sync says what went wrong for as long as it lasts.
    private func showSyncProblem() {
        guard !toldSyncProblem, wanted != .opening, wanted != .updating else {
            return
        }

        toldSyncProblem = true
        show(.syncProblem)
    }

    private var remainingMinimum: TimeInterval {
        // The welcome page follows a first launch's "Opening your data…": gone at once, so it doesn't cover the page.
        if status == .opening, Onboarding.showsAtLaunch {
            return 0
        }

        guard let shownAt else {
            return 0
        }
        return max(0, Self.minimumVisible - Date().timeIntervalSince(shownAt))
    }

    private func hide(after delay: TimeInterval) {
        pendingHide?.cancel()

        let work = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }

            self.status = nil
            self.shownAt = nil

            // Something still wanted, such as syncing after the problem was shown, gets its turn.
            if let wanted = self.wanted, wanted != .offline {
                self.show(wanted)
            }
        }

        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// Shown when the store can't be opened. Nothing is changed or deleted; the file stays as it was.
struct StoreLoadFailedView: View {
    let failure: DataController.StoreLoadFailure
    let retry: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var isRetrying = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 44, weight: .regular))
                .foregroundColor(Color.SubtitleText)
                .accessibilityHidden(true)

            Text("Dime couldn't open your data")
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .multilineTextAlignment(.center)

            Text(failure.isOutOfSpace
                ? LocalizedStringKey("This device is out of storage, so Dime can't open your data. Your entries are still here. Free up some space in the Settings app, then try again. Please don't delete Dime: that would remove them.")
                : LocalizedStringKey("Your entries are still on this device, and nothing has been changed or deleted. Please don't delete Dime: that would remove them. Try again, or contact support if this keeps happening."))
                .font(.app(.body))
                .foregroundColor(Color.SubtitleText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                isRetrying = true
                // Lets the button show its state before the main thread opens the store.
                DispatchQueue.main.async {
                    retry()
                    isRetrying = false
                }
            } label: {
                Text(isRetrying ? LocalizedStringKey("Trying Again…") : LocalizedStringKey("Try Again"))
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryBackground)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.DarkBackground, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isRetrying)
            .padding(.top, 8)

            Button {
                SupportEmail(toAddress: "rafasohhh@gmail.com", subject: String(localized: "Dime couldn't open my data (\(failure.domain) \(failure.code))")).send(openURL: openURL)
            } label: {
                Text("Contact Support")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)

            Text(String(localized: "\(failure.domain) (\(failure.code))"))
                .font(.app(.caption))
                .foregroundColor(Color.SubtitleText)
                .textSelection(.enabled)
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.PrimaryBackground.ignoresSafeArea())
    }
}
