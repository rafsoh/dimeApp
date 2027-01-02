//
//  LargeScreen.swift
//  dime
//
//  Layouts for wide screens: iPad, and the iPhone Duo unfolded.
//

import CoreData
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
    /// Whether the window is wide enough for any of this. False on every iPhone screen but the unfolded Duo on its side.
    var isLarge: Bool

    static let compact = LargeScreenLayout(sidebar: nil, contentWidth: 0, isLarge: false)

    /// The Duo's side bar is drawn by the system over the window's edge; leave about this much room for it.
    private static let systemSideBarWidth: CGFloat = 88

    init(sidebar: Sidebar?, contentWidth: CGFloat, isLarge: Bool) {
        self.sidebar = sidebar
        self.contentWidth = contentWidth
        self.isLarge = isLarge
    }

    init(windowWidth: CGFloat, windowHeight: CGFloat, isRegularWidth: Bool, isPhone: Bool, usesVerticalBar: Bool) {
        // The unfolded Duo held upright keeps the iPhone's layout, bottom tab bar and all, as its cover screen does.
        // Only on its side does it get the wide one. The iPad gets it either way.
        let isUprightPhone = isPhone && windowHeight > windowWidth
        guard isRegularWidth, windowWidth >= 600, !isUprightPhone else {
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

    /// The width of the side page beside the log (a transaction's details) and beside Settings' list (its pages),
    /// or nil where there isn't room for both: the log or list keeps at least an iPhone's width.
    var detailPaneWidth: CGFloat? {
        guard isLarge else { return nil }
        let pane: CGFloat = contentWidth >= 1000 ? 400 : 360
        return contentWidth - pane >= 360 ? pane : nil
    }
}

private struct LargeScreenLayoutKey: EnvironmentKey {
    static let defaultValue = LargeScreenLayout.compact
}

private struct SelectsLogRowsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The room the app has on iPad and the unfolded Duo; `.compact` everywhere else.
    var largeScreen: LargeScreenLayout {
        get { self[LargeScreenLayoutKey.self] }
        set { self[LargeScreenLayoutKey.self] = newValue }
    }

    /// Whether tapping a row in the log selects it for the side page beside the log, rather than opening it to edit.
    var selectsLogRows: Bool {
        get { self[SelectsLogRowsKey.self] }
        set { self[SelectsLogRowsKey.self] = newValue }
    }
}

/// The iPad's tabs, down the leading edge in place of the floating tab bar, with the + button at the bottom as it
/// sits in the Duo's side bar.
struct LargeScreenSidebar: View {
    let style: LargeScreenLayout.Sidebar
    @Binding var currentTab: String
    /// Opens the receipt camera, which grows out of the button's frame in the window. Nil when receipts can't be scanned.
    var scanReceipt: ((CGRect) -> Void)?

    @State private var scanFrame: CGRect = .zero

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

