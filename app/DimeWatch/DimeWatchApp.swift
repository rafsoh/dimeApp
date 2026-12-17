import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct DimeWatchApp: App {
    @StateObject private var model: WatchModel = {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-watchPreview"), index + 1 < args.count {
            return WatchModel.preview(screen: args[index + 1])
        }
        #endif
        return WatchModel()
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

    #if DEBUG
    private var isPreview = false

    static func preview(screen: String) -> WatchModel {
        let model = WatchModel()
        model.isPreview = true
        let food = UUID()
        let salary = UUID()
        let now = Date()
        let hour: TimeInterval = 3600
        func item(_ title: String, _ emoji: String?, _ amount: Double, hoursAgo: Double,
                  income: Bool = false, transfer: Bool = false) -> WatchSummary.Item {
            .init(id: UUID(), title: title, emoji: emoji, amount: amount, currency: "USD",
                  income: income, transfer: transfer, date: now.addingTimeInterval(-hoursAgo * hour))
        }
        model.summary = WatchSummary(
            currency: "USD", digits: 2,
            recent: screen == "empty" ? [] : [
                item("Coffee", "☕️", 4.5, hoursAgo: 0.2), item("Lunch", "🍔", 12.8, hoursAgo: 2),
                item("Train", "🚆", 3.2, hoursAgo: 3), item("Main → Savings", nil, 200, hoursAgo: 26, transfer: true),
                item("Groceries", "🛒", 46.15, hoursAgo: 28), item("Salary", "💼", 2400, hoursAgo: 50, income: true),
                item("Dinner", "🍔", 31, hoursAgo: 55)
            ],
            categories: [.init(id: food, name: "Food", emoji: "🍔"), .init(id: UUID(), name: "Transport", emoji: "🚆"),
                         .init(id: UUID(), name: "Groceries", emoji: "🛒")],
            incomeCategories: [.init(id: salary, name: "Salary", emoji: "💼")],
            accounts: [.init(id: "main", name: "Main", symbol: "wallet.bifold"),
                       .init(id: "card", name: "Credit Card", symbol: "creditcard"),
                       .init(id: "savings", name: "Savings", symbol: "banknote")],
            suggestedID: food, suggestedIncomeID: salary, suggestedAccount: "main"
        )
        if ["amount", "review", "kinds", "income", "transfer", "categories", "accounts", "saved"].contains(screen) {
            model.startEntry()
            for key in "4.50" { model.amount.enter(String(key), digits: 2) }
            if screen != "amount" { model.path.append(.review) }
            if screen == "income" { model.choose(.income) }
            if screen == "transfer" { model.choose(.transfer) }
            if screen == "kinds" { model.path.append(.kinds) }
            if screen == "categories" { model.path.append(.categories) }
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
        guard let summary, amount.value(digits: summary.digits) != nil else { return false }
        return summary.containsSelection(kind: kind, account: account, destination: toAccount, category: selectedID)
    }

    func save() {
        guard let summary, canSave, saved == nil, pending == nil, retry == nil else { return }
        send(.save(WatchEntry(id: UUID(), kind: kind, amount: amount, currency: summary.currency,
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
