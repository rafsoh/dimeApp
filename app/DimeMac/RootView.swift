//
//  RootView.swift
//  DimeMac
//
//  The window: a white sidebar with the four pages and the accounts, a hairline, and the page. There's no title
//  bar strip: the traffic lights sit over the sidebar and each page's title row lines up with them.
//

import CoreData
import SwiftUI

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager
    @State private var switchBackupFailed = false

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible {
                Sidebar()
                    .frame(width: DM.sidebarWidth)
                    .transition(.move(edge: .leading))
            }
            Group {
                // Until the store is open, an empty page would look like everything was lost.
                if data.storeLoadFailure != nil {
                    StoreStateView(title: String(localized: "Dime couldn’t open your data"),
                                   message: String(localized: "Nothing has been deleted. Try again, or restart your Mac if it keeps happening.")) {
                        Button("Try Again") { data.retryLoadingStore() }.buttonStyle(PrimaryButtonStyle())
                    }
                } else if data.storeActivity == .updating {
                    StoreStateView(title: String(localized: "Updating your data"), message: String(localized: "This takes a moment after an update."), isWorking: true) { EmptyView() }
                } else if data.storeActivity == .opening {
                    StoreStateView(title: String(localized: "Opening Dime"), message: "", isWorking: true) { EmptyView() }
                } else {
                    page
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DM.background)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { model.windowResized(to: proxy.size.width) }
                .onChange(of: proxy.size.width) { _, width in
                    // Not during the layout pass that measured it.
                    DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.15)) { model.windowResized(to: width) } }
                }
        })
        .background(WindowConfigurator())
        #if DEBUG
        .onAppear {
            ClickProbe.startIfRequested(model: model)
            // `-macSettings YES -macSettingsTab 2` opens Settings on a tab, for screenshots.
            if MacDemo.isRequested, ProcessInfo.processInfo.arguments.contains("-macSettings") { openWindow(id: SettingsView.windowID) }
        }
        #endif
        .background { switchFailedAlert }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $model.editor) { request in
            TransactionEditor(request: request, undoManager: undoManager)
                .environmentObject(model)
                .environmentObject(data)
        }
        .alert(item: $data.syncPausedNotice) { notice in
            switch notice.reason {
            case .noAccount:
                return Alert(
                    title: Text("iCloud Sync is paused"),
                    message: Text("You're not signed in to iCloud, so your entries are kept only on this Mac. Sign in to iCloud in System Settings to sync them with your iPhone."),
                    dismissButton: .default(Text("OK"))
                )
            case .accountChanged:
                return Alert(
                    title: Text("A different iCloud account is signed in"),
                    message: Text("To keep your entries safe, Dime has paused iCloud Sync and left everything on this Mac as it was. To sync with this account, Dime backs up this Mac first and starts syncing the next time you open it. If entries are missing after that, add them back in Settings › Data."),
                    primaryButton: .default(Text("Sync With This Account")) {
                        BackupManager.shared.backUpNow { succeeded in
                            // Without a fresh backup, switching could lose what only this Mac has.
                            if succeeded {
                                data.useCurrentICloudAccount()
                            } else {
                                switchBackupFailed = true
                            }
                        }
                    },
                    secondaryButton: .cancel(Text("Not Now"))
                )
            }
        }
    }

    /// On its own view, so it can follow the alert that started the backup.
    private var switchFailedAlert: some View {
        Color.clear.alert("Dime couldn’t back up this Mac", isPresented: $switchBackupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Nothing has changed, and iCloud Sync is still paused. Make sure this Mac has free space, then reopen Dime to try again.")
        }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .log: LogPage()
        case .insights: InsightsPage()
        case .plan: PlanPage()
        case .accounts: AccountsPage()
        }
    }
}

/// What the window shows while the store opens or updates, or when it couldn't be opened.
private struct StoreStateView<Actions: View>: View {
    let title: String
    let message: String
    var isWorking = false
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            if isWorking { ProgressView().controlSize(.small).padding(.bottom, 14) }
            Text(title).dmText(.heading)
            if !message.isEmpty {
                Text(message).dmText(.body).foregroundStyle(DM.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 320).padding(.top, 4)
            }
            actions.padding(.top, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let _ = model.revision
        let summary = model.balances
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                IconButton(symbol: "sidebar.left", help: String(localized: "Hide Sidebar")) {
                    withAnimation(DMMotion.open) { model.toggleSidebar() }
                }
                .clickProbe("hideSidebar")
            }
            .frame(height: DM.topBar)
            .padding(.trailing, 12)

