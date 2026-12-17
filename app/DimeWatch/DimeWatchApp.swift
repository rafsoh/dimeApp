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
    private(set) var undoUntil = Date.distantPast
    @Published private(set) var issue: String?
    @Published private(set) var pending: WatchRequest?

    private var retry: WatchRequest?
    private var openEntry = false
    private var activating = false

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
                self.send(self.retry ?? .refresh)
            } else {
                self.issue = "Open Dime on your iPhone to connect."
            }
        }
    }

    func quickEntry() {
        guard path.isEmpty, pending == nil || pending == .refresh, retry == nil || retry == .refresh else { return }
        saved = nil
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
        return kind != .transfer || toAccount.map { $0 != account } == true
    }

    func save() {
        guard let summary, canSave else { return }
        send(.save(WatchEntry(id: UUID(), kind: kind, amount: amount, currency: summary.currency,
                              categoryID: kind == .transfer ? nil : selectedID, account: account,
                              toAccount: kind == .transfer ? toAccount : nil)))
    }

    func finish() {
        path = []
        saved = nil
        retry = nil
        issue = nil
        openEntry = false
        activate()
    }

    func tryAgain() {
        if WCSession.default.activationState == .activated {
            send(retry ?? .refresh)
        } else {
            activate()
        }
    }

    func send(_ request: WatchRequest) {
        guard pending == nil else { return }
        issue = nil
        #if DEBUG
        if isPreview {
            switch request {
            case .save(let entry):
                path = []
                undoUntil = Date().addingTimeInterval(WatchEntry.undoInterval)
                saved = entry
            case .undo: finish()
            case .refresh: break
            }
            return
        }
        #endif
        pending = request
        guard let message = try? JSONEncoder().encode(request) else {
            receive(.failed, for: request)
            return
        }
        WCSession.default.sendMessageData(message) { data in
            let reply = try? JSONDecoder().decode(WatchReply.self, from: data)
            DispatchQueue.main.async { self.receive(reply, for: request) }
        } errorHandler: { _ in
            DispatchQueue.main.async { self.receive(nil, for: request) }
        }
    }

    private func receive(_ reply: WatchReply?, for request: WatchRequest) {
        pending = nil
        retry = nil
        switch reply {
        case .summary(let value):
            // A draft entered before changing currencies must never be silently reinterpreted.
            if !path.isEmpty, let previous = summary,
               previous.currency != value.currency || previous.digits != value.digits {
                issue = "Currency changed. Enter the amount again."
                return
            }
            let categories = kind == .income ? value.incomeCategories : value.categories
            if let selectedID, !categories.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
            // An account deleted on the phone meanwhile: back to Main, or no destination for a transfer.
            if !value.accounts.contains(where: { $0.id == account }) { account = "main" }
            if let toAccount, toAccount == account || !value.accounts.contains(where: { $0.id == toAccount }) {
                self.toAccount = nil
            }
            if let saved, saved.currency != value.currency { self.saved = nil }
            summary = value
            if openEntry {
                openEntry = false
                startEntry()
            }
        case .saved(let deadline):
            guard case .save(let expense) = request else { return }
            path = []
            undoUntil = deadline
            saved = expense
            WKInterfaceDevice.current().play(.success)
        case .undone:
            WKInterfaceDevice.current().play(.click)
            finish()
        case .changed:
            issue = "Data changed. Check Dime on your iPhone."
        case .locked:
            issue = "Unlock Dime on your iPhone."
            retry = request
        case .unavailable, .failed:
            issue = "Open Dime on your iPhone and try again."
            retry = request
        case nil:
            issue = request == .refresh ? "Can’t reach iPhone." : "No confirmation. Retry to check."
            retry = request
        }
    }

    var canRetry: Bool { retry != nil || summary == nil }
    var canCancel: Bool { retry != .refresh && summary != nil }
}

private struct WatchRoot: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        if let issue = model.issue {
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: "iphone.slash").font(.title2)
                    Text(issue).multilineTextAlignment(.center)
                    if model.canRetry {
                        Button("Retry", action: model.tryAgain).buttonStyle(PrimaryButton())
                    }
                    if model.canCancel { Button("Close", action: model.finish) }
                }
            }
        } else if model.pending == .refresh || model.pending != nil && model.canRetry {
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
