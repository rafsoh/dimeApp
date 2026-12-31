//
//  DimeMacApp.swift
//  DimeMac
//
//  The native Mac app: the main window, Settings, the menu bar quick add, and the store check window for
//  troubleshooting sync. It opens the same store as the iPhone app through DataController.
//

import SwiftUI

/// Brings Dime to the front on launch, so its window shows above other apps instead of waiting behind them
/// for a Dock click.
final class DimeMacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MacAppLock.shared.start()
        MacBackups.shared.start()
        MacReminders.shared.start()
        AutoCategorizer.startCheckingAvailability()
        AutoCategorizer.shared.start()
        // The demo leaves the App Store alone until its window is opened.
        if !MacDemo.isRequested { _ = TipJarView.manager }
        // Opened by an AI agent's request, it does that behind whatever the person is doing.
        let isForAgent = AgentChanges.isWaitedFor
        AgentChanges.shared.start()
        guard !isForAgent else { return NSApp.hide(nil) }
        NSApp.activate(ignoringOtherApps: true)
        // Launched from a terminal or a script, macOS 14 may refuse to activate Dime, leaving its window
        // behind other apps. Ordering the main window front regardless brings it into view either way.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let mainWindow = NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) }
            mainWindow?.deminiaturize(nil)
            if MacDemo.isStoreShots, let window = mainWindow {
                // The App Store screenshots: the default size, whatever size the window was saved at.
                window.setContentSize(NSSize(width: 1280, height: 800))
                window.center()
            }
            mainWindow?.makeKeyAndOrderFront(nil)
            mainWindow?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
}

/// Started by `DimeMacLauncher` in AgentConnector.swift.
struct DimeMacApp: App {
    @NSApplicationDelegateAdaptor(DimeMacAppDelegate.self) private var appDelegate
    @StateObject private var dataController: DataController
    @StateObject private var model: MacModel
    @StateObject private var onboarding: MacOnboarding
    @ObservedObject private var appLock = MacAppLock.shared
    @AppStorage("macShowsMenuBarExtra") private var showsMenuBar = true
    @AppStorage("colourScheme", store: dimeDefaults) private var colourScheme = 0

    init() {
        MacSentry.start()
        // A Mac has no "protected data" lock like an iPhone's: files are readable whenever the user is signed in.
        DataController.isProtectedDataAvailable = { true }
        MacDemo.prepareDefaults()
        AppFont.registerBundledFaces()
        let data = DataController.shared
        let model = MacModel(data: data)
        let onboarding = MacOnboarding(data: data)
        _dataController = StateObject(wrappedValue: data)
        _model = StateObject(wrappedValue: model)
        _onboarding = StateObject(wrappedValue: onboarding)
        QuickAddShortcut.shared.start(data: data, model: model, onboarding: onboarding)
    }

