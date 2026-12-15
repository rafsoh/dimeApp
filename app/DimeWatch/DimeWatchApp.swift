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
    enum Page: Hashable { case amount, review, categories }

    @Published var path: [Page] = []
    @Published var amount = WatchAmount()
    @Published var selectedID: UUID?
    @Published private(set) var summary: WatchSummary?
    @Published private(set) var saved: WatchExpense?
    private(set) var undoUntil = Date.distantPast
    @Published private(set) var issue: String?
    @Published private(set) var pending: WatchRequest?

    private var retry: WatchRequest?
    private var openExpense = false
    private var activating = false

    #if DEBUG
    private var isPreview = false

    static func preview(screen: String) -> WatchModel {
        let model = WatchModel()
        model.isPreview = true
        let food = UUID()
        model.summary = WatchSummary(
            currency: "USD", digits: 2, spent: 24, count: 3,
            segments: [.init(hex: "#279AF4", amount: 12), .init(hex: "#EC7A58", amount: 7), .init(hex: "#F3BF56", amount: 5)],
            budget: screen != "today" ? .init(period: 2, remaining: 146, spentShare: 0.51) : nil,
            categories: [.init(id: food, name: "Food", emoji: "🍔"), .init(id: UUID(), name: "Transport", emoji: "🚆"),
                         .init(id: UUID(), name: "Groceries", emoji: "🛒")],
            suggestedID: food, approximate: false, missingRates: false
        )
        if ["amount", "review", "categories", "saved"].contains(screen) {
            model.startExpense()
            for key in "4.50" { model.amount.enter(String(key), digits: 2) }
            if screen != "amount" { model.path.append(.review) }
            if screen == "categories" { model.path.append(.categories) }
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
        openExpense = true
        activate()
    }

    func startExpense() {
        amount = WatchAmount()
        selectedID = summary?.suggestedID
        path = [.amount]
    }

    func save() {
        guard let summary, amount.value(digits: summary.digits) != nil else { return }
        send(.save(WatchExpense(id: UUID(), amount: amount, currency: summary.currency, categoryID: selectedID)))
    }

    func finish() {
        path = []
        saved = nil
        retry = nil
        issue = nil
        openExpense = false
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
                undoUntil = Date().addingTimeInterval(WatchExpense.undoInterval)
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
            if let selectedID, !value.categories.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
            if let saved, saved.currency != value.currency { self.saved = nil }
            summary = value
            if openExpense {
                openExpense = false
                startExpense()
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
                TodayView(summary: summary, add: model.startExpense)
                    .navigationTitle("Dime")
                    .navigationDestination(for: WatchModel.Page.self) { page in
                        switch page {
                        case .amount:
                            Keypad(model: model, summary: summary)
                        case .review:
                            Review(model: model, summary: summary)
                        case .categories:
                            Categories(model: model, summary: summary)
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
#Preview("Weekly budget") {
    WatchRoot(model: .preview(screen: "budget")).tint(.white).fontDesign(.rounded)
}

#Preview("Daily spending") {
    WatchRoot(model: .preview(screen: "today")).tint(.white).fontDesign(.rounded)
}
#endif