            VStack(spacing: 0) {
                // Accounts is the heading below.
                ForEach(MacPage.allCases.filter { $0 != .accounts }) { page in
                    SidebarRow(title: page.title, isOn: model.page == page, action: { model.page = page }) {
                        DimeIcon(page.symbol, size: 16)
                    } trailing: { EmptyView() }
                    // ⌘1 to ⌘4 are in the View menu, so they work with the sidebar hidden too.
                    .help("\(page.title) (⌘\(String(page.shortcut.character)))")
                }
            }
            .padding(.top, 8)
            .padding(.horizontal, 12)

            AccountsHeading(isOn: model.page == .accounts && model.selectedAccountKey.isEmpty) {
                model.selectedAccountKey = ""
                model.page = .accounts
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(model.everydayChoices) { choice in
                        let balance = summary.balances[choice.key]?.value ?? 0
                        SidebarRow(title: choice.name, isVerbatim: true, isOn: model.page == .accounts && model.selectedAccountKey == choice.key) {
                            model.selectedAccountKey = choice.key
                            model.page = .accounts
                        } icon: {
                            AccountSymbol(symbol: choice.symbol)
                        } trailing: {
                            let code = model.currency(of: choice)
                            Group {
                                // Millions are shortened, so the account's name keeps its room.
                                if abs(balance) >= 1_000_000 {
                                    Text(verbatim: MoneyText.short(balance, currencyCode: code)).dmText(.detail).foregroundStyle(DM.secondary)
                                } else {
                                    MoneyText(amount: balance, currencyCode: code, sign: balance < 0 ? .expense : .none, colour: DM.secondary, style: .detail)
                                }
                            }
                            .minimumScaleFactor(0.8)
                            .layoutPriority(1)
                            .help(MoneyText.string(balance, currencyCode: code, sign: balance < 0 ? .expense : .none))
                        }
                        .help(choice.name)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(DM.sidebar)
    }
}

/// "Accounts" above the accounts: a heading that opens the page with all of them.
private struct AccountsHeading: View {
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("Accounts").dmText(.detail, .medium)
                DimeIcon("chevron.right", size: 10).opacity(isHovered || isOn ? 1 : 0)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered || isOn ? DM.ink : DM.secondary)
            .padding(.horizontal, 10)
            .frame(height: DM.sidebarRow)
            .background(isOn ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help("Accounts (⌘4)")
        .accessibilityAddTraits(isOn ? [.isHeader, .isSelected] : .isHeader)
    }
}

private struct SidebarRow<Icon: View, Trailing: View>: View {
    let title: String
    /// True for an account's name, which is the person's own words.
    var isVerbatim = false
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    @State private var isHovered = false
    @DMMetric private var height = DM.sidebarRow

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                icon.foregroundStyle(isOn ? DM.ink : DM.secondary).padding(.trailing, 10)
                (isVerbatim ? Text(verbatim: title) : Text(LocalizedStringKey(title)))
                    .dmText(.body, .medium)
                    .foregroundStyle(DM.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            // On the sidebar's grey, a hover is half a selection.
            .background(DM.selection.opacity(isOn ? 1 : (isHovered ? 0.5 : 0)), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
    }
}

/// When the sidebar is hidden, the page's header gets a button to bring it back.
struct ShowSidebarButton: View {
    @EnvironmentObject private var model: MacModel

    var body: some View {
        if !model.sidebarVisible {
            IconButton(symbol: "sidebar.left", help: String(localized: "Show Sidebar")) {
                withAnimation(DMMotion.open) { model.toggleSidebar() }
            }
            .clickProbe("showSidebar")
        }
    }
}

/// Settings: no visible title bar, title or hairline; just the window buttons and the tab switcher.
struct SettingsWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguratorView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ConfiguratorView: NSView {
        private var observers: [NSObjectProtocol] = []

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func layout() {
            super.layout()
            placeTrafficLights()
        }

        /// Level with the tabs, as in the main window.
        private func placeTrafficLights() {
            if let window { WindowConfigurator.ConfiguratorView.placeTrafficLights(in: window) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didChangeScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.placeTrafficLights()
                })
            }
            // AppKit also lays them out again when the title changes, which is on every switch of tab.
            for view in WindowConfigurator.ConfiguratorView.trafficLightViews(in: window) {
                view.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { [weak self] _ in
                    DispatchQueue.main.async { self?.placeTrafficLights() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.placeTrafficLights() }
            // One plain background from the top edge down: the title is hidden (it's still set, for VoiceOver and
            // the Window menu) and the tabs sit where a title bar would be. The empty areas still drag the window.
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.backgroundColor = .textBackgroundColor
            window.toolbar = nil
        }
    }
}