    /// The sections not shown, as on the Mac: labels dark enough to read (4.5:1 on white), icons lighter still.
    private static let idleLabel = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x98 / 255, green: 0x98 / 255, blue: 0x9F / 255, alpha: 1)
        : UIColor(red: 0x76 / 255, green: 0x76 / 255, blue: 0x7A / 255, alpha: 1) })
    private static let idleIcon = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255, alpha: 1)
        : UIColor(red: 0xC7 / 255, green: 0xC7 / 255, blue: 0xCC / 255, alpha: 1) })

    var body: some View {
        // One white surface with the page: no tint, no divider, no wordmark, only the four sections, starting level
        // with each page's title row. The selected one sits on the same soft grey as a selected row in the log.
        // New Transaction floats over the page instead (FloatingAddButton), as in Things.
        VStack(alignment: isRail ? .center : .leading, spacing: 2) {
            ForEach(items) { item in
                tabButton(item)
            }

            Spacer(minLength: 0)

            if let scanReceipt {
                scanButton(scanReceipt)
            }
        }
        .padding(.horizontal, isRail ? 16 : 16)
        .padding(.top, 20)
        .padding(.bottom, 20)
        .frame(width: style.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.PrimaryBackground.ignoresSafeArea())
    }

    /// At the bottom, apart from the sections, as it opens the camera rather than a page.
    private func scanButton(_ action: @escaping (CGRect) -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action(scanFrame)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 22, height: 22)

                if !isRail {
                    Text("Scan Receipt")
                        .font(.app(size: 17, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 0)
                }
            }
            .foregroundColor(Color.PrimaryText)
            .padding(.horizontal, isRail ? 0 : 12)
            .frame(width: isRail ? 52 : nil, height: isRail ? 52 : 44)
            .frame(maxWidth: isRail ? nil : CGFloat.infinity, alignment: .leading)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.96))
        .background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                Color.clear
                    .onAppear { scanFrame = frame }
                    .onChange(of: frame) { scanFrame = $0 }
            }
        }
        .accessibilityLabel(Text("Scan Receipt"))
        .hoverEffect(.highlight)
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
            HStack(spacing: 14) {
                Image(item.id)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 22, height: 22)
                    .foregroundColor(selected ? Color.PrimaryText : Self.idleIcon)

                if !isRail {
                    Text(item.title)
                        .font(.app(size: 17, weight: selected ? .semibold : .medium))
                        .foregroundColor(selected ? Color.PrimaryText : Self.idleLabel)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, isRail ? 0 : 12)
            .frame(width: isRail ? 52 : nil, height: isRail ? 52 : 44)
            .frame(maxWidth: isRail ? nil : CGFloat.infinity, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.SettingsBackground)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(StaticButtonStyle())
        .accessibilityLabel(Text(item.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .hoverEffect(.highlight)
    }
}

/// New Transaction on a wide screen with the app's own sidebar: a round button floating at the page's bottom trailing
/// corner on every tab but Settings, true black (white in dark mode).
struct FloatingAddButton: View {
    static let size: CGFloat = 56
    static let trailingInset: CGFloat = 32

    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(Color.PrimaryBackground)
                .frame(width: Self.size, height: Self.size)
                .background(Color.PrimaryText, in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 9, x: 0, y: 6)
                .contentShape(Circle())
        }
        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.92))
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityLabel(Text("New Transaction"))
        .hoverEffect(.lift)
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
    /// when the text is very large (two on a wide screen).
    static func columnCount(dynamicTypeSize: DynamicTypeSize, largeScreen: LargeScreenLayout) -> Int {
        let oneAcross = dynamicTypeSize >= .xxLarge
        guard largeScreen.isWide else {
            return oneAcross ? 1 : 2
        }
        if oneAcross {
            return 2
        }
        return largeScreen.contentWidth >= 1000 ? 4 : 3
    }
}

// MARK: - Log

/// The log, with a transaction's details on a side page beside it on wide screens. The side page stays while there's
/// anything in the log, asking for a transaction to be picked until one is.
///
/// Its filters open as a panel of their own: in the side page's place, or below the log, which moves up for them.
/// Insights uses it for its filters alone.
struct LogSplitView<Log: View>: View {
    let paneWidth: CGFloat?
    let showsDetails: Bool
    let log: Log

    @StateObject private var filters: LogFilterModel
    @EnvironmentObject private var tabBarManager: TabBarManager
    @EnvironmentObject private var transactionManager: OverallTransactionManager
    /// Whether the filters below the log are up. They're put in place first, off the screen, and only then rise: making
    /// them takes longer than a frame, which would otherwise come out of the movement.
    @State private var isUp = false
    /// Whether they're in place below the log, which they stay until they've gone back down.
    @State private var isInPlace = false
    /// Whether they're laid out at their tallest while the gap is dragged, so that only moves them.
    @State private var isLoose = false
    /// Counts the moves, so only the last one tidies up after itself.
    @State private var moves = 0
    /// Whether the filters below the log take most of the height, rather than a third.
    @State private var isTall = false
    /// How far the gap has been dragged, upward.
    @State private var drag: CGFloat = 0
    @State private var isTyping = false
    /// Whether the drag under way closed the keyboard, which is then all it does.
    @State private var isClosingKeyboard = false
    @State private var height: CGFloat = 0
    @State private var safeArea = EdgeInsets()
    /// The bottom of the screen, in the window. Everything that moves is placed from it, whether or not the keyboard is up.
    @State private var screenBottom: CGFloat = 0
    /// The top of the keyboard in the window, while it's up.
    @State private var keyboardTop: CGFloat?
    @Environment(\.windowSafeAreaBottom) private var windowSafeAreaBottom

