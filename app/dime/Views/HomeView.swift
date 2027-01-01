//
//  HomeView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import Foundation
import SwiftUI

enum DeletionType {
    case instant
    case prompt
}

extension Binding where Value == Transaction? {
    /// Reads as nil once the transaction is deleted, here or by sync from another device, so a transaction sheet
    /// bound to it closes rather than staying open on, or opening again for, a transaction that's gone.
    var unlessDeleted: Binding<Transaction?> {
        Binding(
            get: { wrappedValue.flatMap { $0.isGone ? nil : $0 } },
            set: { wrappedValue = $0 }
        )
    }
}

class OverallTransactionManager: ObservableObject {
    @Published var toEdit: Transaction?
    @Published var toDelete: Transaction?
    @Published var showPopup: Bool = false
    @Published var future: Bool = false
    /// The popup is for Stop Recurring, not for deleting.
    @Published var stopsOnly = false
    /// The transaction on the side page beside the log, on iPad and the unfolded Duo.
    @Published var selected: Transaction?
    /// Whether `toEdit`, or `selected`, was picked in Upcoming, where a row is the next payment of one logged already.
    @Published var editsUpcoming = false
    @Published var selectedIsUpcoming = false
}

struct HomeView: View {
    @EnvironmentObject var appLockVM: AppLockViewModel

    @StateObject var transactionManager = OverallTransactionManager()
    /// Kept here, so the Log can open Insights on its own filters.
    @StateObject private var insightsFilters = LogFilterModel(place: .insights)
    @ObservedObject var dataController = DataController.shared

    @State var currentTab = "Log"
    @State private var launched: String?

    #if DEBUG
    @State private var debugAccountsScreen: String?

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


    @EnvironmentObject var tabBarManager: TabBarManager

    @State private var tabBarTop: CGFloat?

    @State private var addTransaction = false

    /// Whether the + button shows on iPad: Settings and its pages have nothing to log, and buttons of their own at the
    /// bottom.
    private var showsLargeAddButton: Bool {
        currentTab != "Settings"
    }

    @State private var usesVerticalBar = false

    // iPad and the unfolded Duo.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var windowWidth: CGFloat = 0
    @State private var windowHeight: CGFloat = 0

    private var largeScreen: LargeScreenLayout {
        LargeScreenLayout(windowWidth: windowWidth, windowHeight: windowHeight, isRegularWidth: horizontalSizeClass == .regular, isPhone: UIDevice.current.userInterfaceIdiom == .phone, usesVerticalBar: usesVerticalBar)
    }

    private func startNewTransaction() {
        addTransaction = true
    }

    // Scan Receipts: the receipt camera, which grows out of the + button, or the side bar's own camera button.
    @AppStorage(ReceiptScanner.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var scanReceipts = false
    @State private var addButtonFrame: CGRect = .zero
    @State private var showsReceiptCamera = false
    /// Where the camera grows out of and shrinks back into, and that button's colour, kept while it's open.
    @State private var receiptCameraSource: CGRect = .zero
    @State private var receiptCameraSourceColor = Color.DarkBackground

    // Hiding Native TabBar...
    init(topEdge: CGFloat, bottomEdge: CGFloat) {
        UITabBar.appearance().isHidden = true
        self.topEdge = topEdge
        self.bottomEdge = bottomEdge
    }

    private func tabContent<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .instantTabSwitching()
            .hidesSystemTabBar(largeScreen.sidebar != nil)
    }

    private func iPadTab<Content: View>(_ name: String, title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        tabContent(content)
            .readsVerticalBar($usesVerticalBar) // temporary, for -systemTabs
            .tabItem {
                Label(LocalizedStringKey(title ?? name), image: name)
            }
            .tag(name)
    }

    /// One tab's page. On iPhone it's drawn in the pager's own hosting controllers, so everything that changes comes
    /// in through `context`.
    @ViewBuilder
    private func page(_ tab: String, context: TabPageContext) -> some View {
        switch tab {
        case "Log":
            LogSplitView(paneWidth: context.largeScreen.detailPaneWidth) {
                LogView(topEdge: context.topEdge, launchSearch: Binding(get: { context.launchSearch }, set: { launchSearch = $0 }))
                    .ignoresSafeArea(.all, edges: .vertical)
            }
            .environment(\.seeInInsights, seeInInsights)
            .id(context.timeFrameID)
        case "Insights":
            LogSplitView(paneWidth: context.largeScreen.detailPaneWidth, showsDetails: false, filters: insightsFilters) {
                InsightsView()
            }
            .id(context.timeFrameID)
        case "Budget":
            BudgetView()
                .id(context.timeFrameID)
        default:
            SettingsView()
        }
    }

