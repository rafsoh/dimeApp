@testable import dime
import XCTest
#if canImport(CoreData)
import CoreData
#endif

final class WatchTests: XCTestCase {
    private func amount(_ string: String, digits: Int = 2) -> WatchAmount {
        var result = WatchAmount()
        for key in string { result.enter(String(key), digits: digits) }
        return result
    }

    func testCurrencyPrecision() {
        XCTAssertEqual(amount("004.5.09").text, "4.50")
        XCTAssertEqual(amount(".0759", digits: 3).value(digits: 3), 0.075)
        XCTAssertEqual(amount("100.", digits: 0).text, "100")
        XCTAssertNil(amount("1.25").value(digits: 0))
        XCTAssertNil(amount("1.234", digits: 3).value(digits: 2))
    }

    func testInvalidAmountsAndDeletion() {
        XCTAssertNil(amount("").value(digits: 2))
        XCTAssertNil(amount("0.00").value(digits: 2))
        var input = amount(".5")
        XCTAssertEqual(input.text, "0.5")
        input.delete()
        XCTAssertEqual(input.text, "0.")
        for _ in 0..<4 { input.delete() }
        XCTAssertEqual(input.text, "")
        XCTAssertEqual(amount("1234567890.99").text, "123456789.99")
    }

    func testRejectInvalidPayload() throws {
        for raw in ["-1", "0.00001", "NaN", "1e9", "inf", "1000000000"] {
            let entry = try JSONDecoder().decode(WatchAmount.self, from: Data("{\"text\":\"\(raw)\"}".utf8))
            XCTAssertNil(entry.value(digits: 2))
        }
    }

    func testRequestRoundTrip() throws {
        let expense = WatchEntry(id: UUID(), kind: .expense, amount: amount("4.50"), currency: "USD",
                                 categoryID: UUID(), account: "main", toAccount: nil)
        let transfer = WatchEntry(id: UUID(), kind: .transfer, amount: amount("20"), currency: "USD",
                                  categoryID: nil, account: "main", toAccount: UUID().uuidString, transferID: UUID())
        let receipt = WatchReceipt(id: expense.id, transferID: nil, undoUntil: Date(), fingerprint: Data([2]))
        for request in [WatchRequest.refresh, .save(expense), .undo(receipt), .save(transfer), WatchRequest.save(transfer).afterLostReply] {
            let encoded = try JSONEncoder().encode(request)
            XCTAssertEqual(try JSONDecoder().decode(WatchRequest.self, from: encoded), request)
        }
    }

    func testSummaryRoundTrip() throws {
        let id = UUID()
        let summary = WatchSummary(currency: "USD", digits: 2,
                                   recent: [.init(id: UUID(), title: "Lunch", emoji: "🍔", amount: 12.5, currency: "EUR",
                                                  income: false, transfer: false, date: Date(timeIntervalSince1970: 1_800_000_000))],
                                   categories: [.init(id: id, name: "Food", emoji: "🍔")],
                                   incomeCategories: [.init(id: UUID(), name: "Salary", emoji: "💼")],
                                   accounts: [.init(id: "main", name: "Main", symbol: "wallet.bifold")],
                                   suggestedID: id, suggestedIncomeID: nil, suggestedAccount: "main")
        XCTAssertTrue(summary.containsSelection(kind: .expense, account: "main", destination: nil, category: id))
        XCTAssertFalse(summary.containsSelection(kind: .income, account: "main", destination: nil, category: id))
        XCTAssertFalse(summary.containsSelection(kind: .expense, account: "deleted", destination: nil, category: nil))
        XCTAssertFalse(summary.containsSelection(kind: .transfer, account: "main", destination: "deleted", category: nil))
        let data = try JSONEncoder().encode(WatchReply.summary(summary))
        XCTAssertEqual(try JSONDecoder().decode(WatchReply.self, from: data), .summary(summary))
        var larger = summary
        larger.recent = Array(repeating: summary.recent[0], count: 50)
        let reduced = try WatchReply.summary(larger).messageData(maxBytes: data.count)
        XCTAssertEqual(try JSONDecoder().decode(WatchReply.self, from: reduced), .summary(summary))
        let oversized = try WatchReply.summary(larger).messageData(maxBytes: 50)
        XCTAssertEqual(try JSONDecoder().decode(WatchReply.self, from: oversized), .tooLarge)
    }