    /// Whether there's a transaction at all, without fetching them all.
    @FetchRequest private var anyTransaction: FetchedResults<Transaction>

    init(paneWidth: CGFloat?, showsDetails: Bool = true, filters: LogFilterModel? = nil, @ViewBuilder log: () -> Log) {
        self.paneWidth = paneWidth
        self.showsDetails = showsDetails
        _filters = StateObject(wrappedValue: filters ?? LogFilterModel())
        self.log = log()

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = 1
        _anyTransaction = FetchRequest(fetchRequest: request)
    }

    private var hasRoomBeside: Bool {
        paneWidth != nil && !anyTransaction.isEmpty
    }

    private var showsFiltersBelow: Bool { filters.isOpen && !hasRoomBeside }
    private var showsFiltersBeside: Bool { filters.isOpen && hasRoomBeside }
    /// Whether there's something beside the log: its details, or the filters.
    private var showsPane: Bool { hasRoomBeside && (showsDetails || filters.isOpen) }

    /// What the screen's own bottom edge takes, which stays the same when the tab bar goes.
    private var bottomInset: CGFloat {
        windowSafeAreaBottom.map { min(max(0, screenBottom - $0), safeArea.bottom) } ?? safeArea.bottom
    }

    /// What's below the filters: the screen's bottom edge, or the keyboard.
    private var underFilters: CGFloat {
        guard isTyping, let keyboardTop else { return bottomInset }
        return max(bottomInset, screenBottom - keyboardTop)
    }

    private var isRaised: Bool { !hasRoomBeside && (filters.isOpen || isInPlace) }

    private var shortHeight: CGFloat { max(236, (height - bottomInset) * 0.33) }
    private var tallHeight: CGFloat { max(shortHeight, (height - bottomInset) * 0.6) }

    private var filtersHeight: CGFloat {
        // Just the amount being typed, so the log's total stays in view above the keyboard.
        if isTyping { return LogFilterGap.typingHeight }
        let resting = isTall ? tallHeight : shortHeight
        let wanted = resting + drag
        // Past the top it gives a little, and no more.
        return max(60, wanted > tallHeight ? tallHeight + (wanted - tallHeight) * 0.15 : wanted)
    }

    private var resize: AnyGesture<DragGesture.Value> {
        let drags = DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged {
                if isTyping, !isClosingKeyboard {
                    isClosingKeyboard = true
                    UIApplication.shared.endEditing()
                }
                guard !isClosingKeyboard else { return }
                moves += 1
                if !isLoose { isLoose = true }
                drag = -$0.translation.height
            }
            .onEnded { value in
                guard !isClosingKeyboard else {
                    isClosingKeyboard = false
                    return
                }
                let end = (isTall ? tallHeight : shortHeight) - value.predictedEndTranslation.height
                let nearest = [0, shortHeight, tallHeight].min { abs($0 - end) < abs($1 - end) } ?? shortHeight
                if nearest == 0 { filters.close() }
                withAnimation(LogFilterMotion.spring) {
                    isTall = nearest == tallHeight && nearest != shortHeight
                    drag = 0
                }
                settle()
            }
        return AnyGesture(drags)
    }

    private func measure(_ proxy: GeometryProxy) {
        height = proxy.size.height + proxy.safeAreaInsets.bottom
        safeArea = proxy.safeAreaInsets
        screenBottom = proxy.frame(in: .global).maxY + proxy.safeAreaInsets.bottom
    }

