//
//  HomeView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import ConfettiSwiftUI
import Foundation
import Popovers
import SwiftUI

class OverallToastPresenter: ObservableObject {
    @Published var showToast: Bool = false
}

enum DeletionType {
    case instant
    case prompt
}

class OverallTransactionManager: ObservableObject {
    @Published var toEdit: Transaction?
    @Published var toDelete: Transaction?
    @Published var showPopup: Bool = false
    @Published var future: Bool = false
}

struct HomeView: View {
    @EnvironmentObject var appLockVM: AppLockViewModel

    @StateObject var toastPresenter = OverallToastPresenter()
    @StateObject var transactionManager = OverallTransactionManager()
    @ObservedObject var dataController = DataController.shared

    @State var currentTab = "Log"

    #if DEBUG
    @State private var debugAccountsScreen: String?
    /// Screenshots only: `-receiptDemo tabdump` shows how the system draws the tab bar.
    @State private var debugTabDump: String?

    private struct DebugScreen: Identifiable {
        let id: String
    }

    @ViewBuilder
    private func debugAccountsSheet(_ mode: String) -> some View {
        if #available(iOS 16.0, *) {
            NavigationStack {
                AccountsView(mode: mode == "welcome" ? .welcome : .settings)
            }
            .environmentObject(dataController)
        }
    }
    #endif

    @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var firstWeekday: Int = 1
    @AppStorage("firstDayOfMonth", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var firstDayOfMonth: Int = 1

    @AppStorage(AppFont.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var appFont: Int = 0

    // Tabs cache date ranges in @State, so rebuild them when the time frame settings change.
    var timeFrameID: String {
        "\(firstWeekday)-\(firstDayOfMonth)"
    }

    var topEdge: CGFloat
    var bottomEdge: CGFloat

    @State private var pendingURL: URL?
    @State private var launchSearch = false

    @State var counter = 0

    @EnvironmentObject var tabBarManager: TabBarManager

    @State private var tabBarTop: CGFloat?

    @State private var addTransaction = false
    @State private var usesVerticalBar = false

    // Feature Lab: the receipt camera, which grows out of the + button.
    @State private var addButtonFrame: CGRect = .zero
    @State private var showsReceiptCamera = false
    @State private var receiptCameraExpanded = false
    /// The add tab's menu in the iPhone Duo's vertical bar, where CustomTabBar's + button isn't shown.
    @State private var showsAddTabMenu = false
    /// Set while holding the add tab opens its menu, so letting go doesn't also open a new transaction.
    @State private var ignoresAddTab = false

    private static let addTab = "Add"

    private var tabSelection: Binding<String> {
        Binding {
            currentTab
        } set: { tab in
            if tab == Self.addTab {
                if !ignoresAddTab {
                    addTransaction = true
                }
            } else {
                currentTab = tab
            }
        }
    }

    // Hiding Native TabBar...
    init(topEdge: CGFloat, bottomEdge: CGFloat) {
        UITabBar.appearance().isHidden = true
        self.topEdge = topEdge
        self.bottomEdge = bottomEdge
    }

    private func tabContent<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .readsVerticalBar($usesVerticalBar)
            .instantTabSwitching()
            .onAddTabLongPress(title: String(localized: "Add New Transaction"), isEnabled: { usesVerticalBar && ReceiptScanner.shared.canScan }, perform: openAddTabMenu)
    }

    /// Feature Lab: holding the add tab in the iPhone Duo's vertical bar offers to scan a receipt, as holding
    /// the + button does elsewhere.
    private func openAddTabMenu(_ frame: CGRect) {
        addButtonFrame = frame
        ignoresAddTab = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showsAddTabMenu = true
    }

    private func legacyTab<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        tabContent(content)
            .tabItem {
                Label(LocalizedStringKey(name), image: name)
            }
            .tag(name)
    }

    private var logTab: some View {
        LogView(topEdge: topEdge, launchSearch: $launchSearch)
            .id(timeFrameID)
            .ignoresSafeArea(.all, edges: .vertical)
    }

    private var insightsTab: some View {
        InsightsView()
            .id(timeFrameID)
    }

    private var budgetTab: some View {
        BudgetView()
            .id(timeFrameID)
    }

    @ViewBuilder
    private var tabView: some View {
        if #available(iOS 27.1, *) {
            TabView(selection: tabSelection) {
                Tab("Log", image: "Log", value: "Log") { tabContent { logTab } }
                Tab("Insights", image: "Insights", value: "Insights") { tabContent { insightsTab } }
                Tab("Budget", image: "Budget", value: "Budget") { tabContent { budgetTab } }
                Tab("Settings", image: "Settings", value: "Settings") { tabContent { SettingsView() } }

                // The prominent role sets the add button apart from the tabs in the Duo's vertical bar.
                if usesVerticalBar {
                    Tab("Add New Transaction", systemImage: "plus", value: Self.addTab, role: .prominent) {
                        Color.PrimaryBackground
                    }
                }
            }
        } else {
            TabView(selection: tabSelection) {
                legacyTab("Log") { logTab }
                legacyTab("Insights") { insightsTab }
                legacyTab("Budget") { budgetTab }
                legacyTab("Settings") { SettingsView() }
            }
        }
    }

    private func updateTabBarTop(_ top: CGFloat) {
        if !tabBarManager.hideTab {
            tabBarTop = top
        }
    }

    private func scanReceipt() {
        ReceiptCameraAccess.prepare { granted in
            guard granted, ReceiptScanner.shared.canScan, !showsReceiptCamera, addButtonFrame != .zero else {
                return
            }

            showsReceiptCamera = true
        }
    }

    private func open(_ url: URL) {
        switch url.host {
        case "newExpense":
            addTransaction = true
        case "search":
            currentTab = "Log"
            launchSearch = true
        case "insights":
            currentTab = "Insights"
        case "budget":
            currentTab = "Budget"
        case "quickAdd":
            currentTab = "Settings"
        default:
            break
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Views read the font when they draw, so rebuild everything below the tab selection when it changes.
            tabView
                .id(appFont)
                .background {
                    DeleteTransactionAlert()
                }
                .environmentObject(toastPresenter)
                .environmentObject(transactionManager)
                .environment(\.tabBarTop, usesVerticalBar || tabBarManager.hideTab ? nil : tabBarTop)
                .environment(\.usesVerticalBar, usesVerticalBar)
                .popover(present: $showsAddTabMenu, attributes: {
                    // Beside the add tab, on the side away from the bar's edge.
                    let frame = AddTabLongPress.shared.addTabFrame() ?? addButtonFrame
                    let trailing = frame.midX > UIScreen.main.bounds.midX

                    $0.sourceFrame = { AddTabLongPress.shared.addTabFrame() ?? frame }
                    $0.position = .absolute(
                        originAnchor: trailing ? .left : .right,
                        popoverAnchor: trailing ? .right : .left
                    )
                    $0.rubberBandingMode = .none
                    $0.sourceFrameInset = UIEdgeInsets(top: 0, left: -12, bottom: 0, right: -12)
                    $0.presentation.animation = .spring(response: 0.3, dampingFraction: 0.8)
                    $0.presentation.transition = .opacity.combined(with: .scale(scale: 0.85, anchor: trailing ? .trailing : .leading))
                    $0.dismissal.animation = .easeInOut(duration: 0.2)
                    $0.dismissesOnTapOutside($showsAddTabMenu)
                    $0.onDismiss = {
                        // The tab can report being selected just after it's let go.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            ignoresAddTab = false
                        }
                    }
                }) {
                    AddMenu(isPresented: $showsAddTabMenu, scanReceipt: scanReceipt) {
                        addTransaction = true
                    }
                }
                .addTransactionSheet(isPresented: $addTransaction, counter: $counter)

            if !usesVerticalBar {
                CustomTabBar(currentTab: $currentTab, topEdge: topEdge, bottomEdge: bottomEdge, addTransaction: $addTransaction, addButtonFrame: $addButtonFrame, hidesAddButton: showsReceiptCamera, scanReceipt: scanReceipt)
                    .id(appFont)
                    .background {
                        GeometryReader { proxy in
                            let top = proxy.frame(in: .global).minY
                            Color.clear
                                .onAppear { updateTabBarTop(top) }
                                .onChange(of: top) { updateTabBarTop($0) }
                        }
                    }
                    .offset(y: tabBarManager.hideTab ? (70 + bottomEdge) : 0)
            }
        }
        .onChange(of: usesVerticalBar) { vertical in
            // CustomTabBar's + button goes, so its frame mustn't be where the camera grows from.
            if vertical {
                addButtonFrame = .zero
            }
        }
        // The app sinks back as the receipt camera rises out of the + button.
        .scaleEffect(receiptCameraExpanded ? 0.92 : 1)
        .overlay {
            if showsReceiptCamera {
                ReceiptCameraView(
                    source: addButtonFrame,
                    topEdge: topEdge,
                    bottomEdge: bottomEdge,
                    expanded: $receiptCameraExpanded,
                    onUse: { photo in
                        var transaction = SwiftUI.Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            currentTab = "Log"
                        }

                        ReceiptScanner.shared.scan(photo)
                    },
                    onFinish: {
                        showsReceiptCamera = false
                    }
                )
            }
        }
        .toast(isPresenting: $toastPresenter.showToast, duration: 4, tapToDismiss: true, offsetY: 12, alert: {
            AlertToast(displayMode: .hud, type: .systemImage("checkmark.circle.fill", Color.IncomeGreen), title: "Image Saved", subTitle: "Check it out in Photos")
        })
        .sheet(item: $transactionManager.toEdit, onDismiss: {
            transactionManager.toEdit = nil
        }) { transaction in
            TransactionView(toEdit: transaction)
        }
        .confettiCannon(counter: $counter, num: 50, openingAngle: Angle(degrees: 0), closingAngle: Angle(degrees: 360), radius: 200)
        .onChange(of: appLockVM.isAppUnLocked) { unlocked in
            guard unlocked, let pendingURL else { return }
            self.pendingURL = nil
            open(pendingURL)
        }
        .onOpenURL { url in
            if appLockVM.isAppLockEnabled && !appLockVM.isAppUnLocked {
                pendingURL = url
            } else {
                open(url)
            }
        }
        #if DEBUG
        .onAppear {
            // Accounts screenshots. Remove before merging, with the rest of the accounts launch arguments.
            // `-insightsTab` and `-insightsAccount <name>` (see seedDemoAccounts) start on the Insights tab.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-insightsTab") || arguments.contains("-insightsSheet") || arguments.contains("-insightsAccount") {
                currentTab = "Insights"
            }
            // `-accountsBudget overview|detail|edit|picker|new|categories` (see BudgetView) starts on the Budget tab.
            if arguments.contains("-accountsBudget") {
                currentTab = "Budget"
            }
            // `-accountsScreen settings|welcome` opens the accounts page as Settings or onboarding shows it.
            // `intro` is ContentView's own introduction sheet.
            if let index = arguments.firstIndex(of: "-accountsScreen"), index + 1 < arguments.count, arguments[index + 1] != "intro" {
                debugAccountsScreen = arguments[index + 1]
            }
            // `-budgetTab`, `-budgetSheet` and `-budgetEdit` (see BudgetView) start on the Budget tab,
            // `-screenshotTab Log|Insights|Budget|Settings` on that tab, and `-screenshotAdd` opens a filled-in
            // add screen (see TransactionView), for screenshots.
            if arguments.contains("-budgetTab") || arguments.contains("-budgetSheet") || arguments.contains("-budgetEdit") {
                currentTab = "Budget"
            }
            if let index = arguments.firstIndex(of: "-screenshotTab"), index + 1 < arguments.count {
                currentTab = arguments[index + 1]
            }
            if arguments.contains("-screenshotAdd") {
                addTransaction = true
            }
            // `-receiptDemo <state>` (see ReceiptDemo) shows a stage of scanning a receipt.
            if let state = ReceiptDemo.state {
                UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(true, forKey: ReceiptScanner.enabledKey)

                switch state {
                case "tabdump":
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        debugTabDump = AddTabLongPress.shared.hierarchyDump()
                    }
                case "menu":
                    // CustomTabBar shows its own; the Duo's vertical bar has the add tab instead.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if usesVerticalBar, let frame = AddTabLongPress.shared.addTabFrame() {
                            openAddTabMenu(frame)
                        }
                    }
                case "opening", "camera", "review":
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        if usesVerticalBar, let frame = AddTabLongPress.shared.addTabFrame() {
                            addButtonFrame = frame
                        }

                        if addButtonFrame != .zero {
                            showsReceiptCamera = true
                        }
                    }
                default:
                    ReceiptScanner.shared.showScreenshotDemo(state)
                }
            }
        }
        .overlay {
            if let debugTabDump {
                ScrollView {
                    Text(verbatim: debugTabDump)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .background(Color.white.opacity(0.94))
            }
        }
        .sheet(item: Binding(get: { debugAccountsScreen.map(DebugScreen.init) }, set: { debugAccountsScreen = $0?.id })) { screen in
            debugAccountsSheet(screen.id)
        }
        #endif
    }
}

struct AppLockView: View {
    @EnvironmentObject var appLockVM: AppLockViewModel

    var body: some View {
        VStack(spacing: 15) {
            Image(systemName: "lock.fill")
                .font(.system(size: 65))
                .foregroundColor(Color.DarkIcon.opacity(0.7))

            Text("App Locked")
                .font(.app(size: 28, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .padding(.bottom, 30)

            Button {
                appLockVM.appLockValidation()
            } label: {
                HStack {
                    Image(systemName: "faceid")

                    Text("Unlock App")
                }
                .font(.app(size: 20, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .padding(.horizontal, 40)
                .padding(.vertical, 15)
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .stroke(Color.Outline)
                }
            }

            if appLockVM.enrollmentError {
                Text("Please re-enable Face ID access in the Settings app to unlock application.")
                    .font(.app(size: 15, weight: .regular))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.PrimaryBackground.ignoresSafeArea())
    }
}
