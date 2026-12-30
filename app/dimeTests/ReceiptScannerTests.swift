//
//  ReceiptScannerTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import UIKit
import XCTest

/// Stands in for Apple Intelligence: gives back what it's told to, and remembers the text it was given.
private final class FakeReader: ReceiptReader {
    var readings: [ReceiptReading] = []
    var error: Error?
    private(set) var texts: [String] = []
    private(set) var options: [AutoCategoryOption] = []

    func read(_ text: String, options: [AutoCategoryOption]) async throws -> [ReceiptReading] {
        texts.append(text)
        self.options = options

        if let error {
            throw error
        }

        return readings
    }
}

private struct ModelBusy: Error {}

final class ReceiptParsingTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!
    }

    private func reading(_ merchant: String = "Blue Bottle Coffee", total: Double = 12.5, currency: String = "unknown", date: String = "unknown", category: String? = nil) -> ReceiptReading {
        ReceiptReading(merchant: merchant, total: total, currency: currency, date: date, category: category)
    }

    // MARK: Lines

    func testPiecesOnOneLineAreJoinedLeftToRightAndLinesGoTopToBottom() {
        let pieces = [
            ReceiptTextPiece(text: "12.50", box: CGRect(x: 0.7, y: 0.2, width: 0.2, height: 0.04)),
            ReceiptTextPiece(text: "BLUE BOTTLE", box: CGRect(x: 0.3, y: 0.9, width: 0.4, height: 0.05)),
            ReceiptTextPiece(text: "TOTAL", box: CGRect(x: 0.1, y: 0.205, width: 0.2, height: 0.04)),
        ]

        XCTAssertEqual(ReceiptParsing.lines(from: pieces), "BLUE BOTTLE\nTOTAL  12.50")
    }

    func testTextNeedsLettersAndANumber() {
        XCTAssertTrue(ReceiptParsing.hasText("TOTAL 4.20"))
        XCTAssertFalse(ReceiptParsing.hasText("12.50 3.00"))
        XCTAssertFalse(ReceiptParsing.hasText("Thank you"))
        XCTAssertFalse(ReceiptParsing.hasText(""))
    }

    func testALongReceiptKeepsItsTopAndBottom() {
        let text = "SHOP NAME\n" + String(repeating: "Item 1.00\n", count: 600) + "TOTAL 600.00"
        let trimmed = ReceiptParsing.trimmedForModel(text)

        XCTAssertLessThanOrEqual(trimmed.count, ReceiptParsing.maximumTextLength + 10)
        XCTAssertTrue(trimmed.hasPrefix("SHOP NAME"))
        XCTAssertTrue(trimmed.hasSuffix("TOTAL 600.00"))
    }

    // MARK: Amounts

    func testAmountsAreReadEitherWay() {
        let amounts = ReceiptParsing.amounts(in: "TOTAL 12.50\nGesamt 8,90\nRent 1,234.56\nMiete 1.234,56\nLoyer 1 234,56\nYen 3,400\nQty 2 4.75")

        for value in [12.5, 8.9, 1234.56, 3400, 2, 4.75] {
            XCTAssertTrue(amounts.contains(value), "\(value) is on the receipt")
        }

        XCTAssertFalse(amounts.contains(24.75), "A quantity and a price aren't one number")
    }

    func testAGapAfterThePointIsReadThrough() {
        let amounts = ReceiptParsing.amounts(in: "TOTAL 12. 50\nGesamt 8, 90")

        XCTAssertTrue(amounts.contains(12.5))
        XCTAssertTrue(amounts.contains(8.9))
        XCTAssertFalse(ReceiptParsing.amounts(in: "Table 4. 2026").contains(4.2), "A year isn't cents")
    }

    func testATotalThatIsntPrintedIsLeftOut() {
        let drafts = ReceiptParsing.drafts(from: [reading(total: 13.75)], text: "Coffee 4.50\nCake 9.25\nTOTAL 13.70", categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertTrue(drafts.isEmpty, "The model added it up, or misread it")
    }

    func testAPrintedTotalIsKept() {
        let drafts = ReceiptParsing.drafts(from: [reading(total: 12.5)], text: "BLUE BOTTLE\nTOTAL  12.50", categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertEqual(drafts, [ReceiptDraft(note: "Blue Bottle Coffee", amount: 12.5, currencyCode: nil, date: nil, categoryName: nil)])
    }

    func testNothingFreeOrNegativeIsLogged() {
        let drafts = ReceiptParsing.drafts(from: [reading(total: 0), reading(total: -5)], text: "TOTAL 0.00 5.00", categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertTrue(drafts.isEmpty)
    }

    func testTheSameExpenseTwiceIsLoggedOnce() {
        let drafts = ReceiptParsing.drafts(from: [reading(), reading()], text: "TOTAL 12.50", categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertEqual(drafts.count, 1)
    }

    func testSeveralReceiptsAreEachLogged() {
        let drafts = ReceiptParsing.drafts(from: [reading("Cafe", total: 4.2), reading("Bakery", total: 3.1)], text: "CAFE TOTAL 4.20\nBAKERY TOTAL 3.10", categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertEqual(drafts.map(\.note), ["Cafe", "Bakery"])
    }

    func testAStatementsPurchasesAreEachLogged() {
        let text = "Blue Bottle  27 Nov 2026  -4.50\nBlue Bottle  28 Nov 2026  -4.50\nUber  28 Nov 2026  -18.20\nSalary  +2,000.00"
        let readings = [
            reading("Blue Bottle", total: 4.5, date: "2026-11-27"),
            reading("Blue Bottle", total: 4.5, date: "2026-11-28"),
            reading("Uber", total: 18.2, date: "2026-11-28"),
        ]

        let drafts = ReceiptParsing.drafts(from: readings, text: text, categoryNames: [], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertEqual(drafts.map(\.note), ["Blue Bottle", "Blue Bottle", "Uber"], "The same coffee on two days is two purchases")
        XCTAssertEqual(drafts.compactMap(\.date).map { calendar.component(.day, from: $0) }, [27, 28, 28])
    }

    func testThePromptSaysWhatDayItIs() {
        let prompt = ReceiptPrompt.prompt(text: "TOTAL 12.50", options: [], none: "None", today: now)

        XCTAssertTrue(prompt.hasPrefix("Today: 2026-11-29"), "Dates without a year are read relative to it")
        XCTAssertTrue(prompt.contains("TOTAL 12.50"))
    }

    // MARK: Notes and categories

    func testTheNoteIsTidied() {
        XCTAssertEqual(ReceiptParsing.note(from: "  \"Blue   Bottle\nCoffee\" "), "Blue Bottle Coffee")
        XCTAssertEqual(ReceiptParsing.note(from: "unknown"), String(localized: "Receipt"))
        XCTAssertEqual(ReceiptParsing.note(from: " "), String(localized: "Receipt"))
        XCTAssertEqual(ReceiptParsing.note(from: String(repeating: "a", count: 60)).count, 40)
    }

    func testOnlyTheUsersCategoriesAreUsed() {
        let text = "TOTAL 12.50"
        let filed = ReceiptParsing.drafts(from: [reading(category: "Food")], text: text, categoryNames: ["Food"], mainCurrency: "USD", now: now, calendar: calendar)
        let unknown = ReceiptParsing.drafts(from: [reading(category: "Dining")], text: text, categoryNames: ["Food"], mainCurrency: "USD", now: now, calendar: calendar)

        XCTAssertEqual(filed.first?.categoryName, "Food")
        XCTAssertNil(unknown.first?.categoryName)
    }

    // MARK: Currency

    func testACurrencyIsKeptOnlyWhenTheReceiptShowsIt() {
        XCTAssertEqual(ReceiptParsing.currency("EUR", in: "Gesamt 8,90 €", mainCurrency: "USD"), "EUR")
        XCTAssertEqual(ReceiptParsing.currency("chf", in: "TOTAL CHF 8.90", mainCurrency: "USD"), "CHF")
        XCTAssertNil(ReceiptParsing.currency("JPY", in: "TOTAL 8.90", mainCurrency: "USD"), "Guessed, not read")
        XCTAssertNil(ReceiptParsing.currency("unknown", in: "TOTAL 8.90", mainCurrency: "USD"))
        XCTAssertNil(ReceiptParsing.currency("USD", in: "TOTAL USD 8.90", mainCurrency: "USD"), "The main currency is the default anyway")
        XCTAssertNil(ReceiptParsing.currency("XYZ", in: "TOTAL XYZ 8.90", mainCurrency: "USD"), "Not a currency")
    }

    // MARK: Dates

    func testAnEarlierPrintedDateIsUsedAtMidday() throws {
        let date = try XCTUnwrap(ReceiptParsing.date("2026-11-20", in: "Date: 20 Nov 2026\nTOTAL 12.50", now: now, calendar: calendar))

        let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 11)
        XCTAssertEqual(components.day, 20)
        XCTAssertEqual(components.hour, 12)
    }

    func testADateThatIsntPrintedIsIgnored() {
        XCTAssertNil(ReceiptParsing.date("2026-11-20", in: "TOTAL 12.50", now: now, calendar: calendar))
    }

    func testTodayAndTheFutureAreLoggedNow() {
        XCTAssertNil(ReceiptParsing.date("2026-11-29", in: "29 Nov 2026", now: now, calendar: calendar))
        XCTAssertNil(ReceiptParsing.date("2026-12-04", in: "4 Dec 2026", now: now, calendar: calendar))
        XCTAssertNil(ReceiptParsing.date("unknown", in: "TOTAL 12.50", now: now, calendar: calendar))
    }

    func testADateOverAYearAgoIsIgnored() {
        XCTAssertNil(ReceiptParsing.date("2024-03-02", in: "2 Mar 2024", now: now, calendar: calendar))
    }
}

final class ReceiptScannerTests: XCTestCase {
    private let dataController = DataController.shared
    private var context: NSManagedObjectContext { dataController.container.viewContext }
    private var created: [NSManagedObject] = []

    private let suiteName = "ReceiptScannerTests"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private let reader = FakeReader()
    private lazy var scanner = ReceiptScanner(defaults: defaults, minimumGlimmer: 0, failureLifetime: 60, makeReader: { [reader] in reader })

    /// Names unique to the run, as the store can hold the user's own.
    private let tag = UUID().uuidString.prefix(6)

    override func setUpWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(0, forKey: "haptics")
    }

    override func tearDownWithError() throws {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "note CONTAINS %@", String(tag))
        for transaction in try context.fetch(request) {
            context.delete(transaction)
        }

        for object in created where !object.isGone {
            context.delete(object)
        }

        try context.save()
        created = []
        defaults.removePersistentDomain(forName: suiteName)
    }

    @MainActor
    func testLogsTheExpenseOnTheReceipt() async throws {
        let food = makeCategory("Food")
        try context.save()
        reader.readings = [ReceiptReading(merchant: "Corner Cafe \(tag)", total: 12.5, currency: "unknown", date: "unknown", category: food.wrappedName)]

        let run = scanner.scan(receiptPhoto(["CORNER CAFE", "Flat white  4.50", "Croissant  8.00", "TOTAL  12.50"]))
        XCTAssertEqual(scanner.jobs.count, 1, "A row shows while it's read")

        await run.value

        XCTAssertTrue(scanner.jobs.isEmpty, "The row gives way to the expense")
        XCTAssertTrue(try XCTUnwrap(reader.texts.first).contains("12.50"), "The model is given the receipt's text")
        XCTAssertTrue(reader.options.contains { $0.name == food.wrappedName })

        let transaction = try XCTUnwrap(loggedTransactions().first)
        XCTAssertEqual(transaction.wrappedNote, "Corner Cafe \(tag)")
        XCTAssertEqual(transaction.amount, 12.5)
        XCTAssertEqual(transaction.category, food)
        XCTAssertFalse(transaction.income)
        XCTAssertFalse(transaction.hasChanges, "It's saved")
        XCTAssertTrue(scanner.revealing.contains(transaction.objectID), "It glimmers as it arrives")
    }

    @MainActor
    func testAMadeUpTotalLogsNothing() async throws {
        reader.readings = [ReceiptReading(merchant: "Corner Cafe \(tag)", total: 99.99, currency: "unknown", date: "unknown", category: nil)]

        await scanner.scan(receiptPhoto(["CORNER CAFE", "TOTAL  12.50"])).value

        XCTAssertEqual(scanner.jobs.first?.phase, .failed(.noReceipt))
        XCTAssertTrue(try loggedTransactions().isEmpty)
    }

    @MainActor
    func testAModelErrorCanBeTriedAgain() async throws {
        reader.error = ModelBusy()

        await scanner.scan(receiptPhoto(["CORNER CAFE", "TOTAL  12.50"])).value

        let job = try XCTUnwrap(scanner.jobs.first)
        XCTAssertEqual(job.phase, .failed(.couldNotRead))

        scanner.dismiss(job.id)
        XCTAssertTrue(scanner.jobs.isEmpty)
    }

    @MainActor
    func testAPhotoWithoutTextIsNoReceipt() async throws {
        await scanner.scan(receiptPhoto([])).value

        XCTAssertEqual(scanner.jobs.first?.phase, .failed(.noReceipt))
        XCTAssertTrue(reader.texts.isEmpty, "The model isn't asked")
    }

    // MARK: Helpers

    /// A receipt drawn large and sharp, as Vision would see a good photo of one.
    private func receiptPhoto(_ lines: [String]) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 54, weight: .medium),
                .foregroundColor: UIColor.black,
            ]

            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 60, y: 80 + CGFloat(index) * 110), withAttributes: attributes)
            }
        }
    }

    private func loggedTransactions() throws -> [Transaction] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "note CONTAINS %@", String(tag))
        return try context.fetch(request)
    }

    private func makeCategory(_ name: String) -> dime.Category {
        let category = Category(context: context)
        category.id = UUID()
        category.name = "\(name) \(tag)"
        category.emoji = "🧪"
        category.colour = "#279AF4"
        category.income = false
        category.order = 900
        category.dateCreated = .now
        created.append(category)
        return category
    }
}
