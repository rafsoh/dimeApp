import SwiftUI
import WatchConnectivity
import WatchKit
import WidgetKit

#if DEBUG
/// Amounts for `-watchPreview`. The factors match `DemoLocale` on iPhone, so a storefront's
/// Watch figures sit on the same scale as the phone screenshots. `-demoCurrency GBP` selects it.
enum WatchPreviewMoney {
    static func digits(for currency: String) -> Int {
        switch currency {
        case "JPY", "KRW", "VND": return 0
        default: return 2
        }
    }

    static func amount(_ dollars: Double, currency: String) -> Double {
        let factor: Double
        let step: Double
        switch currency {
        case "BRL": (factor, step) = (5, 0.1)
        case "CNY": (factor, step) = (7, 0.1)
        case "TWD": (factor, step) = (30, 1)
        case "TRY": (factor, step) = (40, 1)
        case "RUB": (factor, step) = (90, 1)
        case "JPY": (factor, step) = (150, 10)
        case "KRW": (factor, step) = (1400, 100)
        case "GBP": (factor, step) = (0.8, 0.05)
        case "AUD": (factor, step) = (1.5, 0.05)
        case "CAD": (factor, step) = (1.35, 0.05)
        case "INR": (factor, step) = (80, 1)
        case "PKR": (factor, step) = (280, 10)
        case "BDT": (factor, step) = (110, 5)
        case "IDR": (factor, step) = (15500, 500)
        case "VND": (factor, step) = (25000, 1000)
        case "THB": (factor, step) = (35, 1)
        case "MYR": (factor, step) = (4.5, 0.1)
        case "UAH": (factor, step) = (40, 1)
        case "SAR": (factor, step) = (3.75, 0.5)
        case "ILS": (factor, step) = (3.7, 0.5)
        case "CZK": (factor, step) = (23, 1)
        case "DKK": (factor, step) = (7, 0.5)
        case "NOK": (factor, step) = (10, 1)
        case "SEK": (factor, step) = (10, 1)
        case "PLN": (factor, step) = (4, 0.5)
        case "HUF": (factor, step) = (360, 10)
        case "RON": (factor, step) = (4.5, 0.5)
        default: return dollars
        }
        return (dollars * factor / step).rounded() * step
    }

    /// Digits and a "." only, so the keypad's `enter` accepts it in every locale.
    static func keypad(_ dollars: Double, currency: String) -> String {
        let places = digits(for: currency)
        let value = amount(dollars, currency: currency)
        if places == 0 { return String(Int(value.rounded())) }
        return String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
#endif

/// Wakes for the phone's new totals and for an hourly refresh, to keep the complications current.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-watchPreview") { return }
        #endif
        WatchModel.shared.activateQuietly()
        Self.scheduleRefresh()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let task as WKWatchConnectivityRefreshBackgroundTask:
                WatchModel.shared.hold(task)
            case let task as WKApplicationRefreshBackgroundTask:
                Self.scheduleRefresh()
                WatchModel.shared.refreshGlance { task.setTaskCompletedWithSnapshot(false) }
            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    /// watchOS decides when, more often while a Dime complication is on the face.
    static func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(60 * 60), userInfo: nil) { _ in }
    }
}

@main
struct DimeWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @StateObject private var model: WatchModel = {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-watchPreview"), index + 1 < args.count {
            return WatchModel.preview(screen: args[index + 1])
        }
        #endif
        return WatchModel.shared
    }()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchRoot(model: model)
                .tint(.white)
                .fontDesign(.rounded)
                .privacySensitive()
                .redacted(reason: phase == .active ? [] : .privacy)
                .onAppear { model.activate() }
                .onChange(of: phase) { _, phase in
                    if phase == .active { model.activate() }
                }
                .onOpenURL { url in
                    if url.absoluteString == "dimewatch://expense" { model.quickEntry() }
                }
        }
    }
}

