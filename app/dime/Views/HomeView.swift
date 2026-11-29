//
//  HomeView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import ConfettiSwiftUI
import Foundation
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

    // Feature Lab: the receipt camera, which grows out of the + button, or the Duo's scan button.
    @State private var addButtonFrame: CGRect = .zero
    @State private var showsReceiptCamera = false
    /// Where the camera grows out of and shrinks back into, and that button's colour, kept while it's open.
    @State private var receiptCameraSource: CGRect = .zero
    @State private var receiptCameraSourceColor = Color.DarkBackground
    @AppStorage(ReceiptScanner.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var scanReceipts = false

    /// The system's island of tabs in the Duo's vertical bar, which the scan and add island sits below.
    @State private var duoTabsFrame: CGRect?
    @State private var duoScanButtonFrame: CGRect = .zero

    private static let addTab = "Add"
    private static let duoIslandButtonHeight: CGFloat = 50

    private var tabSelection: Binding<String> {
        Binding {
            currentTab
        } set: { tab in
            if tab == Self.addTab {
                addTransaction = true
            } else {
                currentTab = tab
            }
        }
    }

    /// On the Duo, scanning has its own island in the vertical bar, with the add button, below the system's tabs.
    private var showsDuoIsland: Bool {
        usesVerticalBar && scanReceipts && ReceiptScanner.shared.canScan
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
            .findsSystemTabs()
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

                // The prominent role sets the add button apart from the tabs in the Duo's vertical bar. With
                // scanning on, the add button is in the scan island instead (see duoIsland).
                if usesVerticalBar && !showsDuoIsland {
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

    /// From CustomTabBar's + button.
    private func scanReceipt() {
        scanReceipt(from: addButtonFrame, color: Color.DarkBackground)
    }

    private func scanReceipt(from source: CGRect, color: Color) {
        ReceiptCameraAccess.prepare { granted in
            guard granted, ReceiptScanner.shared.canScan, !showsReceiptCamera, source != .zero else {
                return
            }

            receiptCameraSource = source
            receiptCameraSourceColor = color
            showsReceiptCamera = true
        }
    }

    // MARK: The Duo's scan island

    /// Scan and add, an island of their own below the system's tabs, as the tabs are an island.
    @ViewBuilder
    private var duoIslandLayer: some View {
        if showsDuoIsland {
            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin

                duoIsland
                    .position(duoIslandCenter(in: proxy.size, origin: origin))
                    .background {
                        Color.clear
                            .onAppear(perform: reserveDuoIslandSpace)
                            .onChange(of: proxy.size) { _ in refreshDuoTabs() }
                    }
            }
            .ignoresSafeArea()
        }
    }

    private var duoIsland: some View {
        VStack(spacing: 0) {
            duoIslandButton(systemName: "camera", label: "Scan Receipt") {
                scanReceipt(from: duoScanButtonFrame, color: Color.SecondaryBackground)
            }
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { duoScanButtonFrame = frame }
                        .onChange(of: frame) { if !showsReceiptCamera { duoScanButtonFrame = $0 } }
                }
            }
            // The camera takes its place while it's open.
            .opacity(showsReceiptCamera ? 0 : 1)

            duoIslandButton(systemName: "plus", label: "Add New Transaction") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                addTransaction = true
            }
        }
        .padding(2)
        .glassBackground(in: Capsule(), fallback: Color.SecondaryBackground)
    }

    private func duoIslandButton(systemName: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .frame(width: 44, height: Self.duoIslandButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private static var duoIslandHeight: CGFloat {
        duoIslandButtonHeight * 2 + 4
    }

    /// Between the system's tabs and the scan island, as between the tabs and their add button.
    private static let duoIslandGap: CGFloat = 12

    /// Below the system's tabs and lined up with them, in the room lifting them makes. Should they not have
    /// been lifted, above them instead, so the islands never overlap.
    private func duoIslandCenter(in size: CGSize, origin: CGPoint) -> CGPoint {
        let height = Self.duoIslandHeight
        let gap = Self.duoIslandGap

        guard let tabs = duoTabsFrame else {
            // Until the tabs are found, down the bar's edge.
            return CGPoint(x: size.width - 30, y: size.height / 2 - height)
        }

        // The tabs' buttons sit 2 points inside their glass, as these do.
        let tabsTop = tabs.minY - 2 - origin.y
        let tabsBottom = tabs.maxY + 2 - origin.y
        let x = tabs.midX - origin.x

        if tabsBottom + gap + height <= size.height - 8 {
            return CGPoint(x: x, y: tabsBottom + gap + height / 2)
        }

        return CGPoint(x: x, y: max(tabsTop - gap - height / 2, 16 + height / 2))
    }

    /// Lifts the system's tabs to make room below them while the island shows, and puts them back when it doesn't.
    private func reserveDuoIslandSpace() {
        SystemTabs.shared.liftTabs(by: showsDuoIsland ? Self.duoIslandHeight + Self.duoIslandGap : 0)
        refreshDuoTabs()
    }

    /// The system lays its bar out after the tabs change, so this waits a moment, then lifts the tabs again in
    /// case the system put them back.
    private func refreshDuoTabs() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            SystemTabs.shared.liftTabs(by: showsDuoIsland ? Self.duoIslandHeight + Self.duoIslandGap : 0)

            if let frame = SystemTabs.shared.tabsFrame() {
                duoTabsFrame = frame
            }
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
        .overlay {
            duoIslandLayer
        }
        .onChange(of: showsDuoIsland) { _ in
            reserveDuoIslandSpace()
        }
        .onChange(of: currentTab) { _ in
            // Switching tabs redraws the bar, which can put the tabs back down.
            if showsDuoIsland {
                refreshDuoTabs()
            }
        }
        .overlay {
            if showsReceiptCamera {
                ReceiptCameraView(
                    source: receiptCameraSource,
                    sourceColor: receiptCameraSourceColor,
                    topEdge: topEdge,
                    bottomEdge: bottomEdge,
                    onUse: { photo in
                        var transaction = SwiftUI.Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            currentTab = "Log"
                        }

                        ReceiptScanner.shared.scan(photo)
                    },
                    onFinish: {
                        // The camera has shrunk back into the button's colour; the button itself takes over.
                        withAnimation(.easeOut(duration: 0.15)) {
                            showsReceiptCamera = false
                        }
                    }
                )
                .transition(.opacity)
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
                        debugTabDump = SystemTabs.shared.hierarchyDump()
                    }
                case "opening", "camera", "review", "library":
                    // As if from the Duo's scan tab, or else CustomTabBar's + button.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        if usesVerticalBar {
                            receiptCameraSource = duoScanButtonFrame
                            receiptCameraSourceColor = Color.SecondaryBackground
                        } else {
                            receiptCameraSource = addButtonFrame
                        }

                        if receiptCameraSource != .zero {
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