    func testEntriesAreCheckedAgainstTheirAccountsCurrency() {
        func summary(_ main: String = "USD", card: String? = "EUR", digits: Int? = 2) -> WatchSummary {
            WatchSummary(currency: main, digits: 2, recent: [], categories: [], incomeCategories: [],
                         accounts: [.init(id: "main", name: "Main", symbol: "wallet.bifold"),
                                    .init(id: "card", name: "Card", symbol: "creditcard", currency: card, digits: digits)],
                         suggestedID: nil, suggestedIncomeID: nil, suggestedAccount: "main")
        }
        let entry = WatchEntry(id: UUID(), kind: .expense, amount: amount("12"), currency: "EUR",
                               categoryID: nil, account: "card", toAccount: nil)
        XCTAssertTrue(summary().keepsCurrency(of: entry))
        XCTAssertFalse(summary(card: nil, digits: nil).keepsCurrency(of: entry))

        XCTAssertTrue(summary().keepsCurrency(of: "card", since: summary()))
        XCTAssertFalse(summary(card: "JPY", digits: 0).keepsCurrency(of: "card", since: summary()))
        XCTAssertFalse(summary("GBP").keepsCurrency(of: "main", since: summary()))
    }

    func testGlanceRoundTripAndPeriodsThatEnd() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let midnight = now.addingTimeInterval(3600)
        let sunday = now.addingTimeInterval(3 * 86400)
        var glance = WatchGlance(currency: "USD", digits: 2,
                                 today: .init(spent: 12.5, until: midnight), week: .init(spent: 80, until: sunday),
                                 month: .init(spent: 300, until: sunday, approximate: true),
                                 budget: .init(amount: 500, spent: 620, until: midnight), hidesAmounts: false, made: now)
        let data = try JSONEncoder().encode(glance)
        XCTAssertEqual(try JSONDecoder().decode(WatchGlance.self, from: data), glance)

        XCTAssertEqual(glance.spent(glance.today, at: now), 12.5)
        XCTAssertEqual(glance.spent(glance.today, at: midnight), 0)
        XCTAssertEqual(glance.spent(glance.week, at: midnight), 80)
        XCTAssertEqual(glance.changes(after: now), [midnight, sunday])
        XCTAssertEqual(glance.changes(after: midnight), [sunday])
        guard case .current(let budget) = glance.budget(at: now) else { return XCTFail("Expected the current budget") }
        XCTAssertTrue(budget.isOver)
        XCTAssertEqual(budget.left, -120)
        XCTAssertEqual(budget.share, 1)
        XCTAssertEqual(glance.budget(at: midnight), .ended)

        var later = glance
        later.made = now.addingTimeInterval(60)
        XCTAssertTrue(later.hasSameFigures(as: glance))
        later.today.spent = 13
        XCTAssertFalse(later.hasSameFigures(as: glance))
        glance.budget = nil
        XCTAssertEqual(glance.budget(at: now), .noBudget)

