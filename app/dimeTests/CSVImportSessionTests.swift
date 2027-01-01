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

    private func session(_ text: String? = nil) throws -> CSVImportSession {
        var session = CSVImportSession()
        session.load(try XCTUnwrap(CSVTable.parse(text ?? file)), from: data)
        session.findDuplicates(in: data, mainCurrency: "USD")
        return session
    }

    func testAnImportThatCouldNotBeSavedLeavesNothingBehind() throws {
        // One account already there, so the rows also link to something that stays.
        let card = data.addAccount(named: "Session card")
        card.currencyCode = "USD"
        try context.save()
        let start = try everything()

        XCTAssertNil(try session().run(in: data, colours: ["#279AF4", "#EC7A58"], save: { _ in false }))
        XCTAssertEqual(try everything(), start)
        XCTAssertEqual((card.transactions as? Set<Transaction>)?.count ?? 0, 0)
        XCTAssertFalse(context.hasChanges)

        // Trying again then adds each row once.
        XCTAssertEqual(try session().run(in: data, colours: ["#279AF4", "#EC7A58"]), 4)
        XCTAssertEqual((card.transactions as? Set<Transaction>)?.count, 3)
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

    func testAccountsAreLinkedOnlyWhenARowNamesOne() throws {
        XCTAssertTrue(try session().linksAccounts)
        let header = "Date,Note,Amount,Category,Type,Currency,Account\n"
        let blank = header + "2025-03-01,Session bakery,4.50,Session food,Expense,USD,\n"
        var unnamed = try session(blank + "2025-03-02,Session cafe,3.00,Session food,Expense,USD, ")
        XCTAssertEqual(unnamed.parsed.rows.count, 2)
        XCTAssertFalse(unnamed.linksAccounts)
        XCTAssertTrue(try session(blank + "2025-03-02,Session cafe,3.00,Session food,Expense,USD,Session card").linksAccounts)

        unnamed.load(try XCTUnwrap(CSVTable.parse(file)), from: data)
        XCTAssertTrue(unnamed.linksAccounts)
        unnamed.load(try XCTUnwrap(CSVTable.parse(blank)), from: data)
        XCTAssertFalse(unnamed.linksAccounts)
    }

    func testImportingAgainAddsNothing() throws {
        _ = try session().run(in: data, colours: ["#279AF4"])
        let after = try everything()

        let again = try session()
        XCTAssertEqual(again.rowsToImport.count, 0)
        XCTAssertEqual(again.run(in: data, colours: ["#279AF4"]), 0)
        XCTAssertEqual(try everything(), after)
    }

    func testEntriesWithoutANoteAreFoundAgain() throws {
        let text = """
        Date,Note,Amount,Category,Type,Currency,Account
        2025-03-01,,4.50,Session food,Expense,USD,Session card
        2025-03-02,,8.00,,Expense,USD,Session card
        """
        XCTAssertEqual(try session(text).run(in: data, colours: ["#279AF4"]), 2)
        XCTAssertEqual(try session(text).rowsToImport.count, 0)
    }

    // Older versions saved the category's name as the note.
    func testEntriesNotedWithTheirCategoryAreFoundAgain() throws {
        let text = """
        Date,Note,Amount,Category,Type,Currency
        2025-03-01,,4.51,Session food,Expense,USD
        """
        let day = try XCTUnwrap(try session(text).parsed.rows.first?.date)
        _ = data.insertTransaction(note: "Session food", category: nil, income: false, amount: 4.51, currencyCode: "USD", date: day)
        try context.save()
        XCTAssertEqual(try session(text).rowsToImport.count, 0)
    }

    // The Mac's own export, with the kinds of entry that have no category.
    func testDimesOwnExportAddsNothing() throws {
        _ = try session().run(in: data, colours: ["#279AF4", "#EC7A58"])
        let card = try XCTUnwrap(data.accounts().first { $0.wrappedName == "Session card" })
        let day = try XCTUnwrap(try session().parsed.rows.first?.date)
        _ = data.insertTransaction(note: "", category: nil, income: false, amount: 3.21, currencyCode: "USD", account: card, date: day)
        let adjustment = data.insertTransaction(note: "", category: nil, income: true, amount: 7.77, currencyCode: "USD", account: card, date: day)
        adjustment.transferID = adjustment.id
        try context.save()
        let after = try everything()
        let added = try after.subtracting(before).compactMap { try context.existingObject(with: $0) as? Transaction }
        XCTAssertEqual(added.count, 6)

        let again = try session(ExportCSV.text(for: added))
        XCTAssertEqual(again.parsed.rows.count, 6)
        XCTAssertEqual(again.rowsToImport.count, 0)
        XCTAssertFalse(again.parsed.categoryKeys.contains { $0.key.name == Uncategorised.name })
    }

    // Rows without a currency are saved in their account's, so that's what they're compared in.
    func testFilesWithoutACurrencyAreFoundAgainInAnotherCurrencysAccount() throws {
        let account = data.addAccount(named: "Session yen")
        account.currencyCode = "JPY"
        try context.save()
        let text = """
        Date,Note,Amount,Type,Account
        2025-03-01,Session ramen,900,Expense,Session yen
        """
        XCTAssertEqual(try session(text).run(in: data, colours: ["#279AF4"]), 1)
        XCTAssertEqual((account.transactions as? Set<Transaction>)?.first?.currencyCode, "JPY")
        XCTAssertEqual(try session(text).rowsToImport.count, 0)
    }

    func testAFileWithoutACurrencyIsFoundAfterItsAccountIsDeleted() throws {
        let account = data.addAccount(named: "Session yen")
        account.currencyCode = "JPY"
        try context.save()
        let text = """
        Date,Note,Amount,Type,Account
        2025-03-01,Session ramen,900,Expense,Session yen
        """
        XCTAssertEqual(try session(text).run(in: data, colours: ["#279AF4"]), 1)
        data.deleteAccount(account, fate: .move(to: .main))
        XCTAssertEqual(try session(text).possibleDuplicateRows, [0])
    }

    // It may be a second purchase, or the first one moved, so it's shown apart with a switch of its own.
    func testTheSamePurchaseFromAnotherAccountIsAPossibleDuplicate() throws {
        _ = data.addAccount(named: "Session other card")
        _ = try session().run(in: data, colours: ["#279AF4"])
        let text = """
        Date,Note,Amount,Category,Type,Currency,Account
        2025-03-01,Session bakery,4.50,Session food,Expense,USD,Session other card
        """
        var result = try session(text)
        XCTAssertEqual(result.duplicateRows, [])
        XCTAssertEqual(result.possibleDuplicateRows, [0])
        XCTAssertEqual(result.rowsToImport.count, 0)
        result.skipPossibleDuplicates = false
        XCTAssertEqual(result.rowsToImport.count, 1)
    }

    func testAnOldFileIsStillFoundAfterItsAccountIsRenamedOrDeleted() throws {
        _ = try session().run(in: data, colours: ["#279AF4"])
        let card = try XCTUnwrap(data.accounts().first { $0.wrappedName == "Session card" })
        data.renameAccount(.account(card), to: "Session renamed")
        XCTAssertEqual(try session().rowsToImport.count, 0)
        XCTAssertEqual(try session().possibleDuplicateRows.count, 4, "The transfer's other half stays with it")

        data.deleteAccount(card, fate: .move(to: .main))
        let result = try session()
        XCTAssertEqual(result.rowsToImport.count, 0)
    }

    // One in the right account is matched before one elsewhere.
    func testAMatchInTheSameAccountComesFirst() throws {
        let card = data.addAccount(named: "Session card")
        let day = try XCTUnwrap(try session().parsed.rows.first?.date)
        for account in [card, nil] {
            _ = data.insertTransaction(note: "Session bakery", category: nil, income: false, amount: 4.5, currencyCode: "USD", account: account, date: day)
        }
        try context.save()
        let result = try session()
        XCTAssertEqual(result.duplicateRows, [0])
        XCTAssertEqual(result.possibleDuplicateRows, [])
    }

    func testATransferOnceImportedAsAnExpenseAndAnIncomeIsFound() throws {
        let card = data.addAccount(named: "Session card")
        let jar = data.addAccount(named: "Session jar")
        let day = try XCTUnwrap(try session().parsed.rows.last?.date)
        _ = data.insertTransaction(note: "", category: nil, income: false, amount: 30, currencyCode: "USD", account: card, date: day)
        _ = data.insertTransaction(note: "", category: nil, income: true, amount: 30, currencyCode: "USD", account: jar, date: day)
        try context.save()
        XCTAssertEqual(try session().duplicateRows, [2, 3])
    }

    // One half looks like an entry that's here. Skipping it alone would add the other as income.
    func testATransferIsNeverHalfSkipped() throws {
        let card = data.addAccount(named: "Session card")
        let day = try XCTUnwrap(try session().parsed.rows.last?.date)
        _ = data.insertTransaction(note: "", category: nil, income: false, amount: 30, currencyCode: "USD", account: card, date: day)
        try context.save()

        let result = try session()
        XCTAssertEqual(result.duplicateRows, [])
        XCTAssertEqual(result.possibleDuplicateRows, [])
        XCTAssertEqual(ImportedRow.transferPairs(in: result.rowsToImport).count, 1)
    }

    func testEntriesThatArriveBeforeImportingAreFound() throws {
        var waiting = try session()
        XCTAssertEqual(waiting.duplicateRows, [])
        _ = try session().run(in: data, colours: ["#279AF4"])

        XCTAssertTrue(waiting.findDuplicates(in: data, mainCurrency: "USD"))
        XCTAssertEqual(waiting.rowsToImport.count, 0)
        XCTAssertFalse(waiting.findDuplicates(in: data, mainCurrency: "USD"))
    }

    // MARK: Reading

    func testTwoDigitYearsAreThisCentury() throws {
        for sample in ["13/01/24", "13.01.24", "13-01-24"] {
            let formats = ImportParsing.dateFormats(fitting: [sample])
            XCTAssertFalse(formats.isEmpty, sample)
            for format in formats {
                let date = try XCTUnwrap(ImportParsing.date(sample, format: format))
                XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: date), 2024, "\(sample) as \(format)")
            }
        }
        XCTAssertNil(ImportParsing.date("13/01/24", format: "dd/MM/yyyy"))
    }

    func testAColumnsDecimalsAreReadOneWay() {
        XCTAssertEqual(ImportParsing.decimalSeparator(in: ["1.234", "12,50"]), ",")
        XCTAssertEqual(ImportParsing.decimalSeparator(in: ["1,234", "12.50"]), ".")
        XCTAssertNil(ImportParsing.decimalSeparator(in: ["1.234", "20"]))
        XCTAssertEqual(ImportParsing.amount("1.234", decimal: ","), 1_234)
        XCTAssertEqual(ImportParsing.amount("1,234", decimal: ","), 1.234)
        // With nothing to go by, as before.
        XCTAssertEqual(ImportParsing.amount("1.234"), 1.234)
        XCTAssertEqual(ImportParsing.amount("1,234"), 1_234)
        XCTAssertEqual(ImportParsing.amount("1.234,50"), 1_234.5)
        XCTAssertEqual(ImportParsing.amount("1'000"), 1_000)
        XCTAssertEqual(ImportParsing.amount(".50"), 0.5)
    }

    func testAmountsThatNameTheirCurrencyKeepIt() {
        XCTAssertEqual(ImportParsing.currency(inAmount: "€9"), "EUR")
        XCTAssertEqual(ImportParsing.currency(inAmount: "-12.50 pln"), "PLN")
        XCTAssertNil(ImportParsing.currency(inAmount: "$9"))
        XCTAssertNil(ImportParsing.currency(inAmount: "9"))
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

    func testAFileNamedAfterADateWithSlashesCanBeWritten() throws {
        let folder = FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent(ExportCSV.fileName("Dime 21/09 – 11/10 \(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: url) }
        try "Date,Note".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(ExportCSV.fileName("Dime 21/09"), "Dime 21-09.csv")
        XCTAssertEqual(ExportCSV.fileName("Dime Dec 2026"), "Dime Dec 2026.csv")
    }
}
