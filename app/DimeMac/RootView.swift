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
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible {
                Sidebar()
                    .frame(width: DM.sidebarWidth)
                Rectangle().fill(DM.line).frame(width: 1)
            }
            Group {
                // Until the store is open, an empty page would look like everything was lost.
                if data.storeLoadFailure != nil {
                    StoreStateView(title: "Dime couldn’t open your data",
                                   message: "Nothing has been deleted. Try again, or restart your Mac if it keeps happening.") {
                        Button("Try Again") { data.retryLoadingStore() }.buttonStyle(PrimaryButtonStyle())
                    }
                } else if data.storeActivity == .updating {
                    StoreStateView(title: "Updating your data", message: "This takes a moment after an update.", isWorking: true) { EmptyView() }
                } else if data.storeActivity == .opening {
                    StoreStateView(title: "Opening Dime", message: "", isWorking: true) { EmptyView() }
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
                    message: Text("To keep your entries safe, Dime has paused iCloud Sync and left everything on this Mac as it was. To sync with this account, Dime backs up this Mac first and starts syncing the next time you open it."),
                    primaryButton: .default(Text("Sync With This Account")) {
                        BackupManager.shared.backUpNow { succeeded in
                            // Without a fresh backup, switching could lose what only this Mac has.
                            if succeeded {
                                data.useCurrentICloudAccount()
                            }
                        }
                    },
                    secondaryButton: .cancel(Text("Not Now"))
                )
            }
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
            Text(title).font(.system(size: 15, weight: .semibold))
            if !message.isEmpty {
                Text(message).font(.system(size: 13)).foregroundStyle(DM.secondary)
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
                IconButton(symbol: "sidebar.left", help: "Hide Sidebar") {
                    withAnimation(.easeOut(duration: 0.15)) { model.toggleSidebar() }
                }
            }
            .frame(height: 52)
            .padding(.trailing, 10)

            VStack(spacing: 2) {
                ForEach(MacPage.allCases) { page in
                    SidebarRow(page: page, isOn: model.page == page) { model.page = page }
                }
            }
            .padding(.horizontal, 10)

            Text("Accounts")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DM.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 6)

            VStack(spacing: 0) {
                ForEach(model.everydayChoices) { choice in
                    Button {
                        model.selectedAccountKey = choice.key
                        model.page = .accounts
                    } label: {
                        HStack(spacing: 10) {
                            Circle().fill(DM.tertiary).frame(width: 6, height: 6).frame(width: 16)
                            Text(choice.name).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            MoneyText(amount: summary.balances[choice.key]?.value ?? 0, currencyCode: model.currency(of: choice),
                                      sign: (summary.balances[choice.key]?.value ?? 0) < 0 ? .expense : .none, size: 12, colour: DM.secondary)
                                .fixedSize()
                                .layoutPriority(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .rowBackground(selected: model.page == .accounts && model.selectedAccountKey == choice.key)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()
        }
        .background(DM.background)
    }
}

private struct SidebarRow: View {
    let page: MacPage
    let isOn: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                DimeIcon(page.symbol, size: 16)
                    .foregroundStyle(isOn ? DM.ink : DM.secondary)
                Text(page.title)
                    .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                    .foregroundStyle(DM.ink)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(isOn ? DM.selection : (isHovered ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // ⌘1 to ⌘4 are in the View menu, so they work with the sidebar hidden too.
        .help("\(page.title) (⌘\(String(page.shortcut.character)))")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovered = $0 }
    }
}

/// When the sidebar is hidden, the page's header gets a button to bring it back.
struct ShowSidebarButton: View {
    @EnvironmentObject private var model: MacModel

    var body: some View {
        if !model.sidebarVisible {
            IconButton(symbol: "sidebar.left", help: "Show Sidebar") {
                withAnimation(.easeOut(duration: 0.15)) { model.toggleSidebar() }
            }
            .padding(.leading, 72)
        }
    }
}

/// Settings: no visible title bar, title or hairline; just the window buttons and the tab switcher.
struct SettingsWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguratorView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ConfiguratorView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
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
    var title = "New"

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
        .help("New Transaction (⌘N)")
    }
}

/// Gives the window a 52 pt title bar with no title, so the traffic lights sit centred on each page's title row as
/// in the design. The bar is transparent and the page draws underneath it.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguratorView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ConfiguratorView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.toolbar = NSToolbar(identifier: "DimeMainWindow")
            window.toolbarStyle = .unified
        }
    }
}