final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    /// The one WatchConnectivity delegate, for the app and its background wakes.
    static let shared = WatchModel()

    enum Page: Hashable { case amount, review, kinds, categories, accounts(destination: Bool) }

    @Published var path: [Page] = []
    @Published var amount = WatchAmount()
    @Published private(set) var kind = WatchKind.expense
    @Published var selectedID: UUID?
    @Published var account = "main"
    @Published var toAccount: String?
    @Published private(set) var summary: WatchSummary?
    @Published private(set) var saved: WatchEntry?
    private var receipt: WatchReceipt?
    var undoUntil: Date { receipt?.undoUntil ?? .distantPast }
    @Published private(set) var issue: String?
    @Published private(set) var pending: WatchRequest?

    private(set) var retry: WatchRequest?
    private var openEntry = false
    private var activating = false
    private var retryOnActivation = false
    /// Set once the app has been on screen. A background activation only updates the complications.
    private var showsInterface = false
    private var deliveries: [WKWatchConnectivityRefreshBackgroundTask] = []

    #if DEBUG
    private var isPreview = false
    /// The complication faces for screenshots, from `-watchPreview complications` or `complications-over`.
    private(set) var previewGlance: WatchGlance?

    static func preview(screen: String) -> WatchModel {
        let model = WatchModel()
        model.isPreview = true
        let arguments = ProcessInfo.processInfo.arguments
        let currency: String = {
            guard let index = arguments.firstIndex(of: "-demoCurrency"), index + 1 < arguments.count else { return "USD" }
            return arguments[index + 1].uppercased()
        }()
        let digits = WatchPreviewMoney.digits(for: currency)
        let food = UUID()
        let salary = UUID()
        let now = Date()
        let hour: TimeInterval = 3600
        func item(_ title: String, _ emoji: String?, _ dollars: Double, hoursAgo: Double,
                  income: Bool = false, transfer: Bool = false) -> WatchSummary.Item {
            .init(id: UUID(), title: title, emoji: emoji, amount: WatchPreviewMoney.amount(dollars, currency: currency),
                  currency: currency, income: income, transfer: transfer,
                  date: now.addingTimeInterval(-hoursAgo * hour), fractionDigits: digits)
        }
        let eating = UUID()
        // Grouped categories come after the others, as the phone sends them.
        let categories: [WatchSummary.Category] = screen == "groups" ? [
            .init(id: UUID(), name: "Transport", emoji: "🚆"), .init(id: UUID(), name: "Bills", emoji: "💡"),
            .init(id: food, name: "Food", emoji: "🍔", group: "Eating & drinking", groupID: eating),
            .init(id: UUID(), name: "Groceries", emoji: "🛒", group: "Eating & drinking", groupID: eating),
            .init(id: UUID(), name: "Coffee", emoji: "☕️", group: "Eating & drinking", groupID: eating)
        ] : [
            .init(id: food, name: "Food", emoji: "🍔"), .init(id: UUID(), name: "Transport", emoji: "🚆"),
            .init(id: UUID(), name: "Groceries", emoji: "🛒")
        ]
        model.summary = WatchSummary(
            currency: currency, digits: digits,
            recent: screen == "empty" ? [] : [
                item("Coffee", "☕️", 4.5, hoursAgo: 0.2), item("Lunch", "🍔", 12.8, hoursAgo: 2),
                item("Train", "🚆", 3.2, hoursAgo: 3), item("Main → Savings", nil, 200, hoursAgo: 26, transfer: true),
                item("Groceries", "🛒", 46.15, hoursAgo: 28), item("Salary", "💼", 2400, hoursAgo: 50, income: true),
                item("Dinner", "🍔", 31, hoursAgo: 55)
            ],
            categories: categories,
            incomeCategories: [.init(id: salary, name: "Salary", emoji: "💼")],
            accounts: [.init(id: "main", name: "Main", symbol: "wallet.bifold"),
                       .init(id: "card", name: "Credit Card", symbol: "creditcard"),
                       .init(id: "savings", name: "Savings", symbol: "banknote")],
            suggestedID: food, suggestedIncomeID: salary, suggestedAccount: "main"
        )
        if screen.hasPrefix("complications") {
            let later = now.addingTimeInterval(24 * hour)
            func total(_ dollars: Double) -> WatchGlance.Total {
                .init(spent: WatchPreviewMoney.amount(dollars, currency: currency), until: later)
            }
            let over = screen == "complications-over"
            model.previewGlance = WatchGlance(
                currency: currency, digits: digits, today: total(over ? 86.2 : 18.4), week: total(over ? 412 : 142),
                month: total(over ? 1310 : 640),
                budget: .init(amount: WatchPreviewMoney.amount(1200, currency: currency),
                              spent: WatchPreviewMoney.amount(over ? 1310 : 640, currency: currency), until: later),
                hidesAmounts: true, made: now)
        }
        if ["amount", "review", "kinds", "income", "transfer", "categories", "groups", "accounts", "saved"].contains(screen) {
            model.startEntry()
            for key in WatchPreviewMoney.keypad(4.5, currency: currency) { model.amount.enter(String(key), digits: digits) }
            if screen != "amount" { model.path.append(.review) }
            if screen == "income" { model.choose(.income) }
            if screen == "transfer" { model.choose(.transfer) }
            if screen == "kinds" { model.path.append(.kinds) }
            if screen == "categories" || screen == "groups" { model.path.append(.categories) }
            if screen == "accounts" { model.path.append(.accounts(destination: false)) }
            if screen == "saved" { model.save() }
        }
        return model
    }
    #endif

    func activate() {
        #if DEBUG
        if isPreview { return }
        #endif
        showsInterface = true
        guard !activating, pending == nil else { return }
        let session = WCSession.default
        if session.activationState != .activated {
            activating = true
            session.delegate = self
            session.activate()
        } else if retry == nil && issue == nil {
            send(.refresh)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.activating = false
            if activationState == .activated {
                // What the phone sent while the Watch app wasn't running.
                self.keep(session.receivedApplicationContext)
            }
            self.finishDeliveries()
            guard self.showsInterface else { return }
            if activationState == .activated {
                if self.retryOnActivation || self.retry == nil {
                    self.send(self.retry ?? .refresh)
                }
                self.retryOnActivation = false
            } else {
                self.retryOnActivation = false
                self.issue = "Open Dime on your iPhone to connect."
                if self.retry == nil { self.retry = .refresh }
            }
        }
    }

    // MARK: Complications

    /// Starts WatchConnectivity without asking for the log, so the phone's totals can arrive in the background.
    func activateQuietly() {
        let session = WCSession.default
        guard session.activationState != .activated else { return finishDeliveries() }
        guard !activating else { return }
        activating = true
        session.delegate = self
        session.activate()
    }

    /// Keeps a background wake open until the phone's waiting data has arrived, for 20 seconds at most.
    func hold(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        deliveries.append(task)
        activateQuietly()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            guard let index = self.deliveries.firstIndex(where: { $0 === task }) else { return }
            self.deliveries.remove(at: index)
            task.setTaskCompletedWithSnapshot(false)
        }
    }

    private func finishDeliveries() {
        let session = WCSession.default
        guard session.activationState == .activated, !session.hasContentPending else { return }
        let finished = deliveries
        deliveries = []
        finished.forEach { $0.setTaskCompletedWithSnapshot(false) }
    }

    /// Asks a reachable phone for the latest totals in the background, without touching what's on screen.
    func refreshGlance(completion: @escaping () -> Void) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable,
              let message = try? JSONEncoder().encode(WatchRequest.refresh) else {
            activateQuietly()
            return completion()
        }
        session.sendMessageData(message) { data in
            DispatchQueue.main.async {
                if case .summary(let summary) = try? JSONDecoder().decode(WatchReply.self, from: data),
                   let glance = summary.glance {
                    self.keep(glance)
                }
                completion()
            }
        } errorHandler: { _ in
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func keep(_ payload: [String: Any]) {
        guard let data = payload[WatchGlance.key] as? Data,
              let glance = try? JSONDecoder().decode(WatchGlance.self, from: data) else { return }
        keep(glance)
    }

    /// Stores the totals and redraws the complications when they changed.
    private func keep(_ glance: WatchGlance) {
        #if DEBUG
        if isPreview { return }
        #endif
        if WatchGlanceStore.save(glance) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async {
            self.keep(applicationContext)
            self.finishDeliveries()
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        DispatchQueue.main.async {
            self.keep(userInfo)
            self.finishDeliveries()
        }
    }

    func quickEntry() {
        guard path.isEmpty, pending == nil || pending == .refresh, retry == nil || retry == .refresh else { return }
        saved = nil
        receipt = nil
        issue = nil
        retry = nil
        openEntry = true
        activate()
    }

    func startEntry() {
        amount = WatchAmount()
        kind = .expense
        selectedID = summary?.suggestedID
        account = summary?.suggestedAccount ?? "main"
        toAccount = nil
        path = [.amount]
    }

    /// Switching type picks that type's usual category, and for a transfer a destination other than the source.
    func choose(_ kind: WatchKind) {
        guard let summary, kind != self.kind else { return }
        self.kind = kind
        switch kind {
        case .expense: selectedID = summary.suggestedID
        case .income: selectedID = summary.suggestedIncomeID
        case .transfer:
            selectedID = nil
            toAccount = summary.accounts.first { $0.id != account }?.id
        }
    }

    /// Picking the other side of a transfer swaps the two, so a transfer never goes from and to one account.
    func pick(account key: String, destination: Bool) {
        if destination {
            if key == account { account = toAccount ?? account }
            toAccount = key
        } else {
            if kind == .transfer && key == toAccount { toAccount = account }
            account = key
        }
    }

    var canSave: Bool {
        guard let summary, amount.value(digits: summary.digits(of: account)) != nil else { return false }
        return summary.containsSelection(kind: kind, account: account, destination: toAccount, category: selectedID)
    }

    func save() {
        guard let summary, canSave, saved == nil, pending == nil, retry == nil else { return }
        send(.save(WatchEntry(id: UUID(), kind: kind, amount: amount, currency: summary.currency(of: account),
                              categoryID: kind == .transfer ? nil : selectedID, account: account,
                              toAccount: kind == .transfer ? toAccount : nil, transferID: kind == .transfer ? UUID() : nil)))
    }

    func finish() {
        path = []
        saved = nil
        receipt = nil
        retry = nil
        issue = nil
        openEntry = false
        activate()
    }

    func tryAgain() {
        if WCSession.default.activationState == .activated {
            send(retry ?? .refresh)
        } else {
            retryOnActivation = true
            activate()
        }
    }

    func undo() {
        guard let receipt else { return }
        send(.undo(receipt))
    }

    private func send(_ requested: WatchRequest) {
        guard pending == nil else { return }
        issue = nil
        #if DEBUG
        if isPreview {
            switch requested {
            case .save(let entry):
                path = []
                receipt = WatchReceipt(id: entry.id, transferID: entry.transferID,
                                       undoUntil: Date().addingTimeInterval(WatchEntry.undoInterval), fingerprint: Data())
                saved = entry
            case .undo: finish()
            case .refresh, .check: break
            }
            return
        }
        #endif

        let request: WatchRequest
        let message: Data
        do {
            let recovery = try WatchRecovery.local()
            // Even a complication launch after a crash must resolve the old request first.
            if let previous = try recovery.pending() {
                request = .check(previous)
            } else {
                request = requested
            }
            message = try JSONEncoder().encode(request)
            if let attempt = request.mutation {
                guard WCSession.default.isReachable else {
                    issue = "iPhone is out of reach. No request sent."
                    retry = request
                    return
                }
                try recovery.begin(attempt)
            }
        } catch {
            issue = "Can’t access Watch storage. No request sent."
            retry = requested
            return
        }

        pending = request
        WCSession.default.sendMessageData(message) { data in
            let reply = try? JSONDecoder().decode(WatchReply.self, from: data)
            DispatchQueue.main.async { self.receive(reply, for: request) }
        } errorHandler: { _ in
            DispatchQueue.main.async { self.receive(nil, for: request) }
        }
    }

    private func receive(_ reply: WatchReply?, for request: WatchRequest) {
        guard pending == request else { return }
        pending = nil
        retry = nil
        guard let reply, request.accepts(reply) else {
            retry = request.afterLostReply
            issue = request == .refresh ? "Can’t reach iPhone." : "No confirmation. Check with your iPhone before trying again."
            return
        }

        if request.resolvesAttempt(with: reply) {
            // If removal fails, the next request will check the same IDs again, never replay the write.
            try? WatchRecovery.local().clear()
        }
        switch reply {
        case .summary(let value):
            if let glance = value.glance { keep(glance) }
            if !path.isEmpty, let previous = summary {
                guard previous.currency == value.currency, previous.digits == value.digits else {
                    issue = "Currency changed. Enter the amount again."
                    return
                }
                guard value.containsSelection(kind: kind, account: account, destination: toAccount, category: selectedID) else {
                    issue = "Account or category changed. Check the entry on your iPhone."
                    return
                }
            }
            if let saved, saved.currency != value.currency { self.saved = nil }
            summary = value
            if openEntry {
                openEntry = false
                startEntry()
            }
        case .saved(let confirmation):
            guard case .save(let entry) = request else { return }
            path = []
            receipt = confirmation
            saved = entry
            WKInterfaceDevice.current().play(.success)
        case .undone:
            WKInterfaceDevice.current().play(.click)
            finish()
        case .present:
            issue = "Transaction found on iPhone. Check the log for details."
        case .absent:
            if case .check(let attempt) = request, attempt.undo {
                issue = "Transaction no longer on iPhone."
            } else {
                issue = "Transaction not found on iPhone. Check the log before adding it again."
            }
        case .changed:
            issue = "Data changed. Check Dime on your iPhone."
        case .locked:
            issue = "Unlock Dime on your iPhone."
            retry = request
        case .tooLarge:
            issue = "Too many items to load on Watch. Open Dime on iPhone."
            retry = .refresh
        case .missingRate:
            issue = "Missing exchange rate. Check Dime on your iPhone."
            retry = request
        case .unavailable, .failed:
            issue = "Open Dime on your iPhone and try again."
            retry = request
        }
    }

    var retryLabel: String {
        if case .check = retry { return "Check iPhone" }
        return "Retry"
    }

    var canCancel: Bool {
        if case .check = retry { return false }
        return retry != .refresh
    }
}

private struct WatchRoot: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        #if DEBUG
        if let glance = model.previewGlance {
            GlanceGallery(glance: glance)
        } else {
            content
        }
        #else
        content
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if let issue = model.issue {
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: "iphone").font(.title2)
                    Text(issue).multilineTextAlignment(.center)
                    if model.retry != nil {
                        Button(model.retryLabel, action: model.tryAgain).buttonStyle(PrimaryButton())
                    }
                    if model.canCancel { Button("Close", action: model.finish) }
                }
            }
        } else if model.pending == .refresh || model.pending != nil && model.retry != nil {
            ProgressView("Connecting")
        } else if let saved = model.saved, let summary = model.summary {
            SavedView(model: model, summary: summary, expense: saved)
                .disabled(model.pending != nil)
        } else if let summary = model.summary {
            NavigationStack(path: $model.path) {
                LogHome(summary: summary, add: model.startEntry)
                    .navigationDestination(for: WatchModel.Page.self) { page in
                        switch page {
                        case .amount:
                            Keypad(model: model, summary: summary)
                        case .review:
                            Review(model: model, summary: summary)
                        case .kinds:
                            Kinds(model: model, summary: summary)
                        case .categories:
                            Categories(model: model, summary: summary)
                        case .accounts(let destination):
                            Accounts(model: model, summary: summary, destination: destination)
                        }
                    }
            }
            .disabled(model.pending != nil)
        } else {
            ProgressView("Connecting")
        }
    }
}

#if DEBUG
#Preview("Log") {
    WatchRoot(model: .preview(screen: "home")).tint(.white).fontDesign(.rounded)
}

#Preview("Review") {
    WatchRoot(model: .preview(screen: "review")).tint(.white).fontDesign(.rounded)
}
#endif
