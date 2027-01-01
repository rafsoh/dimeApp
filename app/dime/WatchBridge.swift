import CoreData
import CryptoKit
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
        // Keep the watch face current: after any save, including one iCloud brings in, and on coming back.
        let center = NotificationCenter.default
        for name in [Notification.Name.NSManagedObjectContextDidSave, UIApplication.didBecomeActiveNotification,
                     UserDefaults.didChangeNotification] {
            center.addObserver(self, selector: #selector(figuresMayHaveChanged), name: name, object: nil)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { figuresMayHaveChanged() }
    }

    // MARK: Watch face

    /// Only touched on the main queue.
    private var glanceGeneration = 0
    private var sentGlance: WatchGlance?

    /// Saves come in bursts, so wait for them to settle before working the totals out again.
    @objc private func figuresMayHaveChanged() {
        DispatchQueue.main.async {
            self.glanceGeneration += 1
            let generation = self.glanceGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard generation == self.glanceGeneration else { return }
                Task { @MainActor in self.sendGlance() }
            }
        }
    }

    /// Sends the watch face's totals when they've changed. The latest set waits for the Watch as application
    /// context, and while a Dime complication is on the face it goes straight away, within the daily allowance.
    @MainActor
    private func sendGlance() {
        let session = WCSession.default
        let controller = DataController.shared
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              Self.isReady(controller), let glance = controller.watchGlance(),
              !glance.hasSameFigures(as: sentGlance), let data = try? JSONEncoder().encode(glance) else { return }
        do {
            try session.updateApplicationContext([WatchGlance.key: data])
        } catch {
            return
        }
        sentGlance = glance
        if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo([WatchGlance.key: data])
        }
    }

    /// The store is open and settled: not restoring a backup or changing the main currency.
    @MainActor
    private static func isReady(_ controller: DataController) -> Bool {
        guard controller.isStoreLoaded, controller.storeLoadFailure == nil,
              CurrencyConverter.appGroupDefaults?.object(forKey: "firstLaunch") as? Bool == false else { return false }
        let backups = BackupManager.shared
        return !backups.isRestoring && backups.suggestedRestore == nil && backups.unrecoverableLoss == nil
            && !MainCurrencyChangeManager.shared.isWorking
            && CurrencyConverter.appGroupDefaults?.data(forKey: MainCurrencyChangeManager.pendingPlanKey) == nil
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        DispatchQueue.main.async {
            let controller = DataController.shared
            controller.whenStoreOpened {
                var committed = false
                let reply = self.handle(data, controller: controller) { committed = true }
                replyHandler((try? reply.messageData()) ?? Data())
                if committed, UIApplication.shared.applicationState == .background {
                    BackupManager.shared.didSaveInBackground()
                }
            }
        }
    }

    @MainActor
    private func handle(_ data: Data, controller: DataController, didCommit: () -> Void) -> WatchReply {
        let lock = AppLockViewModel.shared
        // A background wake may happen after a grace period expired with no scene transition.
        guard !lock.isAppLockEnabled || (lock.isAppUnLocked && UIApplication.shared.applicationState == .active)
        else { return .locked }
        guard Self.isReady(controller), let request = try? JSONDecoder().decode(WatchRequest.self, from: data)
        else { return .unavailable }
        return controller.watchReply(to: request) { store in
            guard store.saveChanges() else { return false }
            didCommit()
            return true
        }
    }
}

extension DataController {
    /// How many transactions the watch's log shows. Small enough for one WatchConnectivity message.
    static let watchLogLength = 50

    /// Serial on the phone. A pristine context lets us roll back just this request on failure.
    @MainActor
    func watchReply(to request: WatchRequest, commit: (DataController) -> Bool = { $0.saveChanges() }) -> WatchReply {
        let context = container.viewContext
        guard storeActivity == .ready, isStoreLoaded, storeLoadFailure == nil, !context.hasChanges else {
            return .unavailable
        }
        do {
            switch request {
            case .refresh:
                return .summary(try watchSummary())
            case .check(let attempt):
                let rows = try watchRows(id: attempt.id, transferID: attempt.transferID)
                if rows.isEmpty { return .absent }
                return completeWatchEntry(rows, id: attempt.id, transferID: attempt.transferID) ? .present : .changed
            case .save(let entry):
                return try saveWatchEntry(entry, commit: commit)
            case .undo(let receipt):
                let rows = try watchRows(id: receipt.id, transferID: receipt.transferID)
                if rows.isEmpty { return .undone }
                guard let original = rows.first(where: { $0.id == receipt.id }), let date = original.date,
                      date <= Date(), Date() < date.addingTimeInterval(WatchEntry.undoInterval),
                      completeWatchEntry(rows, id: receipt.id, transferID: receipt.transferID),
                      try watchFingerprint(rows) == receipt.fingerprint else { return .changed }
                // Delete precisely the rows we validated. A second fetch of a counterpart or
                // interest here could fail or select another row while iCloud is importing.
                rows.forEach(context.delete)
                return commitWatchChanges(commit) ? .undone : .failed
            }
        } catch {
            DataIntegrityLog.readFailed(error, entity: nil, operation: "fetch")
            return .failed
        }
    }