/// The black New button that every page shares, with ⌘N.
struct NewTransactionButton: View {
    @EnvironmentObject private var model: MacModel
    var title = String(localized: "New")

    var body: some View {
        Button {
            model.editor = EditorRequest()
        } label: {
            HStack(spacing: 5) {
                DimeIcon("plus", size: 13)
                Text(title)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .fixedSize()
        .help("New Transaction (⌘N)")
        .accessibilityIdentifier("newTransaction")
        .clickProbe(title == String(localized: "New") ? "newTransaction" : "newTransactionEmpty")
    }
}

/// The window has no title bar strip: the page draws from the top edge and the traffic lights sit centred on each
/// page's 52 pt title row. It deliberately has no NSToolbar. With one, the scroll view below each header is stretched
/// up under the toolbar and takes the clicks meant for the header's controls, which is how Insights, Plan and Accounts
/// went dead with the sidebar hidden (`-macClickProbe -legacyToolbar` shows it).
struct WindowConfigurator: NSViewRepresentable {
    @EnvironmentObject private var model: MacModel

    func makeNSView(context: Context) -> NSView {
        let view = ConfiguratorView()
        view.onFullScreenChange = { [weak model] isFullScreen in model?.isFullScreen = isFullScreen }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ConfiguratorView: NSView {
        var onFullScreenChange: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []

        /// The title row's height, and where the traffic lights' left edge sits, as in the design.
        static let titleRowHeight: CGFloat = 52
        static let trafficLightsInset: CGFloat = 20

        /// Only for comparing against the old window in tests: `-legacyToolbar` puts the empty toolbar back.
        private var usesLegacyToolbar: Bool {
            #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-legacyToolbar")
            #else
            false
            #endif
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            if usesLegacyToolbar {
                if window.toolbar == nil {
                    window.toolbar = NSToolbar(identifier: "DimeMainWindow")
                    window.toolbarStyle = .unified
                }
            } else {
                window.toolbar = nil
                let names: [Notification.Name] = [
                    NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                    NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                    NSWindow.didExitFullScreenNotification, NSWindow.didChangeScreenNotification,
                ]
                for name in names {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        self?.placeTrafficLights()
                    })
                }
                DispatchQueue.main.async { [weak self] in self?.placeTrafficLights() }
            }
            for (name, isFullScreen) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.onFullScreenChange?(isFullScreen)
                })
            }
            onFullScreenChange?(window.styleMask.contains(.fullScreen))
            #if DEBUG
            // For UI tests and screenshots: `-macWindowSize 700x600` opens the window at that size.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-macWindowSize"), index + 1 < arguments.count {
                let parts = arguments[index + 1].split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 {
                    DispatchQueue.main.async {
                        window.setContentSize(NSSize(width: parts[0], height: parts[1]))
                        window.center()
                    }
                }
            }
            #endif
        }

        override func layout() {
            super.layout()
            if !usesLegacyToolbar { placeTrafficLights() }
        }

        /// Centres the close, minimise and zoom buttons on the title row. AppKit lays them out again on resizes and
        /// focus changes, so this runs after each of those. In full screen they live in the menu bar's reveal, so
        /// they're left alone.
        private func placeTrafficLights() {
            if let window { Self.placeTrafficLights(in: window) }
        }

        /// What to watch to know that AppKit has moved them.
        static func trafficLightViews(in window: NSWindow) -> [NSView] {
            guard let close = window.standardWindowButton(.closeButton) else { return [] }
            let views: [NSView?] = [close, close.superview?.superview]
            return views.compactMap { $0 }
        }

        static func placeTrafficLights(in window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let miniaturize = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            let height = Self.titleRowHeight
            var frame = container.frame
            if abs(frame.height - height) > 0.5 || abs(frame.minY - (window.frame.height - height)) > 0.5 {
                frame.size.height = height
                frame.origin.y = window.frame.height - height
                container.frame = frame
                titlebar.frame = container.bounds
            }
            let spacing = abs(miniaturize.frame.minX - close.frame.minX)
            let gap = spacing > 0 ? spacing : 20
            // On the right in right-to-left languages, over the sidebar there, with Close still the outermost.
            let isMirrored = NSApp.userInterfaceLayoutDirection == .rightToLeft
            for (index, button) in [close, miniaturize, zoom].enumerated() {
                let inset = Self.trafficLightsInset + CGFloat(index) * gap
                let origin = NSPoint(x: isMirrored ? titlebar.bounds.width - inset - button.frame.width : inset,
                                     y: ((height - button.frame.height) / 2).rounded())
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}