    var body: some View {
        panels(raise: isUp && !hasRoomBeside ? filtersHeight + LogFilterGap.size + underFilters : 0)
        // The filters move clear of the keyboard themselves.
        .ignoresSafeArea(isRaised ? .keyboard : [], edges: .bottom)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { measure(proxy) }
                    .onChange(of: proxy.size) { _ in measure(proxy) }
                    .onChange(of: proxy.safeAreaInsets) { _ in measure(proxy) }
            }
            .ignoresSafeArea(.keyboard)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { notification in
            let keyboard = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            withAnimation(LogFilterMotion.spring) {
                isTyping = true
                // One that floats over the page isn't in the way.
                keyboardTop = keyboard.flatMap { $0.maxY >= screenBottom - 1 ? $0.minY : nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(LogFilterMotion.spring) { isTyping = false }
        }
        .onChange(of: filters.isOpen) { isOpen in
            withAnimation(LogFilterMotion.spring) { tabBarManager.showsLogFilters = isOpen }
            tabBarManager.openFilters = isOpen ? filters : nil
            if isOpen {
                isInPlace = true
                DispatchQueue.main.async { raiseFilters(filters.isOpen) }
            } else {
                raiseFilters(false)
            }
        }
        // A picked transaction's details go where the filters are.
        .onChange(of: transactionManager.selected?.objectID) { _ in
            if showsFiltersBeside { filters.close() }
        }
        // A link can open another tab, which needs its tab bar.
        .onDisappear(perform: putAway)
        // On iPhone the page stays where it is when another tab opens.
        .onReceive(NotificationCenter.default.publisher(for: .tabOpened)) { opened in
            if opened.object as? String != (filters.place == .log ? "Log" : "Insights") { putAway() }
        }
        #if DEBUG
        .modifier(SelectNewestForScreenshots(newest: showsDetails ? anyTransaction.first : nil))
        .onAppear { FilterFrameMeter.run(filters) }
        #endif
    }

    /// Shuts the filters at once, when another tab opens.
    private func putAway() {
        guard filters.isOpen || isInPlace else { return }
        filters.close()
        tabBarManager.showsLogFilters = false
        tabBarManager.openFilters = nil
        moves += 1
        isUp = false
        isInPlace = false
        isLoose = false
        isTall = false
    }

    private func raiseFilters(_ isUp: Bool) {
        withAnimation(LogFilterMotion.spring) { self.isUp = isUp }
        settle()
    }

    /// Lays things out for where they've come to rest, once they have.
    private func settle() {
        moves += 1
        let move = moves
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard moves == move else { return }
            isLoose = false
            if !filters.isOpen {
                isInPlace = false
                isTall = false
            }
        }
    }

    /// The log and its filters, with the log's bottom edge `raise` up from the bottom of the screen. Everything that
    /// moves with that edge is moved by it alone, so nothing can run ahead of it or trail behind. None of it is laid
    /// out again on the way, which with a long log takes longer than a frame.
    private func panels(raise: CGFloat) -> some View {
        let panelHeight = isTyping ? LogFilterGap.typingHeight : (isTall || isLoose ? tallHeight : shortHeight)
        let cover = (isTall ? tallHeight : shortHeight) + LogFilterGap.size + bottomInset

        return ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                log
                    .environmentObject(filters)
                    .environment(\.selectsLogRows, showsPane && showsDetails)
                    // The Log already counts on its side page being there.
                    .transformEnvironment(\.largeScreen) { if showsFiltersBeside, !showsDetails { $0.contentWidth -= paneWidth ?? 0 } }
                    .environment(\.pageRaise, PageRaise(raise: raise, floor: screenBottom, isRaised: isRaised))
                    .environment(\.pageCover, showsFiltersBelow ? PageRaise(raise: cover, floor: screenBottom) : nil)
                    // With the page beside it, the log doesn't reach the window's trailing edge, so the Duo's side bar
                    // there mustn't inset it.
                    .ignoresSafeArea(.container, edges: showsPane ? .trailing : [])
                    .clipShape(LogPanelShape(
                        facing: showsPane ? .trailing : .bottom,
                        radius: showsFiltersBeside ? LogFilterGap.radius : 0,
                        overrun: showsFiltersBeside ? 0 : 60,
                        sides: safeArea,
                        raise: raise,
                        isRaised: isRaised
                    ))

                if showsFiltersBeside, let paneWidth {
                    LogFilterPanel(model: filters, reader: filters.reader)
                        .frame(width: paneWidth - LogFilterGap.size)
                        .clipShape(LogPanelShape(facing: .leading, radius: LogFilterGap.radius, sides: safeArea))
                        .padding(.leading, LogFilterGap.size)
                        .transition(.move(edge: .trailing))
                } else if showsPane, let paneWidth {
                    Rectangle()
                        .fill(Color.Outline)
                        .frame(width: 1)
                        .ignoresSafeArea()

                    TransactionDetailPane()
                        .frame(width: paneWidth)
                }
            }