        // A phone from before complications sent no glance, and a newer Watch still reads its summary.
        let summary = WatchSummary(currency: "USD", digits: 2, recent: [], categories: [], incomeCategories: [],
                                   accounts: [.init(id: "main", name: "Main", symbol: "wallet.bifold")],
                                   suggestedID: nil, suggestedIncomeID: nil, suggestedAccount: "main", glance: glance)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(summary)) as? [String: Any])
        json["glance"] = nil
        let old = try JSONDecoder().decode(WatchSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.glance)
        XCTAssertEqual(try JSONDecoder().decode(WatchSummary.self, from: JSONEncoder().encode(summary)).glance, glance)
    }

    func testGlanceMoneyDropsCentsFromAHundred() {
        let glance = WatchGlance(currency: "USD", digits: 2, today: .init(spent: 0, until: .distantFuture),
                                 week: .init(spent: 0, until: .distantFuture), month: .init(spent: 0, until: .distantFuture),
                                 made: Date())
        XCTAssertTrue(glance.money(4.5).contains("50"))
        XCTAssertFalse(glance.money(312.4).contains("40"))
        XCTAssertTrue(glance.money(4.5, approximate: true).hasPrefix("≈"))
    }

    @MainActor
    func testGlanceCountsTodaysSpendingButNotTransfersOrIncome() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let before = try XCTUnwrap(controller.watchGlance())
        let expense = controller.insertTransaction(note: "Watch glance test", category: nil, income: false, amount: 7.25,
                                                   currencyCode: controller.mainCurrency, date: Date().addingTimeInterval(-1))
        let income = controller.insertTransaction(note: "Watch glance test", category: nil, income: true, amount: 100,
                                                  currencyCode: controller.mainCurrency, date: Date().addingTimeInterval(-1))
        try context.save()
        defer {
            context.delete(expense)
            context.delete(income)
            controller.save()
        }

        let after = try XCTUnwrap(controller.watchGlance())
        XCTAssertEqual(after.today.spent - before.today.spent, 7.25, accuracy: 0.001)
        XCTAssertEqual(after.week.spent - before.week.spent, 7.25, accuracy: 0.001)
        XCTAssertEqual(after.month.spent - before.month.spent, 7.25, accuracy: 0.001)
        XCTAssertEqual(after.currency, controller.mainCurrency)
        let now = Date()
        for total in [after.today, after.week, after.month] { XCTAssertGreaterThan(total.until, now) }
        XCTAssertLessThanOrEqual(after.today.until, after.week.until)
        XCTAssertLessThanOrEqual(after.today.until, Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    func testLostRepliesOnlyAllowStatusChecksAcrossRelaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let recovery = WatchRecovery(file: file)
        let id = UUID()
        let transfer = UUID()
        let entry = WatchEntry(id: id, kind: .transfer, amount: amount("123.45"), currency: "USD",
                               categoryID: nil, account: "main", toAccount: "savings", transferID: transfer)
        let receipt = WatchReceipt(id: id, transferID: transfer, undoUntil: Date(), fingerprint: Data([1]))
        for request in [WatchRequest.save(entry), .undo(receipt)] {
            XCTAssertNil(try recovery.pending())
            let attempt = try XCTUnwrap(request.mutation)
            try recovery.begin(attempt)
            let stored = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(stored.contains("123.45"))
            XCTAssertFalse(stored.contains("savings"))
            let reopened = WatchRecovery(file: file)
            let check = WatchRequest.check(try XCTUnwrap(reopened.pending()))
            XCTAssertEqual(check, request.afterLostReply)
            XCTAssertEqual(check.afterLostReply, check)
            XCTAssertNil(check.mutation)
            XCTAssertFalse(check.resolvesAttempt(with: .locked))
            XCTAssertFalse(check.resolvesAttempt(with: .unavailable))
            XCTAssertFalse(check.resolvesAttempt(with: .failed))
            XCTAssertTrue(check.resolvesAttempt(with: .present))
            XCTAssertTrue(check.resolvesAttempt(with: .absent))
            try reopened.clear()
        }
        try Data("invalid".utf8).write(to: file)
        XCTAssertThrowsError(try recovery.pending())
    }

    func testMismatchedRepliesCannotConfirmOrClearASave() {
        let entry = WatchEntry(id: UUID(), kind: .expense, amount: amount("99"), currency: "USD",
                               categoryID: nil, account: "main", toAccount: nil)
        let request = WatchRequest.save(entry)
        let wrongID = WatchReceipt(id: UUID(), transferID: nil, undoUntil: Date(), fingerprint: Data())
        XCTAssertFalse(request.resolvesAttempt(with: .saved(wrongID)))
        XCTAssertFalse(request.resolvesAttempt(with: .undone))
        XCTAssertFalse(request.resolvesAttempt(with: .absent))
        XCTAssertTrue(request.resolvesAttempt(with: .failed))
        XCTAssertTrue(request.resolvesAttempt(with: .locked))
    }

    #if canImport(CoreData)
    @MainActor
    func testRetryAndUndoAffectOnlyOneExpense() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let entry = WatchEntry(id: UUID(), kind: .expense, amount: amount("42"), currency: controller.mainCurrency,
                               categoryID: nil, account: "main", toAccount: nil)
        let lookup: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        lookup.predicate = NSPredicate(format: "id == %@", entry.id as CVarArg)
        defer {
            for record in (try? context.fetch(lookup)) ?? [] { context.delete(record) }
            controller.save()
        }

        let first = controller.watchReply(to: .save(entry))
        guard case .saved(let receipt) = first else { return XCTFail("Expected a saved expense") }
        XCTAssertGreaterThan(receipt.undoUntil, Date())
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .present)
        XCTAssertEqual(try context.count(for: lookup), 1)
        let saved = try XCTUnwrap(context.fetch(lookup).first)
        XCTAssertFalse(saved.income)
        XCTAssertEqual(saved.amount, 42)
        XCTAssertNil(saved.account)
        saved.note = "Edited on phone"
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .changed)
        saved.note = ""
        let originalDate = try XCTUnwrap(saved.date)
        controller.setDate(originalDate.addingTimeInterval(-5), on: saved)
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .changed)
        controller.setDate(originalDate, on: saved)
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .undone)
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .undone)
        XCTAssertEqual(try context.count(for: lookup), 0)
    }

    @MainActor
    func testStaleCategoryDoesNotSave() async {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let entry = WatchEntry(id: UUID(), kind: .expense, amount: amount("42"), currency: controller.mainCurrency,
                               categoryID: UUID(), account: "main", toAccount: nil)
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .changed)
        let gone = WatchEntry(id: UUID(), kind: .income, amount: amount("42"), currency: controller.mainCurrency,
                              categoryID: nil, account: UUID().uuidString, toAccount: nil)
        XCTAssertEqual(controller.watchReply(to: .save(gone)), .changed)
    }

    @MainActor
    func testSuggestedCategorySkipsUpcomingTransactions() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        var made: [NSManagedObject] = []
        defer {
            made.reversed().forEach(context.delete)
            controller.save()
        }
        func log(_ name: String, at date: Date) -> UUID? {
            let category = dime.Category(context: context)
            category.id = UUID()
            category.name = name
            category.emoji = "🧪"
            category.income = false
            made.append(category)
            made.append(controller.insertTransaction(note: name, category: category, income: false, amount: 5,
                                                     currencyCode: controller.mainCurrency, date: date))
            return category.id
        }
        let latest = log("Watch coffee", at: Date())
        _ = log("Watch rent", at: Date().addingTimeInterval(400 * 86400))
        try context.save()

        guard case .summary(let summary) = controller.watchReply(to: .refresh) else { return XCTFail("Expected a summary") }
        XCTAssertEqual(summary.suggestedID, latest)
    }

    @MainActor
    func testIncomeGoesIntoChosenAccount() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let card = Account(context: context)
        card.id = UUID()
        card.name = "Watch test card"
        try context.save()
        let entry = WatchEntry(id: UUID(), kind: .income, amount: amount("12.5"), currency: controller.mainCurrency,
                               categoryID: nil, account: card.key, toAccount: nil)
        let lookup: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        lookup.predicate = NSPredicate(format: "id == %@", entry.id as CVarArg)
        defer {
            for record in (try? context.fetch(lookup)) ?? [] { context.delete(record) }
            context.delete(card)
            controller.save()
        }

        guard case .saved(let receipt) = controller.watchReply(to: .save(entry)) else { return XCTFail("Expected a saved income") }
        let saved = try XCTUnwrap(context.fetch(lookup).first)
        XCTAssertTrue(saved.income)
        XCTAssertFalse(saved.isTransfer)
        XCTAssertEqual(saved.account, card)
        XCTAssertEqual(saved.amount, 12.5)
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .undone)
        XCTAssertEqual(try context.count(for: lookup), 0)
    }

    @MainActor
    func testTransferSavesBothLegsAndUndoesBoth() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let savings = Account(context: context)
        savings.id = UUID()
        savings.name = "Watch test savings"
        try context.save()
        let entry = WatchEntry(id: UUID(), kind: .transfer, amount: amount("30"), currency: controller.mainCurrency,
                               categoryID: nil, account: MainAccount.key, toAccount: savings.key, transferID: UUID())
        let lookup: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        lookup.predicate = NSPredicate(format: "id == %@", entry.id as CVarArg)
        var transferID: UUID?
        defer {
            if let transferID {
                let legs: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
                legs.predicate = NSPredicate(format: "transferID == %@", transferID as CVarArg)
                for record in (try? context.fetch(legs)) ?? [] { context.delete(record) }
            }
            context.delete(savings)
            controller.save()
        }

        let sameAccount = WatchEntry(id: UUID(), kind: .transfer, amount: amount("30"), currency: controller.mainCurrency,
                                     categoryID: nil, account: savings.key, toAccount: savings.key, transferID: UUID())
        XCTAssertEqual(controller.watchReply(to: .save(sameAccount)), .changed)

        let first = controller.watchReply(to: .save(entry))
        guard case .saved(let receipt) = first else { return XCTFail("Expected a saved transfer") }
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .present)
        let outgoing = try XCTUnwrap(context.fetch(lookup).first)
        transferID = outgoing.transferID
        XCTAssertFalse(outgoing.income)
        XCTAssertNil(outgoing.account)
        let incoming = try XCTUnwrap(outgoing.transferCounterpart)
        XCTAssertTrue(incoming.income)
        XCTAssertEqual(incoming.account, savings)
        XCTAssertEqual(incoming.amount, 30)
        incoming.onceRecurring = true
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .changed)
        incoming.onceRecurring = false
        try context.save()

        guard case .summary(let summary) = controller.watchReply(to: .refresh) else { return XCTFail("Expected a summary") }
        XCTAssertEqual(summary.recent.filter { $0.id == entry.id }.count, 1)
        XCTAssertTrue(summary.recent.first { $0.id == entry.id }?.transfer == true)
        XCTAssertFalse(summary.recent.contains { $0.id == incoming.id })

        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .undone)
        let legs: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        legs.predicate = NSPredicate(format: "transferID == %@", try XCTUnwrap(transferID) as CVarArg)
        XCTAssertEqual(try context.count(for: legs), 0)
    }

    @MainActor
    func testRefusesToCommitPhoneDraftOrRecreateDeletedEntryOnCheck() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let entry = WatchEntry(id: UUID(), kind: .expense, amount: amount("12"), currency: controller.mainCurrency,
                               categoryID: nil, account: "main", toAccount: nil)
        let draft = controller.insertTransaction(note: "Unfinished", category: nil, income: false, amount: 7, date: Date())
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .unavailable)
        XCTAssertEqual(controller.watchReply(to: .refresh), .unavailable)
        XCTAssertTrue(draft.isInserted)
        XCTAssertEqual(draft.note, "Unfinished")
        context.delete(draft)
        try context.save()

        let lookup: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        lookup.predicate = NSPredicate(format: "id == %@", entry.id as CVarArg)
        defer {
            for row in (try? context.fetch(lookup)) ?? [] { context.delete(row) }
            controller.save()
        }
        let write = WatchRequest.save(entry)
        guard case .saved = controller.watchReply(to: write) else { return XCTFail("Expected an expense") }
        XCTAssertEqual(controller.watchReply(to: write.afterLostReply), .present)
        context.delete(try XCTUnwrap(context.fetch(lookup).first))
        try context.save()
        XCTAssertEqual(controller.watchReply(to: write.afterLostReply), .absent)
        XCTAssertEqual(try context.count(for: lookup), 0)
    }

    @MainActor
    func testDebtPaymentCommitsOnceAndSurvivesPhoneBackupRestore() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let loan = controller.addDebt(named: "Watch loan", symbol: "car", owed: 1000, yearlyRate: 12, payment: 100)
        let transferID = UUID()
        let entry = WatchEntry(id: UUID(), kind: .transfer, amount: amount("100"), currency: controller.mainCurrency,
                               categoryID: nil, account: MainAccount.key, toAccount: loan.key, transferID: transferID)
        let rows: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        rows.predicate = NSPredicate(format: "transferID == %@ OR splitID == %@", transferID as CVarArg, transferID as CVarArg)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            for row in (try? context.fetch(rows)) ?? [] { context.delete(row) }
            context.delete(loan)
            controller.save()
            try? FileManager.default.removeItem(at: directory)
        }

        let commits = LockedValue<[[UUID]]>([])
        let token = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextDidSave, object: context, queue: nil) { note in
            let inserted = note.userInfo?[NSInsertedObjectsKey] as? Set<NSManagedObject> ?? []
            let ids = inserted.compactMap { ($0 as? dime.Transaction)?.id }
            commits.set(commits.get() + [ids])
        }
        let reply = controller.watchReply(to: .save(entry))
        NotificationCenter.default.removeObserver(token)
        guard case .saved(let receipt) = reply else { return XCTFail("Expected a payment") }
        XCTAssertEqual(commits.get().count, 1)
        XCTAssertEqual(commits.get().first?.count, 3)
        XCTAssertTrue(commits.get().first?.contains(entry.id) == true)
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .present)
        let original = try context.fetch(rows)
        XCTAssertEqual(original.count, 3)
        let charge = try XCTUnwrap(original.first { $0.splitID == transferID })
        XCTAssertEqual(charge.amount, 10, accuracy: 0.001)

        // Read from an independent context, then exercise the real backup and restore code.
        let reader = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        reader.persistentStoreCoordinator = controller.container.persistentStoreCoordinator
        let backups = BackupStore(directory: directory)
        let backup = try backups.write(from: reader)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: controller.container.managedObjectModel)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        let target = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        target.persistentStoreCoordinator = coordinator
        _ = try backups.restore(backup, into: target)
        try target.save()
        let restored = try target.fetch(rows)
        XCTAssertEqual(Set(restored.compactMap(\.id)), Set(original.compactMap(\.id)))
        XCTAssertEqual(restored.first(where: { $0.income })?.account?.key, loan.key)
        XCTAssertEqual(restored.first(where: { $0.splitID == transferID })?.amount, 10)
        XCTAssertEqual(try backups.restore(backup, into: target).transactions, 0)

        charge.note = "Corrected interest"
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .changed)
        XCTAssertEqual(try context.count(for: rows), 3)
        context.delete(try XCTUnwrap(original.first { $0.id == entry.id }))
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .changed)
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .changed)
        XCTAssertEqual(try context.count(for: rows), 2)
    }

    @MainActor
    func testFailedCommitRollsBackTheWholeTransferAndFailedUndoKeepsBothLegs() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let card = Account(context: context)
        card.id = UUID()
        try context.save()
        let transferID = UUID()
        let entry = WatchEntry(id: UUID(), kind: .transfer, amount: amount("20"), currency: controller.mainCurrency,
                               categoryID: nil, account: MainAccount.key, toAccount: card.key, transferID: transferID)
        let rows: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        rows.predicate = NSPredicate(format: "transferID == %@", transferID as CVarArg)
        defer {
            for row in (try? context.fetch(rows)) ?? [] { context.delete(row) }
            context.delete(card)
            controller.save()
        }
        XCTAssertEqual(controller.watchReply(to: .save(entry), commit: { _ in false }), .failed)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try context.count(for: rows), 0)
        guard case .saved(let receipt) = controller.watchReply(to: .save(entry)) else { return XCTFail("Expected a transfer") }
        XCTAssertEqual(controller.watchReply(to: .undo(receipt), commit: { _ in false }), .failed)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try context.count(for: rows), 2)
        XCTAssertEqual(controller.watchReply(to: .undo(receipt)), .undone)
        XCTAssertEqual(try context.count(for: rows), 0)
    }
    #endif
}
