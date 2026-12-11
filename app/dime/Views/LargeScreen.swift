//
//  LargeScreen.swift
//  dime
//
//  Layouts for wide screens: iPad, and the iPhone Duo unfolded.
//

import SwiftUI

/// How much room the app has beside its tabs, worked out once in HomeView from the window's width.
///
/// On iPad the app draws its own sidebar. On the Duo the system already shows the tabs in its side bar, so the app
/// adds nothing beside it and only uses the room that's left for the log's transaction pane and wider pages.
struct LargeScreenLayout: Equatable {
    enum Sidebar: Equatable {
        /// Icons with their names, and the New Transaction button spelled out.
        case full
        /// Icons only, where a full sidebar would squeeze the pages.
        case rail

        var width: CGFloat {
            switch self {
            case .full: return 248
            case .rail: return 84
            }
        }
    }

    /// The app's own sidebar, or nil where the bottom tab bar or the Duo's side bar shows the tabs.
    var sidebar: Sidebar?
    /// How wide the pages are beside the sidebar or side bar.
    var contentWidth: CGFloat
    /// Whether the window is wide enough for any of this. False on every iPhone screen but the unfolded Duo.
    var isLarge: Bool

    static let compact = LargeScreenLayout(sidebar: nil, contentWidth: 0, isLarge: false)

    /// The Duo's side bar is drawn by the system over the window's edge; leave about this much room for it.
    private static let systemSideBarWidth: CGFloat = 88

    init(sidebar: Sidebar?, contentWidth: CGFloat, isLarge: Bool) {
        self.sidebar = sidebar
        self.contentWidth = contentWidth
        self.isLarge = isLarge
    }

    init(windowWidth: CGFloat, isRegularWidth: Bool, usesVerticalBar: Bool) {
        guard isRegularWidth, windowWidth >= 600 else {
            self = .compact
            return
        }

        let sidebar: Sidebar? = usesVerticalBar ? nil : (windowWidth >= 1100 ? .full : .rail)
        let taken = sidebar?.width ?? (usesVerticalBar ? Self.systemSideBarWidth : 0)
        self.init(sidebar: sidebar, contentWidth: windowWidth - taken, isLarge: true)
    }

    /// Room for two columns of cards, or three budgets across.
    var isWide: Bool {
        isLarge && contentWidth >= 680
    }

    /// The width of the pane beside the log that adds and edits transactions, or nil to use the sheet as on iPhone.
    /// The log keeps at least an iPhone's width beside it.
    var transactionPaneWidth: CGFloat? {
        guard isLarge else { return nil }
        let pane: CGFloat = contentWidth >= 1000 ? 400 : 360
        return contentWidth - pane >= 360 ? pane : nil
    }
}

private struct LargeScreenLayoutKey: EnvironmentKey {
    static let defaultValue = LargeScreenLayout.compact
}

private struct DockedTransactionCloseKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// The room the app has on iPad and the unfolded Duo; `.compact` everywhere else.
    var largeScreen: LargeScreenLayout {
        get { self[LargeScreenLayoutKey.self] }
        set { self[LargeScreenLayoutKey.self] = newValue }
    }

    /// Set when a transaction page sits in the pane beside the log rather than in a sheet: what closing it does.
    var dockedTransactionClose: (() -> Void)? {
        get { self[DockedTransactionCloseKey.self] }
        set { self[DockedTransactionCloseKey.self] = newValue }
    }
}

/// The iPad's tabs, down the leading edge in place of the floating tab bar, with the + button at the bottom as it
/// sits in the Duo's side bar.
struct LargeScreenSidebar: View {
    let style: LargeScreenLayout.Sidebar
    @Binding var currentTab: String
    let addTransaction: () -> Void

    private struct Item: Identifiable {
        /// The tab's tag, which is also its image's name.
        let id: String
        let title: LocalizedStringKey
    }