            if isRaised {
                VStack(spacing: 0) {
                    LogFilterHandle(isTall: $isTall) { filters.close() }
                        .gesture(resize)

                    LogFilterPanelBelow(model: filters, resize: resize)
                        .equatable()
                        // Runs on below the screen, for when it's up further than it's tall.
                        .frame(height: panelHeight + LogFilterGap.overhang)
                        .background { Color.PrimaryBackground.padding(.bottom, -600).padding(.horizontal, -200) }
                        .clipShape(LogPanelShape(facing: .top, radius: LogFilterGap.radius, sides: safeArea))
                }
                // Laid out at once, and then moved.
                .animation(nil, value: panelHeight)
                .modifier(LogPanelRise(raise: raise, rest: panelHeight + LogFilterGap.overhang + LogFilterGap.size + safeArea.bottom))
                .transition(.identity)
            }
        }
        .background {
            (isRaised || filters.isOpen ? LogFilterGap.color : Color.PrimaryBackground)
                .ignoresSafeArea()
                // Fading would show as grey around the log's corners.
                .animation(nil, value: isRaised)
        }
    }
}

/// The side page beside the log: the picked transaction's details, or a prompt to pick one.
struct TransactionDetailPane: View {
    @EnvironmentObject var transactionManager: OverallTransactionManager

