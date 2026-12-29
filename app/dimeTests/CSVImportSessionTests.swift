//
//  CSVImportSessionTests.swift
//  dimeTests
//
//  An import adds what the file says once, and changes nothing that was there before.
//

import CoreData
@testable import dime
import XCTest

final class CSVImportSessionTests: XCTestCase {
    private let data = DataController.shared
    private var context: NSManagedObjectContext { data.container.viewContext }
    private var before: Set<NSManagedObjectID> = []

    override func setUpWithError() throws {
        try context.save()
        before = try everything()
    }

    override func tearDownWithError() throws {
        for id in try everything().subtracting(before) {
            context.delete(context.object(with: id))
        }
        try context.save()
    }

    private func everything() throws -> Set<NSManagedObjectID> {
        let transactions: [Transaction] = try context.fetch(Transaction.fetchRequest())
        let categories: [dime.Category] = try context.fetch(dime.Category.fetchRequest())
        let accounts: [Account] = try context.fetch(Account.fetchRequest())
        return Set(transactions.map(\.objectID) + categories.map(\.objectID) + accounts.map(\.objectID))
    }

    private let file = """
    Date,Note,Amount,Category,Type,Currency,Account
    2025-03-01,Session bakery,4.50,Session food,Expense,USD,Session card
    2025-03-02,Session pay,900.00,Session salary,Income,USD,Session card
    2025-03-03,,30.00,,Transfer Out,USD,Session card
    2025-03-03,,30.00,,Transfer In,USD,Session jar
    """

    private func session() throws -> CSVImportSession {
        var session = CSVImportSession()
        session.load(try XCTUnwrap(CSVTable.parse(file)), from: data)
        session.findDuplicates(in: data, mainCurrency: "USD")
        return session
    }

    func testAddsRowsCategoriesAccountsAndTransfers() throws {
        XCTAssertEqual(try session().run(in: data, colours: ["#279AF4", "#EC7A58"]), 4)

        let accounts = data.accounts()
        let card = try XCTUnwrap(accounts.first { $0.wrappedName == "Session card" })
        let jar = try XCTUnwrap(accounts.first { $0.wrappedName == "Session jar" })
        let inCard = (card.transactions as? Set<Transaction>) ?? []
        XCTAssertEqual(inCard.count, 3)
        XCTAssertEqual(inCard.first { $0.wrappedNote == "Session bakery" }?.category?.wrappedName, "Session food")
        XCTAssertEqual(inCard.first { $0.wrappedNote == "Session pay" }?.income, true)
        let out = try XCTUnwrap(inCard.first(where: \.isTransfer))
        XCTAssertEqual(out.transferCounterpart?.account, jar)
    }

    func testImportingAgainAddsNothing() throws {
        _ = try session().run(in: data, colours: ["#279AF4"])
        let after = try everything()

        let again = try session()
        XCTAssertEqual(again.rowsToImport.count, 0)
        XCTAssertEqual(again.run(in: data, colours: ["#279AF4"]), 0)
        XCTAssertEqual(try everything(), after)
    }

    func testExistingTransactionsAndBalancesStay() throws {
        let account = data.addAccount(named: "Session bystander")
        let existing = data.insertTransaction(note: "Session existing", category: nil, income: false, amount: 12, currencyCode: "USD", account: account, date: Date.now.addingTimeInterval(-60))
        try context.save()
        let balance = account.balance(using: data.currencyConverter).value

        _ = try session().run(in: data, colours: ["#279AF4"])

        XCTAssertEqual(existing.amount, 12)
        XCTAssertEqual(existing.account, account)
        XCTAssertEqual(account.balance(using: data.currencyConverter).value, balance, accuracy: 0.001)
    }
}
