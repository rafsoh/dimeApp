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

@main
struct DimeMacApp: App {
    @NSApplicationDelegateAdaptor(DimeMacAppDelegate.self) private var appDelegate
    @StateObject private var dataController: DataController
    @StateObject private var model: MacModel
    @StateObject private var onboarding: MacOnboarding
    @AppStorage("macShowsMenuBarExtra") private var showsMenuBar = true
    @AppStorage("colourScheme", store: dimeDefaults) private var colourScheme = 0

    init() {
        MacSentry.start()
        // A Mac has no "protected data" lock like an iPhone's: files are readable whenever the user is signed in.
        DataController.isProtectedDataAvailable = { true }
        MacDemo.prepareDefaults()
        let data = DataController.shared
        _dataController = StateObject(wrappedValue: data)
        _model = StateObject(wrappedValue: MacModel(data: data))
        _onboarding = StateObject(wrappedValue: MacOnboarding(data: data))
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
                }
            }
                .environment(\.managedObjectContext, dataController.container.viewContext)
                .environmentObject(dataController)
                .environmentObject(model)
                .frame(minWidth: 1000, minHeight: 540)
                .preferredColorScheme(scheme)
                .focusEffectDisabled()
                .onAppear { applyAppearance() }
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
                Button("New Transaction") { model.editor = EditorRequest() }.keyboardShortcut("n", modifiers: .command)
                Button("New Income") { model.editor = EditorRequest(income: true) }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New Transfer") { model.editor = EditorRequest(transfer: true) }.keyboardShortcut("t", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Duplicate") {
                    if let transaction = model.selectedTransaction, !transaction.isTransfer {
                        model.duplicate(transaction, undoManager: NSApp.keyWindow?.undoManager)
                    }
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(model.selection == nil)
                Button("Delete Transaction") {
                    // Menu shortcuts come before text fields: in one, ⌘⌫ keeps its usual meaning.
                    if NSApp.keyWindow?.firstResponder is NSText {
                        NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
                    } else if let transaction = model.selectedTransaction {
                        model.delete(transaction, undoManager: NSApp.keyWindow?.undoManager)
                    }
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.selection == nil)
            }
            CommandGroup(after: .sidebar) {
                Button(model.showsInspector ? "Hide Details" : "Show Details") { model.showsInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }

        // A plain window, not the Settings scene: the Settings scene keeps a toolbar title bar that clips the tabs
        // and draws a hairline under them. Dime > Settings… (⌘,) opens this one instead.
        Window("Settings", id: SettingsView.windowID) {
            SettingsView()
                .environmentObject(dataController)
                .environmentObject(model)
                .preferredColorScheme(scheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        // Hidden during onboarding: a transaction logged then would look like data arriving from iCloud.
        MenuBarExtra(isInserted: Binding(get: { showsMenuBar && !onboarding.isActive }, set: { showsMenuBar = $0 })) {
            QuickAddView()
                .environmentObject(dataController)
                .environmentObject(model)
                .preferredColorScheme(scheme)
                .focusEffectDisabled()
                .onAppear { applyAppearance() }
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
