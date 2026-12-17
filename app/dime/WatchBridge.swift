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
    /// How many transactions the watch's log shows. Small enough for one WatchConnectivity message.
    static let watchLogLength = 50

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
                    guard watchEntry(entry, amount: amount, matches: existing) else { return .changed }
                    // The acknowledgment may have been lost after a successful write.
                    guard let date = existing.date else { return .changed }
                    let deadline = date.addingTimeInterval(WatchEntry.undoInterval)
                    if case .save = request { return .saved(undoUntil: deadline) }
                    guard date <= Date(), Date() < deadline else { return .changed }
                    if existing.isTransfer {
                        deleteInterestCharges(forTransfer: existing.transferID)
                        if let incoming = existing.transferCounterpart { context.delete(incoming) }
                    }
                    context.delete(existing)
                    reply = .undone
                } else {
                    if case .undo = request { return .undone }
                    guard entry.currency == mainCurrency, let account = watchAccount(entry.account) else { return .changed }
                    let now = Date()
                    switch entry.kind {
                    case .transfer:
                        guard entry.categoryID == nil, let key = entry.toAccount, key != entry.account,
                              let destination = watchAccount(key) else { return .changed }
                        let legs = saveTransfer(from: account, to: destination, amount: amount,
                                                currencyCode: entry.currency, date: now, note: "")
                        // The outgoing leg carries the watch's id, so a retry or an undo finds this transfer.
                        legs.outgoing.id = entry.id
                    case .expense, .income:
                        guard entry.toAccount == nil else { return .changed }
                        var category: Category?
                        if let id = entry.categoryID {
                            let categories: NSFetchRequest<Category> = Category.fetchRequest()
                            categories.predicate = NSPredicate(format: "id == %@ AND income == %@", id as CVarArg,
                                                               NSNumber(value: entry.kind == .income))
                            categories.fetchLimit = 1
                            guard let match = try context.fetch(categories).first else { return .changed }
                            category = match
                        }
                        let transaction = insertTransaction(note: "", category: category, income: entry.kind == .income,
                                                            amount: amount, currencyCode: entry.currency,
                                                            account: account.account, date: now)
                        transaction.id = entry.id
                        // Spending from a goal is now and then, as on the phone.
                        if account.account?.isGoal != true { AccountPreferences.record(account) }
                    }
                    reply = .saved(undoUntil: now.addingTimeInterval(WatchEntry.undoInterval))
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

    /// Main, or one of the user's accounts that still exists.
    private func watchAccount(_ key: String) -> AccountChoice? {
        key == MainAccount.key ? .main : accounts().first { $0.key == key }.map(AccountChoice.account)
    }

    /// Whether a stored transaction is still exactly what the watch saved, so a retry or an undo can't touch an edit.
    private func watchEntry(_ entry: WatchEntry, amount: Double, matches existing: Transaction) -> Bool {
        guard existing.splitID == nil, existing.wrappedNote.isEmpty, !existing.onceRecurring,
              existing.currencyCode == entry.currency, existing.amount == amount,
              existing.accountChoice.key == entry.account else { return false }
        switch entry.kind {
        case .transfer:
            guard existing.isTransfer, !existing.income, let incoming = existing.transferCounterpart else { return false }
            return incoming.accountChoice.key == entry.toAccount && incoming.amount == amount
                && incoming.currencyCode == entry.currency && incoming.wrappedNote.isEmpty
        case .expense, .income:
            return !existing.isTransfer && existing.income == (entry.kind == .income)
                && existing.category?.id == entry.categoryID && entry.toAccount == nil
        }
    }

    private func watchSummary() throws -> WatchSummary {
        let context = container.viewContext
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]
        // Room for both legs of each transfer, then one row per transfer as on the phone's Log.
        request.fetchLimit = 2 * Self.watchLogLength
        let recent = try context.fetch(request).oneLegPerTransfer().prefix(Self.watchLogLength).compactMap { item in
            item.id.map {
                WatchSummary.Item(id: $0, title: item.displayTitle,
                                  emoji: item.isTransfer ? nil : item.category?.wrappedEmoji,
                                  amount: item.amount, currency: item.currencyCode ?? mainCurrency,
                                  income: item.income && !item.isTransfer, transfer: item.isTransfer,
                                  date: item.wrappedDate)
            }
        }

        func categories(income: Bool) throws -> [WatchSummary.Category] {
            try context.fetch(fetchRequestForCategories(income: income)).compactMap { item in
                item.id.map { WatchSummary.Category(id: $0, name: item.wrappedName, emoji: item.wrappedEmoji) }
            }
        }
        // The category of the latest expense or income, to start the next one with.
        func lastCategory(income: Bool) -> UUID? {
            let last: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            last.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "income == %@ AND category != nil", NSNumber(value: income)),
                TransferPredicate.excluded
            ])
            last.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]
            last.fetchLimit = 1
            return (try? context.fetch(last))?.first?.category?.id
        }
        let userAccounts = accounts()
        return WatchSummary(currency: mainCurrency, digits: CurrencyDigits.fractionDigits(for: mainCurrency),
                            recent: Array(recent), categories: try categories(income: false),
                            incomeCategories: try categories(income: true),
                            accounts: ([.main] + userAccounts.map(AccountChoice.account)).map {
                                WatchSummary.Account(id: $0.key, name: $0.name, symbol: $0.symbol)
                            },
                            suggestedID: lastCategory(income: false),
                            suggestedIncomeID: lastCategory(income: true),
                            suggestedAccount: AccountPreferences.lastUsed(among: userAccounts).key)
    }
}
