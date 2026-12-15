import CoreData
import WatchConnectivity
import UIKit

/// Interactive requests can wake the companion in the background. Activate at launch,
/// then wait for the same store-opening gate as Shortcuts before touching Core Data.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        DispatchQueue.main.async {
            let controller = DataController.shared
            controller.whenStoreOpened {
                let reply = self.handle(data, controller: controller)
                replyHandler((try? JSONEncoder().encode(reply)) ?? Data())
            }
        }
    }

    @MainActor
    private func handle(_ data: Data, controller: DataController) -> WatchReply {
        let lock = AppLockViewModel.shared
        // A background wake may happen after a grace period expired with no scene transition.
        guard !lock.isAppLockEnabled || (lock.isAppUnLocked && UIApplication.shared.applicationState == .active)
        else { return .locked }
        guard controller.isStoreLoaded, controller.storeLoadFailure == nil,
              CurrencyConverter.appGroupDefaults?.object(forKey: "firstLaunch") as? Bool == false,
              let request = try? JSONDecoder().decode(WatchRequest.self, from: data)
        else { return .unavailable }

        return controller.watchReply(to: request)
    }
}

extension DataController {
    /// Serial on the main queue so a retry cannot interleave with an earlier insert.
    @MainActor
    func watchReply(to request: WatchRequest) -> WatchReply {
        let context = container.viewContext
        // Never publish, commit or roll back pending edits in a phone sheet.
        guard !context.hasChanges else { return .unavailable }
        do {
            switch request {
            case .refresh:
                return .summary(try watchSummary())
            case .save(let entry), .undo(let entry):
                let lookup: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                lookup.predicate = NSPredicate(format: "id == %@", entry.id as CVarArg)
                lookup.fetchLimit = 1
                let existing = try context.fetch(lookup).first
                let digits = CurrencyDigits.fractionDigits(for: entry.currency)
                guard let amount = entry.amount.value(digits: digits) else { return .failed }

                let reply: WatchReply
                if let existing {
                    guard !existing.income, !existing.isTransfer, existing.splitID == nil,
                          existing.account == nil, existing.wrappedNote.isEmpty, !existing.onceRecurring,
                          existing.currencyCode == entry.currency, existing.amount == amount,
                          existing.category?.id == entry.categoryID else { return .changed }
                    // The acknowledgment may have been lost after a successful write.
                    guard let date = existing.date else { return .changed }
                    let deadline = date.addingTimeInterval(WatchExpense.undoInterval)
                    if case .save = request { return .saved(undoUntil: deadline) }
                    guard date <= Date(), Date() < deadline else { return .changed }
                    context.delete(existing)
                    reply = .undone
                } else {
                    if case .undo = request { return .undone }
                    guard entry.currency == mainCurrency else { return .changed }
                    var category: Category?
                    if let id = entry.categoryID {
                        let categories: NSFetchRequest<Category> = Category.fetchRequest()
                        categories.predicate = NSPredicate(format: "id == %@ AND income == NO", id as CVarArg)
                        categories.fetchLimit = 1
                        guard let match = try context.fetch(categories).first else { return .changed }
                        category = match
                    }
                    let now = Date()
                    let transaction = insertTransaction(note: "", category: category, income: false,
                                                        amount: amount, currencyCode: entry.currency, date: now)
                    transaction.id = entry.id
                    reply = .saved(undoUntil: now.addingTimeInterval(WatchExpense.undoInterval))
                }
                save()
                guard !context.hasChanges else {
                    context.rollback()
                    return .failed
                }
                return reply
            }
        } catch {
            return .failed
        }
    }

    private func watchSummary() throws -> WatchSummary {
        let context = container.viewContext
        let converter = currencyConverter
        guard let today = Calendar.current.dateInterval(of: .day, for: Date()) else { throw CocoaError(.formatting) }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = budgetPredicate(from: today.start, to: today.end, category: nil)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]
        let expenses = try context.fetch(request)
        var report = ConversionReport()
        var byColour: [String: Double] = [:]
        for expense in expenses {
            byColour[expense.wrappedColour, default: 0] += converter.amount(of: expense.money, report: &report)
        }
        let segments = byColour.map { WatchSummary.Segment(hex: $0.key, amount: $0.value) }
            .filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }

        var budget: WatchSummary.Budget?
        if let overall = try context.fetch(fetchRequestForMainBudget()).first {
            let period = BudgetPeriod(type: Int(overall.type), start: overall.wrappedDate).current
            request.predicate = budgetPredicate(from: period.start, to: period.end, category: nil, accounts: overall.accountPredicate)
            request.sortDescriptors = nil
            let total = try context.fetch(request).total(using: converter)
            report.merge(total.report)
            let carry = rolloverCarryIn(for: overall, category: nil, at: period.start)
            let snapshot = BudgetSnapshot(amount: overall.amount, spent: total.value, period: period, carryIn: carry)
            budget = .init(period: period.type, remaining: snapshot.amount - snapshot.spent, spentShare: snapshot.share)
        }

        let categories = try context.fetch(fetchRequestForCategories(income: false)).compactMap { item in
            item.id.map { WatchSummary.Category(id: $0, name: item.wrappedName, emoji: item.wrappedEmoji) }
        }
        return WatchSummary(currency: mainCurrency, digits: CurrencyDigits.fractionDigits(for: mainCurrency),
                            spent: byColour.values.reduce(0, +), count: expenses.count, segments: segments,
                            budget: budget, categories: categories, suggestedID: expenses.first?.category?.id,
                            approximate: report.isApproximate, missingRates: !report.isComplete)
    }
}
