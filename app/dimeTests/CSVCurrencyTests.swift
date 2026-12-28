//
//  CSVCurrencyTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class CSVCurrencyTests: XCTestCase {
    private let dateFormat = "yyyy-MM-dd HH:mm:ss Z"

    private func build(_ text: String) throws -> (mapping: ColumnMapping, result: ImportParseResult) {
        let table = try XCTUnwrap(CSVTable.parse(text))
        let mapping = ColumnMapping.detect(in: table)
        return (mapping, ImportParseResult.build(table: table, mapping: mapping, dateFormat: dateFormat))
    }

    func testExportKeepsEarlierColumnsAndEachCurrencysDigits() {
        XCTAssertTrue(CSVExport.header.hasPrefix("Date,Note,Amount,Category,Type,"))
        XCTAssertEqual(CSVExport.header, "Date,Note,Amount,Category,Type,Currency,Account\n")
        XCTAssertEqual(CSVExport.amount(12.5, currencyCode: "USD"), "12.50")
        XCTAssertEqual(CSVExport.amount(1.25, currencyCode: "KWD"), "1.250")
        XCTAssertEqual(CSVExport.amount(1_200, currencyCode: "JPY"), "1200.00")
    }

    func testExportedFileImportsWithItsCurrencies() throws {
        let text = CSVExport.header + """
        2025-03-01 12:00:00 +0000,Lunch,12.50,Food,Expense,USD
        2025-03-02 09:30:00 +0000,Ramen,1200.00,Food,Expense,JPY
        2025-03-03 18:00:00 +0000,Salary,4000.00,Salary,Income,usd

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.currency], 5)
        XCTAssertEqual(mapping[.category], 3)
        XCTAssertEqual(mapping[.type], 4)
        XCTAssertEqual(result.rows.map(\.currencyCode), ["USD", "JPY", "USD"])
        XCTAssertEqual(result.rows.map(\.amount), [12.5, 1_200, 4_000])
        XCTAssertEqual(result.skippedCount, 0)
    }

    func testFilesWithoutACurrencyColumnUseTheMainCurrency() throws {
        let text = """
        Date,Note,Amount,Category,Type
        2025-03-01 12:00:00 +0000,Lunch,12.50,Food,Expense
        2025-03-02 09:30:00 +0000,Taxi,8.00,Transport,Expense

        """
        let (mapping, result) = try build(text)

        XCTAssertNil(mapping[.currency])
        XCTAssertEqual(result.rows.count, 2)
        XCTAssertTrue(result.rows.allSatisfy { $0.currencyCode == nil })
    }

    func testUnknownCurrenciesAreSkippedAndEmptyOnesUseTheMainCurrency() throws {
        let text = """
        Date,Note,Amount,Category,Currency
        2025-03-01 12:00:00 +0000,Lunch,12.50,Food,EUR
        2025-03-02 09:30:00 +0000,Taxi,8.00,Transport,
        2025-03-03 09:30:00 +0000,Book,20.00,Shopping,EUR

        """
        let table = try XCTUnwrap(CSVTable.parse(text))
        var mapping = ColumnMapping.detect(in: table)
        XCTAssertEqual(mapping[.currency], 4)

        let rows = table.rows.enumerated().map { index, row in index == 2 ? Array(row.dropLast()) + ["Bitcoin"] : row }
        let edited = CSVTable(headers: table.headers, hasHeaderRow: true, rows: rows)
        mapping[.currency] = 4
        let result = ImportParseResult.build(table: edited, mapping: mapping, dateFormat: dateFormat)

        XCTAssertEqual(result.rows.map(\.currencyCode), ["EUR", nil])
        XCTAssertEqual(result.skipped[.currency], 1)
    }

    func testCurrencyColumnIsNotTakenForACategory() throws {
        let text = """
        2025-03-01 12:00:00 +0000,Lunch at the market,12.50,EUR,Food
        2025-03-02 09:30:00 +0000,Taxi home,8.00,EUR,Transport
        2025-03-03 09:30:00 +0000,Ramen,1200,JPY,Food

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.currency], 3)
        XCTAssertEqual(mapping[.category], 4)
        XCTAssertEqual(result.rows.map(\.categoryName), ["Food", "Transport", "Food"])
    }

    func testImportedRowsConvertLikeTransactions() {
        let row = ImportedRow(date: Date(timeIntervalSinceReferenceDate: 0), amount: 10, note: "", categoryName: "Food", income: nil, currencyCode: "EUR")
        let entry = row.money(income: false)

        XCTAssertEqual(entry.currencyCode, "EUR")
        XCTAssertEqual(CurrencyConverter(mainCurrency: "USD").total(of: [entry]).report.excludedCount, 1)
    }

    func testRowsWithoutACategoryAreImportedWithoutOne() throws {
        let text = """
        Date,Note,Amount,Category,Type
        2025-03-01 12:00:00 +0000,Lunch,12.50,Food,Expense
        2025-03-02 09:30:00 +0000,Cash,20.00,,Expense

        """
        let (_, result) = try build(text)

        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(result.rows.map(\.categoryName), ["Food", ""])
    }

    func testFilesWithoutACategoryColumnImport() throws {
        let text = """
        Date,Amount
        2025-03-01 12:00:00 +0000,12.50
        2025-03-02 09:30:00 +0000,20.00

        """
        let (mapping, result) = try build(text)

        XCTAssertNil(mapping[.category])
        XCTAssertFalse(ImportField.category.isRequired)
        XCTAssertEqual(result.rows.count, 2)
        XCTAssertEqual(result.rows.map(\.categoryName), ["", ""])
    }

    func testAmountsPastTheNumberPadsLimitAreSkipped() throws {
        let text = """
        Date,Note,Amount,Category,Type
        2025-03-01 12:00:00 +0000,Lunch,12.50,Food,Expense
        2025-03-02 09:30:00 +0000,IBAN,DE89370400440532013000,Transfer,Expense
        2025-03-03 09:30:00 +0000,Card,4111111111111111111111,Shopping,Expense

        """
        let (_, result) = try build(text)

        XCTAssertEqual(result.rows.map(\.amount), [12.5])
        XCTAssertEqual(result.skipped[.tooLarge], 2)
    }

    // MARK: - Primary currency columns

    private struct Rates: ExchangeRateProviding {
        var unitsPerDollar: [String: Double]
        /// Rates that only hold from a date on, as when a currency's rate changes.
        var from: Date?
        var laterUnitsPerDollar: [String: Double] = [:]

        func unitsPerDollar(of currencyCode: String, on date: Date) -> Double? {
            if let from, date >= from, let later = laterUnitsPerDollar[currencyCode] {
                return later
            }
            return unitsPerDollar[currencyCode]
        }
    }

    private var context: NSManagedObjectContext {
        DataController.shared.container.viewContext
    }

    private func transaction(_ amount: Double, _ currencyCode: String?, note: String = "", income: Bool = false, secondsAgo: Double = 0, transferID: UUID? = nil) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.note = note
        transaction.amount = amount
        transaction.currencyCode = currencyCode
        transaction.income = income
        transaction.transferID = transferID
        transaction.date = Date(timeIntervalSince1970: 1_800_000_000 - secondsAgo)
        return transaction
    }

    private func lines(_ csv: String) -> [String] {
        csv.split(separator: "\n").map(String.init)
    }

    func testPrimaryCurrencyExportsKeepTheirSevenColumns() {
        let rows = [transaction(12.5, "USD"), transaction(4, nil, secondsAgo: 60)]
        defer { rows.forEach(context.delete) }
        let converter = CurrencyConverter(mainCurrency: "USD", rates: Rates(unitsPerDollar: ["EUR": 0.9]))

        let csv = ExportCSV.text(for: rows, converter: converter)

        XCTAssertTrue(csv.hasPrefix(CSVExport.header))
        XCTAssertTrue(lines(csv).allSatisfy { $0.split(separator: ",", omittingEmptySubsequences: false).count == 7 })
        XCTAssertEqual(ExportCSV.conversion(for: rows, converter: converter), ExportCSV.Conversion(primaryCurrency: "USD"))
    }

    func testOtherCurrenciesAddAmountsInThePrimaryCurrency() {
        let transferID = UUID()
        let rows = [
            transaction(18.5, "USD", note: "Coffee"),
            transaction(42, "EUR", note: "Bistro", secondsAgo: 10),
            transaction(1_200, "JPY", note: "Ramen", secondsAgo: 20),
            transaction(200, "EUR", note: "Move", secondsAgo: 30, transferID: transferID),
            transaction(200, "EUR", note: "Move", income: true, secondsAgo: 30, transferID: transferID),
            transaction(1.5, "USD", note: "Gum", secondsAgo: 40),
            transaction(10_000, "MRU", note: "Market", secondsAgo: 50)
        ]
        defer { rows.forEach(context.delete) }
        let rates = Rates(unitsPerDollar: ["EUR": 0.8, "JPY": 160, "KWD": 0.3])
        let converter = CurrencyConverter(mainCurrency: "USD", rates: rates)

        let output = lines(ExportCSV.text(for: rows, converter: converter))

        XCTAssertEqual(output.first, CSVExport.convertedHeader.trimmingCharacters(in: .newlines))
        XCTAssertTrue(output[1].hasSuffix(",Coffee,18.50,,Expense,USD,\(MainAccount.name),18.50,USD"), output[1])
        XCTAssertTrue(output[2].hasSuffix(",Bistro,42.00,,Expense,EUR,\(MainAccount.name),52.50,USD"), output[2])
        XCTAssertTrue(output[3].hasSuffix(",Ramen,1200.00,,Expense,JPY,\(MainAccount.name),7.50,USD"), output[3])
        // Both legs of a transfer convert to the same amount, so they cancel out.
        XCTAssertTrue(output[4].hasSuffix(",Move,200.00,,Transfer Out,EUR,\(MainAccount.name),250.00,USD") || output[4].hasSuffix(",Move,200.00,,Transfer In,EUR,\(MainAccount.name),250.00,USD"), output[4])
        XCTAssertEqual(output[4].split(separator: ",").suffix(2), output[5].split(separator: ",").suffix(2))
        XCTAssertTrue(output[6].hasSuffix(",Gum,1.50,,Expense,USD,\(MainAccount.name),1.50,USD"), output[6])
        // Without a rate the amount is left blank, never copied over or zeroed.
        XCTAssertTrue(output[7].hasSuffix(",Market,10000.00,,Expense,MRU,\(MainAccount.name),,USD"), output[7])

        let conversion = ExportCSV.conversion(for: rows, converter: converter)
        XCTAssertTrue(conversion.includesPrimaryAmounts)
        XCTAssertEqual(conversion.missingRateCount, 1)
        XCTAssertEqual(conversion.primaryCurrency, "USD")

        // A three-decimal primary currency keeps three decimals.
        let kwd = lines(ExportCSV.text(for: [rows[1]], converter: CurrencyConverter(mainCurrency: "KWD", rates: rates)))
        XCTAssertTrue(kwd[1].hasSuffix(",15.750,KWD"), kwd[1])
    }

    func testEachRowConvertsAtItsOwnDatesRate() {
        let older = transaction(10, "EUR", note: "Older", secondsAgo: 86_400 * 30)
        let newer = transaction(10, "EUR", note: "Newer")
        defer { [older, newer].forEach(context.delete) }
        let rates = Rates(unitsPerDollar: ["EUR": 0.5], from: Date(timeIntervalSince1970: 1_800_000_000 - 86_400), laterUnitsPerDollar: ["EUR": 0.8])

        let output = lines(ExportCSV.text(for: [older, newer], converter: CurrencyConverter(mainCurrency: "USD", rates: rates)))

        XCTAssertTrue(output[1].hasSuffix(",12.50,USD"), output[1])
        XCTAssertTrue(output[2].hasSuffix(",20.00,USD"), output[2])
    }

    func testLargeConvertedAmountsStayFixedPoint() {
        let large = transaction(99_999_999.99, "EUR")
        defer { context.delete(large) }

        let output = lines(ExportCSV.text(for: [large], converter: CurrencyConverter(mainCurrency: "JPY", rates: Rates(unitsPerDollar: ["EUR": 0.9, "JPY": 150]))))

        let primary = String(output[1].split(separator: ",").suffix(2).first ?? "")
        XCTAssertFalse(primary.contains("e") || primary.contains(","), primary)
        XCTAssertTrue(primary.hasPrefix("1666666666"), primary)
    }

    func testImportIgnoresThePrimaryCurrencyColumns() throws {
        let text = CSVExport.convertedHeader + """
        2025-03-01 12:00:00 +0000,Bistro,42.00,Food,Expense,EUR,Main,52.50,USD
        2025-03-02 09:30:00 +0000,Ramen,1200.00,Food,Expense,JPY,Main,7.50,USD
        2025-03-03 18:00:00 +0000,Market,10000.00,Shopping,Expense,MRU,Main,,USD

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.amount], 2)
        XCTAssertEqual(mapping[.currency], 5)
        XCTAssertEqual(mapping[.account], 6)
        XCTAssertFalse(mapping.columns.values.contains(7))
        XCTAssertFalse(mapping.columns.values.contains(8))
        XCTAssertEqual(result.rows.map(\.amount), [42, 1_200, 10_000])
        XCTAssertEqual(result.rows.map(\.currencyCode), ["EUR", "JPY", "MRU"])
    }

    func testImportIgnoresThePrimaryCurrencyColumnsWhenMovedFirst() throws {
        let text = """
        Primary Currency,Primary Amount,Date,Note,Amount,Category,Type,Currency
        USD,52.50,2025-03-01 12:00:00 +0000,Bistro,42.00,Food,Expense,EUR
        USD,7.50,2025-03-02 09:30:00 +0000,Ramen,1200.00,Food,Expense,JPY

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.amount], 4)
        XCTAssertEqual(mapping[.currency], 7)
        XCTAssertEqual(result.rows.map(\.amount), [42, 1_200])
        XCTAssertEqual(result.rows.map(\.currencyCode), ["EUR", "JPY"])
    }

    func testAConvertedExportImportsAsItWasExported() throws {
        let transferID = UUID()
        let rows = [
            transaction(42, "EUR", note: "Bistro"),
            transaction(200, "EUR", note: "Move", secondsAgo: 30, transferID: transferID),
            transaction(200, "EUR", note: "Move", income: true, secondsAgo: 30, transferID: transferID),
            transaction(20, "USD", note: "Pay", income: true, secondsAgo: 60)
        ]
        defer { rows.forEach(context.delete) }
        let csv = ExportCSV.text(for: rows, converter: CurrencyConverter(mainCurrency: "USD", rates: Rates(unitsPerDollar: ["EUR": 0.8])))

        let (_, result) = try build(csv)

        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(result.rows.map(\.amount), [42, 200, 200, 20])
        XCTAssertEqual(result.rows.map(\.currencyCode), ["EUR", "EUR", "EUR", "USD"])
        XCTAssertEqual(result.rows.first?.income, false)
        XCTAssertEqual(result.rows.last?.income, true)
        XCTAssertEqual(ImportedRow.transferPairs(in: result.rows).count, 1)
    }

    // MARK: - Transfer labels

    func testTransferLabelsInOtherLanguages() {
        XCTAssertEqual(ImportParsing.transferLeg("Transfer Out"), .outgoing)
        XCTAssertEqual(ImportParsing.transferLeg("transfer in"), .incoming)
        XCTAssertEqual(ImportParsing.transferLeg("Transfer"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("Transfert"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("Virement sortant"), .outgoing)
        XCTAssertEqual(ImportParsing.transferLeg("Virement entrant"), .incoming)
        XCTAssertEqual(ImportParsing.transferLeg("Überweisung"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("Umbuchung (eingehend)"), .incoming)
        XCTAssertEqual(ImportParsing.transferLeg("Transferencia"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("Transferência"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("Transferencia saliente"), .outgoing)
        XCTAssertEqual(ImportParsing.transferLeg("Outgoing transfer"), .outgoing)
        XCTAssertEqual(ImportParsing.transferLeg("Overføring"), .undirected)
        XCTAssertEqual(ImportParsing.transferLeg("转账"), .undirected)

        // Words that only contain a transfer word aren't transfers.
        XCTAssertNil(ImportParsing.transferLeg("Transferred to Sam"))
        XCTAssertNil(ImportParsing.transferLeg("Transfer fee"))
        XCTAssertNil(ImportParsing.transferLeg("Expense"))

        XCTAssertEqual(ImportParsing.isIncome("Virement entrant"), true)
        XCTAssertEqual(ImportParsing.isIncome("Transfer Out"), false)
        XCTAssertNil(ImportParsing.isIncome("Transfert"))
    }

    func testLocalizedTransferLegsPairUp() throws {
        let text = """
        Date,Note,Amount,Category,Type,Currency,Account
        2025-03-01 12:00:00 +0000,Épargne,50.00,,Virement sortant,EUR,Courant
        2025-03-01 12:00:00 +0000,Épargne,50.00,,Virement entrant,EUR,Livret
        2025-03-02 09:30:00 +0000,Pain,3.00,Courses,Dépense,EUR,Courant

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.type], 4)
        XCTAssertEqual(result.rows.filter(\.isTransferLeg).count, 2)
        XCTAssertEqual(ImportedRow.transferPairs(in: result.rows).count, 1)
        XCTAssertEqual(result.pairedTransferRows, [0, 1])
    }

    func testUndirectedTransfersGoBySignAndOtherwiseStayUnpaired() throws {
        let signed = """
        Date,Note,Amount,Type,Currency,Account
        2025-03-01 12:00:00 +0000,Savings,-50.00,Transfert,EUR,Checking
        2025-03-01 12:00:00 +0000,Savings,50.00,Transfert,EUR,Savings
        2025-03-02 09:30:00 +0000,Bread,-3.00,Expense,EUR,Checking

        """
        let (_, signedResult) = try build(signed)
        XCTAssertEqual(signedResult.rows.map(\.income), [false, true, false])
        XCTAssertEqual(ImportedRow.transferPairs(in: signedResult.rows).count, 1)

        let unsigned = """
        Date,Note,Amount,Type,Currency,Account
        2025-03-01 12:00:00 +0000,Savings,50.00,Überweisung,EUR,Checking
        2025-03-02 09:30:00 +0000,Bread,3.00,Expense,EUR,Checking

        """
        let (_, unsignedResult) = try build(unsigned)
        // A lone transfer that doesn't say which way it went is imported as it reads, and the review says so.
        XCTAssertEqual(unsignedResult.rows.map(\.isTransferLeg), [true, false])
        XCTAssertNil(unsignedResult.rows[0].income)
        XCTAssertTrue(ImportedRow.transferPairs(in: unsignedResult.rows).isEmpty)
        XCTAssertTrue(unsignedResult.pairedTransferRows.isEmpty)
    }

    func testGenericTransferRowsPairBySign() throws {
        let text = """
        Date,Note,Amount,Type,Currency,Account
        2025-03-01 12:00:00 +0000,To savings,-100.00,Transfer,USD,Checking
        2025-03-01 12:00:00 +0000,To savings,100.00,Transfer,USD,Savings
        2025-03-02 12:00:00 +0000,Épargne,-40.00,Transfert,EUR,Courant
        2025-03-02 12:00:00 +0000,Épargne,40.00,Transfert,EUR,Livret
        2025-03-03 12:00:00 +0000,Move,25.00,Transfer Out,USD,Checking
        2025-03-03 12:00:00 +0000,Move,25.00,Transfer In,USD,Savings
        2025-03-04 12:00:00 +0000,Lone,-15.00,Transfert,EUR,Courant
        2025-03-05 12:00:00 +0000,Bread,-3.00,Expense,EUR,Courant

        """
        let (mapping, result) = try build(text)

        XCTAssertEqual(mapping[.type], 3)
        XCTAssertEqual(result.rows.map(\.isTransferLeg), [true, true, true, true, true, true, true, false])
        XCTAssertEqual(result.rows.prefix(7).map(\.income), [false, true, false, true, false, true, false])
        let pairs = ImportedRow.transferPairs(in: result.rows)
        XCTAssertEqual(pairs.map { $0.outgoing }, [0, 2, 4])
        XCTAssertEqual(pairs.map { $0.incoming }, [1, 3, 5])
        // The lone leg has no other half, so it's imported as an expense and the review counts it.
        XCTAssertFalse(result.pairedTransferRows.contains(6))
        XCTAssertEqual(result.rows[6].amount, 15)
    }
}