    private func seeInInsights(_ filters: LogFilters, income: Bool) {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set((income ? InsightsSide.income : .spent).rawValue, forKey: InsightsSide.key)
        insightsFilters.open(from: filters)
        currentTab = "Insights"
    }

    @Environment(\.windowSafeAreaBottom) private var windowSafeAreaBottom

    private var pageContext: TabPageContext {
        TabPageContext(
            topEdge: topEdge,
            tabBarTop: usesVerticalBar || largeScreen.sidebar != nil || (tabBarManager.isHidden && !tabBarManager.showsLogFilters) ? nil : tabBarTop,
            windowSafeAreaBottom: windowSafeAreaBottom,
            usesVerticalBar: usesVerticalBar,
            largeScreen: largeScreen,
            timeFrameID: timeFrameID,
            launchSearch: launchSearch
        )
    }

    /// iPhone swipes between its tabs; iPad has a sidebar for them instead.
    @ViewBuilder
    private var tabView: some View {
        if UIDevice.current.userInterfaceIdiom == .phone, !ProcessInfo.processInfo.arguments.contains("-systemTabs") {
            TabPager(
                tabs: [
                    .init(id: "Log", title: "Log"),
                    .init(id: "Insights", title: "Insights"),
                    // Budgets, goals and debts: shown as Plan, but still "Budget" inside, for the saved tab and links.
                    .init(id: "Budget", title: "Plan"),
                    .init(id: "Settings", title: "Settings", hasAddButton: false)
                ],
                selection: $currentTab,
                canSwipe: !tabBarManager.isHidden,
                context: pageContext,
                onAdd: startNewTransaction,
                onScan: showsScanButton ? { scanReceipt(from: $0, color: Color.DarkBackground) } : nil
            ) { tab, context in
                page(tab, context: context)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea()
            .readsVerticalBar($usesVerticalBar)
        } else {
            let context = pageContext
            TabView(selection: $currentTab) {
                iPadTab("Log") { page("Log", context: context) }
                iPadTab("Insights") { page("Insights", context: context) }
                iPadTab("Budget", title: "Plan") { page("Budget", context: context) }
                iPadTab("Settings") { page("Settings", context: context) }
            }
        }
    }

    private func updateTabBarTop(_ top: CGFloat) {
        if !tabBarManager.isHidden {
            tabBarTop = top
        }
    }

    /// Whether the side bars have a button that scans a receipt: with Scan Receipts on, where it can be used.
    private var showsScanButton: Bool {
        #if DEBUG
        // `-showScanButton` shows it on a simulator, which has no Apple Intelligence.
        if ProcessInfo.processInfo.arguments.contains("-showScanButton") { return true }
        #endif
        return scanReceipts && ReceiptScanner.shared.canScan
    }

    /// From CustomTabBar's + button.
    private func scanReceipt() {
        scanReceipt(from: addButtonFrame, color: Color.DarkBackground)
    }

    private func scanReceipt(from source: CGRect, color: Color) {
        ReceiptCameraAccess.prepare { granted in
            guard granted, showsScanButton, !showsReceiptCamera, source != .zero else {
                return
            }

            receiptCameraSource = source
            receiptCameraSourceColor = color
            showsReceiptCamera = true
        }
    }

    private func showPlan(_ section: PlanSection) {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(section.rawValue, forKey: "planSection")
        currentTab = "Budget"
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
        case "goals", "debts":
            // The goal and debt widgets open their page of the Budget tab.
            showPlan(url.host == "goals" ? .goals : .debts)
        case "quickAdd":
            currentTab = "Settings"
        default:
            break
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                if let sidebar = largeScreen.sidebar {
                    LargeScreenSidebar(
                        style: sidebar, currentTab: $currentTab,
                        scanReceipt: showsScanButton ? { scanReceipt(from: $0, color: Color.SettingsBackground) } : nil
                    )
                        .id(appFont)
                }

                // Views read the font when they draw, so rebuild everything below the tab selection when it changes.
                tabView
                    .id(appFont)
                    .background {
                        DeleteTransactionAlert()
                    }
                    .environmentObject(transactionManager)
                    .environment(\.tabBarTop, pageContext.tabBarTop)
                    .environment(\.usesVerticalBar, usesVerticalBar)
                    .environment(\.largeScreen, largeScreen)
                    .addTransactionSheet(isPresented: $addTransaction)
            }
            .background {
                GeometryReader { proxy in
                    let width = proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
                    let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
                    Color.clear
                        .onAppear {
                            windowWidth = width
                            windowHeight = height
                        }
                        .onChange(of: width) { windowWidth = $0 }
                        .onChange(of: height) { windowHeight = $0 }
                }
            }

            if largeScreen.sidebar != nil && !showsReceiptCamera {
                // The filters have its corner while they're open.
                if showsLargeAddButton && !tabBarManager.showsLogFilters {
                    FloatingAddButton(action: startNewTransaction)
                        .id(appFont)
                        // Up and in from the corner, clear of iPadOS's window resize handle there.
                        .padding(.trailing, FloatingAddButton.trailingInset)
                        .padding(.bottom, 48)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                } else {
                    // Nothing to see: only keeps ⌘N, which the + button holds, working in Settings and while
                    // the filters are open.
                    Button(action: startNewTransaction) {
                        Color.clear.frame(width: 1, height: 1)
                    }
                    .keyboardShortcut("n", modifiers: .command)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }

            if !usesVerticalBar && largeScreen.sidebar == nil {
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
                    .offset(y: tabBarManager.isHidden ? (70 + bottomEdge) : 0)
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
        .diagnosedSheet("editTransaction", item: $transactionManager.toEdit.unlessDeleted, onDismiss: {
            transactionManager.toEdit = nil
        }) { transaction in
            EntryEditor(transaction: transaction, editsUpcoming: transactionManager.editsUpcoming)
        }
        .onAppear {
            MainThreadActivity.setScreen(currentTab)
        }
        .overlay(alignment: .topLeading) {
            if let launched {
                Text(launched).font(.system(size: 2)).accessibilityIdentifier("launched")
            }
        }
        .onAppear {
            guard ProcessInfo.processInfo.arguments.contains("-measureLaunch") else { return }
            // Two turns on, once the first frame has been drawn.
            DispatchQueue.main.async { DispatchQueue.main.async {
                var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
                var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
                sysctl(&name, 4, &info, &size, nil, 0)
                let start = Double(info.kp_proc.p_starttime.tv_sec) + Double(info.kp_proc.p_starttime.tv_usec) / 1_000_000
                let shown = (Date().timeIntervalSince1970 - start) * 1000
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    var vm = task_vm_info_data_t()
                    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                    _ = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
                    launched = "\(Int(shown)) ms, \(vm.phys_footprint / 1_048_576) MB"
                }
            } }
        }
        .onChange(of: currentTab) { tab in
            MainThreadActivity.setScreen(tab)
        }
        .onChange(of: appLockVM.isAppUnLocked) { unlocked in
            guard unlocked, let pendingURL else { return }
            self.pendingURL = nil
            open(pendingURL)
        }
        .onReceive(NotificationCenter.default.publisher(for: SavingsIntro.showGoals)) { _ in
            showPlan(.goals)
        }
        .onOpenURL { url in
            if appLockVM.isAppLockEnabled && !appLockVM.isAppUnLocked {
                pendingURL = url
            } else {
                open(url)
            }
        }
        .onAppear {
            // A widget or quick action that launched the app while the store was still opening.
            guard let url = PendingLaunchURL.take() else { return }
            if appLockVM.isAppLockEnabled && !appLockVM.isAppUnLocked {
                pendingURL = url
            } else {
                open(url)
            }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if UITestProbe.isEnabled {
                UITestProbeLabel(editPending: transactionManager.toEdit != nil)
                    .padding(.leading, 4)
            }
        }
        .onAppear {
            // Accounts screenshots. Remove before merging, with the rest of the accounts launch arguments.
            // `-insightsTab` and `-insightsAccount <name>` (see seedDemoAccounts) start on the Insights tab.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-insightsTab") || arguments.contains("-insightsSheet") || arguments.contains("-insightsAccount") {
                currentTab = "Insights"
            }
            // `-accountsBudget overview|detail|edit|picker|new|categories|amount` (see BudgetView) starts on the Budget tab.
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
            // `-planSection goals|debts` (see PlanScreenshot) starts on the Budget tab too.
            if arguments.contains("-planSection") {
                currentTab = "Budget"
            }
            if let index = arguments.firstIndex(of: "-screenshotTab"), index + 1 < arguments.count {
                currentTab = arguments[index + 1]
            }
            if arguments.contains("-screenshotAdd") {
                addTransaction = true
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
