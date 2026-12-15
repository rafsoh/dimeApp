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
        let expense = WatchExpense(id: UUID(), amount: amount("4.50"), currency: "USD", categoryID: UUID())
        for request in [WatchRequest.refresh, .save(expense), .undo(expense)] {
            let encoded = try JSONEncoder().encode(request)
            XCTAssertEqual(try JSONDecoder().decode(WatchRequest.self, from: encoded), request)
        }
    }

    func testSummaryRoundTrip() throws {
        let id = UUID()
        let summary = WatchSummary(currency: "USD", digits: 2, spent: 24, count: 3,
                                   segments: [.init(hex: "#279AF4", amount: 24)],
                                   budget: .init(period: 2, remaining: 146, spentShare: 0.51),
                                   categories: [.init(id: id, name: "Food", emoji: "🍔")],
                                   suggestedID: id, approximate: false, missingRates: false)
        let data = try JSONEncoder().encode(WatchReply.summary(summary))
        XCTAssertEqual(try JSONDecoder().decode(WatchReply.self, from: data), .summary(summary))
    }

    #if canImport(CoreData)
    @MainActor
    func testRetryAndUndoAffectOnlyOneExpense() async throws {
        let controller = DataController.shared
        await controller.waitForStoreOpen()
        let context = controller.container.viewContext
        let entry = WatchExpense(id: UUID(), amount: amount("42"), currency: controller.mainCurrency, categoryID: nil)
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
        let entry = WatchExpense(id: UUID(), amount: amount("42"), currency: controller.mainCurrency, categoryID: UUID())
        XCTAssertEqual(controller.watchReply(to: .save(entry)), .changed)
    }
    #endif
}