    var body: some View {
        Group {
            if let transaction = transactionManager.selected, !transaction.isGone {
                TransactionDetailPage(transaction: transaction)
                    .id(transaction.objectID)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundColor(Color.GreyIcon)

                    Text("Select a transaction")
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// One transaction's details, laid out like the edit page it opens: its category and title, the amount, then
/// what it's filed under. Edit opens the same sheet a tap opens on iPhone.
struct TransactionDetailPage: View {
    @ObservedObject var transaction: Transaction
    @EnvironmentObject var transactionManager: OverallTransactionManager

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var showCents: Bool = true
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"

    private var isFuture: Bool {
        transaction.wrappedDate > Date.now
    }

    /// Picked in Upcoming, where a row is the next payment of one that's logged already.
    private var isNextPayment: Bool {
        transactionManager.selectedIsUpcoming && transaction.recurringType > 0 && !isFuture
    }

    private var amountText: String {
        let amount: String
        if let code = transaction.currencyCode, code.uppercased() != currency.uppercased() {
            amount = MoneyFormatter.string(transaction.amount, currencyCode: code, showCents: showCents)
        } else {
            amount = CachedFormatter.currency(currency, maximumFractionDigits: showCents ? 2 : 0).string(from: NSNumber(value: transaction.amount)) ?? "$0"
        }

        if transaction.isTransferBetweenAccounts {
            return amount
        }
        return (transaction.income ? "+" : "-") + amount
    }

    private var amountColour: Color {
        transaction.income && !transaction.isTransfer ? Color.IncomeGreen : Color.PrimaryText
    }

    private var subtitle: String {
        transaction.isTransfer ? transaction.accountName : "\(transaction.wrappedCategoryName) · \(transaction.accountName)"
    }

    /// How often it repeats, as Insights' recurring card says it. Nil when it doesn't.
    private var cadence: String? {
        guard transaction.recurringType > 0 else { return nil }
        let interval = max(1, Int(transaction.recurringCoefficient))

        if transaction.recurringType == 1 {
            return interval == 1 ? String(localized: "Daily") : String(localized: "Every \(interval) days")
        } else if transaction.recurringType == 2 {
            return interval == 1 ? String(localized: "Weekly") : String(localized: "Every \(interval) weeks")
        } else if interval == 12 {
            return String(localized: "Yearly")
        } else {
            return interval == 1 ? String(localized: "Monthly") : String(localized: "Every \(interval) months")
        }
    }

    private var dateText: String {
        CachedFormatter.date(template: "EEEdMMMyyyy").string(from: isNextPayment ? transaction.nextTransactionDate : transaction.wrappedDate)
    }

    private var timeText: String {
        CachedFormatter.date(template: "jmm").string(from: transaction.wrappedDate)
    }

    /// When it happened, under its name: "Fri, Dec 11, 2026 · 7:40 PM".
    private var whenText: String {
        "\(dateText) · \(timeText)"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    EmojiLogView(transaction: transaction, future: isFuture, huge: true)
                        .fixedSize()

                    VStack(alignment: .leading, spacing: 3) {
                        Text(transaction.displayTitle)
                            .font(.app(.title2, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(whenText)
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)

                // Editing and deleting sit beside the amount, the same on the iPad and the Duo, whose split view
                // has no buttons along its top.
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(amountText)
                            .font(.app(size: 44, weight: .medium))
                            .foregroundColor(amountColour)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)

                        if let converted = transaction.convertedAmountText(showCents: showCents) {
                            Text(converted)
                                .font(.app(.subheadline, weight: .medium))
                                .foregroundColor(Color.SubtitleText)
                        }
                    }

                    Spacer(minLength: 8)

                    editButton
                    deleteButton
                }
                .padding(.top, 24)
                .padding(.bottom, 24)

                VStack(spacing: 0) {
                    if !transaction.isTransfer {
                        row("Category", value: transaction.wrappedCategoryName)
                        divider
                    }
                    row("Account", value: transaction.accountName)
                    if let cadence {
                        divider
                        row("Frequency", value: cadence)
                    }
                    if !transaction.wrappedNote.trimmedForDisplay.isEmpty {
                        divider
                        row("Note", value: transaction.wrappedNote.trimmedForDisplay)
                    }
                }
                .settingsSectionRows()

            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 32)
        }
    }

    private func row(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.SubtitleText)

            Spacer(minLength: 0)

            Text(value)
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 13)
        .frame(minHeight: .settingsRowHeight)
        .accessibilityElement(children: .combine)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.Outline)
            .frame(height: 1)
    }

    private var editButton: some View {
        GlassIconButton(systemName: "pencil", accessibilityLabel: "Edit") {
            transactionManager.editsUpcoming = isNextPayment
            transactionManager.toEdit = transaction
        }
        .keyboardShortcut("e", modifiers: .command)
    }

    private var deleteButton: some View {
        GlassIconButton(
            systemName: "trash.fill",
            accessibilityLabel: "delete transaction",
            foreground: Color.AlertRed,
            tint: Color.AlertRed.opacity(0.2),
            fallback: Color.AlertRed.opacity(0.23)
        ) {
            transactionManager.toDelete = transaction
            transactionManager.future = isFuture || isNextPayment
            transactionManager.stopsOnly = false
            transactionManager.showPopup = true
        }
    }
}

#if DEBUG
/// `-selectNewestTransaction` shows the newest transaction on the side page beside the log, and
/// `-editNewestTransaction` opens it in the edit sheet too, for screenshots.
private struct SelectNewestForScreenshots: ViewModifier {
    let newest: Transaction?
    @EnvironmentObject var transactionManager: OverallTransactionManager

    func body(content: Content) -> some View {
        content
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                let edits = arguments.contains("-editNewestTransaction")
                guard newest != nil, edits || arguments.contains("-selectNewestTransaction") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if transactionManager.selected == nil {
                        transactionManager.selected = newest
                    }
                    if edits {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            transactionManager.toEdit = newest
                        }
                    }
                }
            }
    }
}
#endif