    private var scheme: ColorScheme? {
        switch colourScheme {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    /// The menu bar panel ignores `preferredColorScheme`, so Dime's light or dark
    /// choice is set app-wide; 0 follows the system.
    private func applyAppearance() {
        switch colourScheme {
        case 1: NSApp.appearance = NSAppearance(named: .aqua)
        case 2: NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    var body: some Scene {
        // A WindowGroup, not a Window: macOS reopens it on launch and from the Dock even when it was closed
        // last time, which a single Window scene didn't (the window sometimes never appeared). New Window is
        // removed from the File menu, so in practice there's one.
        WindowGroup("Dime", id: "main") {
            Group {
                if onboarding.isActive {
                    MacOnboardingView(onboarding: onboarding)
                } else {
                    RootView()
                        .modifier(BackupSafety(data: dataController, status: dataController.syncStatus))
                }
            }
                .environment(\.managedObjectContext, dataController.container.viewContext)
                .environmentObject(dataController)
                .environmentObject(model)
                .frame(minWidth: 700, minHeight: 540)
                .preferredColorScheme(scheme)
                .dmFontDesign()
                .focusEffectDisabled()
                .onAppear { applyAppearance(); model.openMainWindows += 1 }
                .onDisappear { model.openMainWindows -= 1 }
                .onChange(of: colourScheme) { applyAppearance() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                OpenSettingsButton()
            }
            CommandGroup(replacing: .newItem) {
                NewItemCommands(isEnabled: !onboarding.isActive && !appLock.isLocked)
                    .environmentObject(model)
            }
            CommandMenu("Transaction") {
                TransactionCommands(isEnabled: !onboarding.isActive && !appLock.isLocked)
                    .environmentObject(model)
            }
            CommandGroup(replacing: .help) {
                HelpCommands()
            }
            CommandGroup(after: .sidebar) {
                ViewCommands()
                    .environmentObject(model)
                    .disabled(onboarding.isActive || appLock.isLocked)
            }
        }

        // A plain window, not the Settings scene: the Settings scene keeps a toolbar title bar that clips the tabs
        // and draws a hairline under them. Dime > Settings… (⌘,) opens this one instead.
        Window("Settings", id: SettingsView.windowID) {
            SettingsView()
                .environmentObject(dataController)
                .environmentObject(model)
                .preferredColorScheme(scheme)
                .dmFontDesign()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Tip Jar", id: TipJarView.windowID) {
            TipJarView(manager: TipJarView.manager)
                .preferredColorScheme(scheme)
                .dmFontDesign()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        // Help > Tip Jar is where it's listed.
        .commandsRemoved()

        // Hidden during onboarding: a transaction logged then would look like data arriving from iCloud.
        MenuBarExtra(isInserted: Binding(get: { showsMenuBar && !onboarding.isActive }, set: { showsMenuBar = $0 })) {
            QuickAddView()
                .environmentObject(dataController)
                .environmentObject(model)
                .preferredColorScheme(scheme)
                .dmFontDesign()
                .focusEffectDisabled()
                .onAppear { applyAppearance(); MacAppLock.shared.lockIfExpired() }
        } label: {
            MenuBarLabel()
                .environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Window("Store Check", id: "store-check") {
            StoreCheckView()
                .environment(\.managedObjectContext, dataController.container.viewContext)
                .environmentObject(dataController)
                .frame(minWidth: 520, minHeight: 420)
        }
        .windowResizability(.contentMinSize)
    }
}

/// File > New Transaction, New Income and New Transfer. They work with the window closed too: it opens first, and
/// the editor follows once it's there.
private struct NewItemCommands: View {
    let isEnabled: Bool
    @TracksIncome private var tracksIncome
    @AppStorage(ReceiptScanner.enabledKey, store: dimeDefaults) private var scansReceipts = false
    @EnvironmentObject private var model: MacModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Button("New Transaction") { open(EditorRequest()) }.keyboardShortcut("n", modifiers: .command)
            if tracksIncome {
                Button("New Income") { open(EditorRequest(income: true)) }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            Button("New Transfer") { open(EditorRequest(transfer: true)) }.keyboardShortcut("t", modifiers: [.command, .shift])
            if scansReceipts {
                Button("Scan Receipt") { scanReceipt() }.disabled(!ReceiptScanner.shared.canScan)
            }
        }
        .disabled(!isEnabled)
    }

    /// Its row is at the top of the Log, in the main window.
    private func scanReceipt() {
        if model.openMainWindows == 0 { openWindow(id: "main") } else { model.mainWindow?.makeKeyAndOrderFront(nil) }
        model.page = .log
        ReceiptScans.pick()
    }

    private func open(_ request: EditorRequest) {
        guard model.openMainWindows == 0 else {
            // It opens in the main window, which may be behind Settings or in the Dock.
            model.mainWindow?.deminiaturize(nil)
            model.mainWindow?.makeKeyAndOrderFront(nil)
            model.startNew(request)
            return
        }
        openWindow(id: "main")
        // The sheet needs the window: it's set once the window has had a moment to appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.editor = request }
    }
}

/// The Transaction menu. It watches the selection itself: worked out in the scene's body instead, the menu kept what
/// was selected when it was first built, which was nothing, and every item stayed dimmed.
private struct TransactionCommands: View {
    let isEnabled: Bool
    @EnvironmentObject private var model: MacModel

    var body: some View {
        TransactionMenu(transactions: isEnabled ? model.menuTransactions : [], inMenuBar: true)
    }
}

/// The View menu: the four pages, the sidebar, and the period, so every one has a shortcut that works
/// with the sidebar hidden too.
private struct ViewCommands: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.openWindow) private var openWindow

    /// A page or view picked from the menu is there to see, with the window closed, in the Dock or behind Settings too.
    private func show(_ open: () -> Void) {
        change(open)
        guard model.openMainWindows > 0 else { return openWindow(id: "main") }
        model.mainWindow?.deminiaturize(nil)
        model.mainWindow?.makeKeyAndOrderFront(nil)
    }

    /// A sheet belongs to the page under it: changing the page would close it and lose what's typed.
    private func change(_ change: () -> Void) {
        if model.isShowingSheet { NSSound.beep() } else { change() }
    }

    var body: some View {
        ForEach(MacPage.allCases) { page in
            Button(page.title) { show { model.open(page) } }.keyboardShortcut(page.shortcut, modifiers: .command)
        }
        // The first five views carry on from the pages: ⌘5 to ⌘9.
        let views = Array(model.savedViews.views.prefix(5).enumerated())
        if !views.isEmpty {
            Divider()
            ForEach(views, id: \.element.id) { index, view in
                Button { show { model.open(view) } } label: { Text(verbatim: view.name) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 5))), modifiers: .command)
            }
        }
        Divider()
        Button(model.sidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
            withAnimation(model.sidebarMotion) { model.toggleSidebar() }
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        Divider()
        Button("Back") { change { model.goBack() } }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!model.canGoBack)
        Button("Forward") { change { model.goForward() } }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!model.canGoForward)
        Divider()
        // The Log and Insights step through weeks, months or years; Plan and Accounts have no period.
        let hasPeriod = model.page == .log || model.page == .insights
        ForEach(Array([Span.day, .week, .month, .quarter, .year].enumerated()), id: \.element) { index, kind in
            Toggle(kind.title, isOn: Binding { hasPeriod && model.span == kind } set: { _ in change { model.show(kind) } })
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
                .disabled(!hasPeriod)
        }
        Divider()
        Button("Previous Period") { change { model.offset -= 1 } }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!hasPeriod)
        Button("Next Period") { change { model.offset += 1 } }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!hasPeriod || !model.canStepForward)
        Button("Current Period") { change { model.offset = 0 } }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(!hasPeriod || model.offset == 0)
    }
}