    private func commitWatchChanges(_ commit: (DataController) -> Bool) -> Bool {
        let context = container.viewContext
        // A conflicting edit from another process must defeat a stale undo, even when
        // the phone normally resolves overlapping property changes in favour of local edits.
        let policy = context.mergePolicy
        context.mergePolicy = NSErrorMergePolicy
        defer { context.mergePolicy = policy }
        guard commit(self) else {
            context.rollback()
            return false
        }
        return true
    }

    /// An account's currency for the watch, when it isn't the main one.
    private func ownCurrency(_ choice: AccountChoice) -> String? {
        let currency = choice.currency(mainCurrency: mainCurrency)
        return currency == mainCurrency.uppercased() ? nil : currency
    }

    private func saveWatchEntry(_ entry: WatchEntry, commit: (DataController) -> Bool) throws -> WatchReply {
        let context = container.viewContext
        // The main currency, or the currency of the account it comes from (checked once that's found).
        guard let amount = entry.amount.value(digits: CurrencyDigits.fractionDigits(for: entry.currency)),
              (entry.kind == .transfer) == (entry.transferID != nil), entry.transferID != entry.id
        else { return .changed }

        let existing = try watchRows(id: entry.id, transferID: entry.transferID)
        if !existing.isEmpty {
            // Never grant a new Undo for a replay. A phone edit may have happened since the first save.
            guard completeWatchEntry(existing, id: entry.id, transferID: entry.transferID),
                  let first = existing.first(where: { $0.id == entry.id }),
                  first.amount == amount, first.currencyCode == entry.currency, first.wrappedNote.isEmpty,
                  first.accountChoice.key == entry.account, first.category?.id == entry.categoryID,
                  first.income == (entry.kind == .income),
                  existing.first(where: { $0.isTransfer && $0.income })?.accountChoice.key == entry.toAccount
            else { return .changed }
            return .present
        }

        let accounts = try watchAccounts()
        func resolve(_ key: String) -> AccountChoice? {
            key == MainAccount.key ? .main : accounts.first { $0.key == key }.map(AccountChoice.account)
        }
        guard let account = resolve(entry.account),
              entry.currency == mainCurrency || entry.currency == account.currency(mainCurrency: mainCurrency)
        else { return .changed }

        let now = Date()
        switch entry.kind {
        case .transfer:
            guard let transferID = entry.transferID, entry.categoryID == nil, let key = entry.toAccount,
                  key != entry.account, let destination = resolve(key) else { return .changed }
            if let debt = destination.account, debt.isDebt, debt.interestRate > 0,
               !canPricePayment(to: debt, currency: entry.currency, on: now) {
                refreshExchangeRates(force: true, including: [now])
                return .missingRate
            }
            let legs = stageTransfer(from: account, to: destination, amount: amount,
                                     currencyCode: entry.currency, date: now, note: "", newTransferID: transferID)
            legs.outgoing.id = entry.id
        case .expense, .income:
            guard entry.toAccount == nil else { return .changed }
            var category: Category?
            if let id = entry.categoryID {
                let lookup: NSFetchRequest<Category> = Category.fetchRequest()
                lookup.predicate = NSPredicate(format: "id == %@", id as CVarArg)
                lookup.fetchLimit = 2
                lookup.shouldRefreshRefetchedObjects = true
                let matches = try context.fetch(lookup)
                guard matches.count == 1, let match = matches.first, match.income == (entry.kind == .income)
                else { return .changed }
                category = match
            }
            let transaction = insertTransaction(note: "", category: category, income: entry.kind == .income,
                                                amount: amount, currencyCode: entry.currency,
                                                account: account.account, date: now)
            transaction.id = entry.id
        }

        let rows = context.insertedObjects.compactMap { $0 as? Transaction }
        guard completeWatchEntry(rows, id: entry.id, transferID: entry.transferID) else {
            context.rollback()
            return .failed
        }
        guard commitWatchChanges(commit) else { return .failed }
        if entry.kind != .transfer, account.account?.isGoal != true { AccountPreferences.record(account) }
        // A successful write remains successful even if we cannot issue an Undo receipt.
        guard let fingerprint = try? watchFingerprint(rows) else { return .present }
        return .saved(WatchReceipt(id: entry.id, transferID: entry.transferID,
                                   undoUntil: now.addingTimeInterval(WatchEntry.undoInterval), fingerprint: fingerprint))
    }