    private let items = [
        Item(id: "Log", title: "Log"),
        Item(id: "Insights", title: "Insights"),
        // Budgets, goals and debts: shown as Plan, but still "Budget" inside, for the saved tab and links.
        Item(id: "Budget", title: "Plan"),
        Item(id: "Settings", title: "Settings")
    ]

    private var isRail: Bool {
        style == .rail
    }

    var body: some View {
        VStack(alignment: isRail ? .center : .leading, spacing: 6) {
            if !isRail {
                Text(verbatim: "Dime")
                    .font(.app(size: 26, weight: .bold))
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 18)
                    .accessibilityAddTraits(.isHeader)
            }

            ForEach(items) { item in
                tabButton(item)
            }

            Spacer(minLength: 16)

            addButton
        }
        .padding(.horizontal, isRail ? 12 : 16)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(width: style.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.SecondaryBackground.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.Outline)
                .frame(width: 1)
                .ignoresSafeArea()
        }
    }

    private func tabButton(_ item: Item) -> some View {
        let selected = currentTab == item.id

        return Button {
            var transaction = SwiftUI.Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                currentTab = item.id
            }
        } label: {
            HStack(spacing: 12) {
                Image(item.id)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 22, height: 22)

                if !isRail {
                    Text(item.title)
                        .font(.app(size: 16, weight: selected ? .semibold : .medium))
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
            }
            .foregroundColor(selected ? Color.LightIcon : Color.GreyIcon)
            .padding(.horizontal, isRail ? 0 : 12)
            .frame(width: isRail ? 52 : nil, height: isRail ? 52 : 44)
            .frame(maxWidth: isRail ? nil : CGFloat.infinity, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.DarkBackground)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(StaticButtonStyle())
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .hoverEffect(.highlight)
    }

    private var addButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            addTransaction()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))

                if !isRail {
                    Text("New Transaction")
                        .font(.app(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundColor(Color.LightIcon)
            .frame(width: isRail ? 56 : nil, height: isRail ? 56 : 50)
            .frame(maxWidth: isRail ? nil : CGFloat.infinity)
            .background(Color.DarkBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.92))
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityLabel(Text("New Transaction"))
        .hoverEffect(.lift)
    }
}

/// Beside the log on wide screens: the transaction page that the iPhone shows as a sheet, docked. It's ready to add
/// a new transaction, and picking one in the log opens it here to edit.
struct DockedTransactionPane: View {
    @EnvironmentObject var transactionManager: OverallTransactionManager
    /// A new value starts a fresh page, after saving a new transaction or closing one being edited.
    @Binding var newEntryID: UUID

    var body: some View {
        Group {
            if let transaction = transactionManager.toEdit, !transaction.isGone {
                TransactionView(toEdit: transaction)
                    .id(transaction.objectID)
            } else {
                TransactionView(toEdit: nil)
                    .id(newEntryID)
            }
        }
        .environment(\.dockedTransactionClose, {
            transactionManager.toEdit = nil
            newEntryID = UUID()
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.PrimaryBackground.ignoresSafeArea())
    }
}

extension View {
    /// Keeps the system's tab bar out of the way where the app shows its own sidebar: iPadOS floats one over the top
    /// of the page, which hiding UITabBar doesn't reach.
    @ViewBuilder
    func hidesSystemTabBar(_ hides: Bool) -> some View {
        if #available(iOS 16.0, *) {
            toolbar(hides ? .hidden : .automatic, for: .tabBar)
        } else {
            self
        }
    }
}

enum PlanGrid {
    /// Budgets, goals and debts across the Plan page: two on iPhone, three or four on a wide screen, and one per row
    /// when rows are picked or the text is very large (two on a wide screen).
    static func columnCount(rows: Bool, dynamicTypeSize: DynamicTypeSize, largeScreen: LargeScreenLayout) -> Int {
        let oneAcross = rows || dynamicTypeSize >= .xxLarge
        guard largeScreen.isWide else {
            return oneAcross ? 1 : 2
        }
        if oneAcross {
            return 2
        }
        return largeScreen.contentWidth >= 1000 ? 4 : 3
    }
}
