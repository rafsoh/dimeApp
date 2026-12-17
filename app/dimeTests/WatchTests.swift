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
                                  categoryID: nil, account: "main", toAccount: UUID().uuidString)
        for request in [WatchRequest.refresh, .save(expense), .undo(expense), .save(transfer)] {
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
        let data = try JSONEncoder().encode(WatchReply.summary(summary))
        XCTAssertEqual(try JSONDecoder().decode(WatchReply.self, from: data), .summary(summary))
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
        guard case .saved(let deadline) = first else { return XCTFail("Expected a saved expense") }
        XCTAssertGreaterThan(deadline, Date())
        XCTAssertEqual(controller.watchReply(to: .save(entry)), first)
        XCTAssertEqual(try context.count(for: lookup), 1)
        let saved = try XCTUnwrap(context.fetch(lookup).first)
        XCTAssertFalse(saved.income)
        XCTAssertEqual(saved.amount, 42)
        XCTAssertNil(saved.account)
        saved.note = "Edited on phone"
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(entry)), .changed)
        saved.note = ""
        try context.save()
        XCTAssertEqual(controller.watchReply(to: .undo(entry)), .undone)
        XCTAssertEqual(controller.watchReply(to: .undo(entry)), .undone)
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

        guard case .saved = controller.watchReply(to: .save(entry)) else { return XCTFail("Expected a saved income") }
        let saved = try XCTUnwrap(context.fetch(lookup).first)
        XCTAssertTrue(saved.income)
        XCTAssertFalse(saved.isTransfer)
        XCTAssertEqual(saved.account, card)
        XCTAssertEqual(saved.amount, 12.5)
        XCTAssertEqual(controller.watchReply(to: .undo(entry)), .undone)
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
                               categoryID: nil, account: MainAccount.key, toAccount: savings.key)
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
                                     categoryID: nil, account: savings.key, toAccount: savings.key)
        XCTAssertEqual(controller.watchReply(to: .save(sameAccount)), .changed)

        let first = controller.watchReply(to: .save(entry))
        guard case .saved = first else { return XCTFail("Expected a saved transfer") }
        XCTAssertEqual(controller.watchReply(to: .save(entry)), first)
        let outgoing = try XCTUnwrap(context.fetch(lookup).first)
        transferID = outgoing.transferID
        XCTAssertFalse(outgoing.income)
        XCTAssertNil(outgoing.account)
        let incoming = try XCTUnwrap(outgoing.transferCounterpart)
        XCTAssertTrue(incoming.income)
        XCTAssertEqual(incoming.account, savings)
        XCTAssertEqual(incoming.amount, 30)

        guard case .summary(let summary) = controller.watchReply(to: .refresh) else { return XCTFail("Expected a summary") }
        XCTAssertEqual(summary.recent.filter { $0.id == entry.id }.count, 1)
        XCTAssertTrue(summary.recent.first { $0.id == entry.id }?.transfer == true)
        XCTAssertFalse(summary.recent.contains { $0.id == incoming.id })

        XCTAssertEqual(controller.watchReply(to: .undo(entry)), .undone)
        let legs: NSFetchRequest<dime.Transaction> = dime.Transaction.fetchRequest()
        legs.predicate = NSPredicate(format: "transferID == %@", try XCTUnwrap(transferID) as CVarArg)
        XCTAssertEqual(try context.count(for: legs), 0)
    }
    #endif
}