    private func watchRows(id: UUID, transferID: UUID?) throws -> [Transaction] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        var predicates = [NSPredicate(format: "id == %@", id as CVarArg)]
        if let transferID {
            predicates.append(NSPredicate(format: "transferID == %@ OR splitID == %@", transferID as CVarArg, transferID as CVarArg))
        }
        request.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
        request.shouldRefreshRefetchedObjects = true
        return try container.viewContext.fetch(request)
    }

    private func completeWatchEntry(_ rows: [Transaction], id: UUID, transferID: UUID?) -> Bool {
        guard let first = rows.first(where: { $0.id == id }), first.splitID == nil,
              first.transferID == transferID, Set(rows.compactMap(\.id)).count == rows.count else { return false }
        guard let transferID else { return rows.count == 1 }
        let legs = rows.filter { $0.transferID == transferID }
        let interest = rows.filter { !$0.isTransfer && $0.splitID == transferID }
        guard legs.count == 2, !first.income, let incoming = legs.first(where: \.income),
              first.amount == incoming.amount, first.currencyCode == incoming.currencyCode,
              first.account != incoming.account, first.date == incoming.date, incoming.splitID == nil,
              interest.count <= 1, rows.count == legs.count + interest.count else { return false }
        return true
    }

    /// Hash the original persisted identities and values, including the interest row. A rename
    /// of the account is fine, a reassignment, re-created row or date-only edit is not.
    private func watchFingerprint(_ rows: [Transaction]) throws -> Data {
        let values = rows.sorted { $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString }.map { row in
            WatchRow(object: row.objectID.uriRepresentation(), id: row.id, transfer: row.transferID, split: row.splitID,
                     account: row.account?.objectID.uriRepresentation(), category: row.category?.objectID.uriRepresentation(),
                     amount: row.amount, currency: row.currencyCode, income: row.income, note: row.note,
                     date: row.date, day: row.day, month: row.month, recurring: row.onceRecurring,
                     type: row.recurringType, coefficient: row.recurringCoefficient)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: try encoder.encode(values)))
    }

    private struct WatchRow: Encodable {
        let object: URL
        let id, transfer, split: UUID?
        let account, category: URL?
        let amount: Double
        let currency: String?
        let income: Bool
        let note: String?
        let date, day, month: Date?
        let recurring: Bool
        let type, coefficient: Int16
    }

    private enum WatchReadError: Error { case ambiguousID }

    private func watchAccounts() throws -> [Account] {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        request.shouldRefreshRefetchedObjects = true
        let accounts = try container.viewContext.fetch(request)
        guard Set(accounts.map(\.key)).count == accounts.count else { throw WatchReadError.ambiguousID }
        return accounts.sorted { ($0.order, $0.key) < ($1.order, $1.key) }
    }

    private func watchSummary() throws -> WatchSummary {
        let context = container.viewContext
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        // Balance adjustments only correct a balance, and the watch shows spending.
        request.predicate = BalanceAdjustmentPredicate.excluding(NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg))
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]
        // Room for both legs of each transfer, then one row per transfer as on the phone's Log.
        request.fetchLimit = 2 * Self.watchLogLength
        request.shouldRefreshRefetchedObjects = true
        var displayed = Set<UUID>()
        let recent = try context.fetch(request).oneLegPerTransfer().prefix(Self.watchLogLength).map { item in
            // Old imports can lack IDs. Never silently drop their rows or collapse duplicates in SwiftUI.
            // These IDs are only used for display, never for a mutation.
            let id = item.id.flatMap { displayed.insert($0).inserted ? $0 : nil } ?? UUID()
            let currency = item.currencyCode ?? mainCurrency
            return WatchSummary.Item(id: id, title: String(item.displayTitle.prefix(120)),
                                     emoji: item.isTransfer ? nil : item.category?.wrappedEmoji,
                                     amount: item.amount, currency: currency,
                                     income: item.income && !item.isTransfer, transfer: item.isTransfer,
                                     date: item.wrappedDate, fractionDigits: CurrencyDigits.fractionDigits(for: currency))
        }

        func categories(income: Bool) throws -> [WatchSummary.Category] {
            let request = fetchRequestForCategories(income: income)
            request.shouldRefreshRefetchedObjects = true
            let fetched = try context.fetch(request)
            // Ungrouped categories first, then each group's, as the phone's picker lists them.
            let resolved = CategoryGroups.resolve(groups: try context.fetch(NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup")), categories: fetched, memberships: CategoryGroups.memberships(in: context), income: income)
            var ordered: [(Category, CategoryGroup?)] = resolved.rows.compactMap { row in
                if case let .category(category) = row { return (category, nil) }
                return nil
            }
            for row in resolved.rows {
                if case let .group(group, members) = row {
                    ordered += members.map { ($0, group) }
                }
            }
            return ordered.compactMap { item, group in
                item.id.map { WatchSummary.Category(id: $0, name: item.wrappedName, emoji: item.wrappedEmoji, group: group?.wrappedName, groupID: group?.id) }
            }
        }
        // The category of the latest expense or income so far, to start the next one with. One still to come isn't it.
        func lastCategory(income: Bool) throws -> UUID? {
            let last: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            last.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "income == %@ AND category != nil", NSNumber(value: income)),
                NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg),
                TransferPredicate.excluded
            ])
            last.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)]
            last.fetchLimit = 1
            return try context.fetch(last).first?.category?.id
        }
        let userAccounts = try watchAccounts()
        let expenses = try categories(income: false)
        let incomes = try categories(income: true)
        let all = expenses + incomes
        guard Set(all.map(\.id)).count == all.count else { throw WatchReadError.ambiguousID }
        var summary = WatchSummary(currency: mainCurrency, digits: CurrencyDigits.fractionDigits(for: mainCurrency),
                            recent: recent, categories: expenses,
                            incomeCategories: incomes,
                            accounts: ([.main] + userAccounts.map(AccountChoice.account)).map {
                                WatchSummary.Account(id: $0.key, name: $0.name, symbol: $0.symbol, currency: ownCurrency($0), digits: ownCurrency($0).map(CurrencyDigits.fractionDigits(for:)))
                            },
                            suggestedID: try lastCategory(income: false),
                            suggestedIncomeID: try lastCategory(income: true),
                            suggestedAccount: AccountPreferences.lastUsed(among: userAccounts).key)
        summary.glance = watchGlance()
        return summary
    }

    /// Spending today, this week and this month as the Log's totals count it, and the overall budget as its
    /// widgets show it, for the watch face. Call on the main queue.
    func watchGlance(now: Date = .now) -> WatchGlance? {
        guard storeActivity == .ready, isStoreLoaded, storeLoadFailure == nil else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstWeekday") ?? 0
        calendar.minimumDaysInFirstWeek = 4

        let day = calendar.startOfDay(for: now)
        let week = calendar.date(from: calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: now)) ?? day
        let month = getStartOfMonth(startDay: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstDayOfMonth") ?? 0)
        // The same fetches as the Log's Today, This Week and This Month totals.
        func total(_ type: Int, until end: Date?) -> WatchGlance.Total {
            let spent = logViewTotal(type: type, income: false)
            let until = end.flatMap { $0 > now ? $0 : nil } ?? now.addingTimeInterval(60 * 60)
            return .init(spent: spent.value, until: until, approximate: spent.report.isApproximate || !spent.report.isComplete)
        }

        var budget: WatchGlance.Budget?
        if let overall = results(for: fetchRequestForMainBudget()).first {
            let period = BudgetPeriod(type: Int(overall.type), start: overall.wrappedDate).current
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            request.predicate = budgetPredicate(from: period.start, to: period.end, category: nil, accounts: overall.accountPredicate)
            let spending = results(for: request).total(using: currencyConverter)
            let carry = rolloverCarryIn(for: overall, category: nil, at: period.start)
            let snapshot = BudgetSnapshot(amount: overall.amount, spent: spending.value, period: period, carryIn: carry)
            budget = .init(amount: snapshot.amount, spent: snapshot.spent, until: period.end,
                           approximate: spending.report.isApproximate || !spending.report.isComplete)
        }

        return WatchGlance(currency: mainCurrency, digits: CurrencyDigits.fractionDigits(for: mainCurrency),
                           today: total(1, until: calendar.date(byAdding: .day, value: 1, to: day)),
                           week: total(2, until: calendar.date(byAdding: .weekOfYear, value: 1, to: week)),
                           month: total(3, until: monthPeriodStart(after: month)),
                           budget: budget,
                           hidesAmounts: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: "widgetsHideAmountsWhenLocked") as? Bool ?? true,
                           made: now)
    }
}
