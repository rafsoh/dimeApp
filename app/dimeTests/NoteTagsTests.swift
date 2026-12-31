//
//  NoteTagsTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class NoteTagsTests: XCTestCase {
    private var context: NSManagedObjectContext { DataController.shared.container.viewContext }
    private var made: [Transaction] = []

    override func tearDownWithError() throws {
        made.forEach(context.delete)
        made = []
        try context.save()
    }

    private func names(_ note: String) -> [String] {
        NoteTags.tags(in: note).map(\.name)
    }

    private func tags(_ names: String...) -> [NoteTag] {
        names.map { NoteTag($0) }
    }

    // MARK: Reading

    func testFindsTagsAnywhereInANote() {
        XCTAssertEqual(names("Ramen #japan"), ["japan"])
        XCTAssertEqual(names("#japan ramen #food_2 #new-york"), ["japan", "food_2", "new-york"])
        XCTAssertEqual(names("(#japan), done."), ["japan"])
        XCTAssertEqual(names("ラーメン ＃旅行"), ["旅行"])
        XCTAssertEqual(names("#café 🍜"), ["café"])
    }

    func testWhatIsNotATag() {
        XCTAssertEqual(names("Invoice #42"), [])
        XCTAssertEqual(names("C# lessons"), [])
        XCTAssertEqual(names("# japan"), [])
        XCTAssertEqual(names("##japan"), [])
        XCTAssertEqual(names("https://example.com/#top"), [])
        XCTAssertEqual(names("a#b"), [])
        XCTAssertEqual(names(""), [])
    }

    func testTheSameTagInOtherCapitalsCountsOnce() {
        XCTAssertEqual(names("#Japan and #japan"), ["Japan"])
        XCTAssertEqual(NoteTag("Japan"), NoteTag("japan"))
    }

    func testRemovingLeavesNoGaps() {
        XCTAssertEqual(NoteTags.removing(from: "Ramen #japan with Mia #food"), "Ramen with Mia")
        XCTAssertEqual(NoteTags.removing(from: "Ramen #japan #food") { $0 == NoteTag("Japan") }, "Ramen #food")
        XCTAssertEqual(NoteTags.removing(from: "#japan"), "")
        // Nothing to take out, so its own spacing stays.
        XCTAssertEqual(NoteTags.removing(from: "Two  spaces "), "Two  spaces ")
    }

    // MARK: Typing

    func testAddingFinishesTheWordBeingTyped() {
        let japan = NoteTag("japan")
        XCTAssertEqual(NoteTags.adding(japan, to: ""), "#japan ")
        XCTAssertEqual(NoteTags.adding(japan, to: "Ramen"), "Ramen #japan ")
        XCTAssertEqual(NoteTags.adding(japan, to: "Ramen #ja"), "Ramen #japan ")
        XCTAssertEqual(NoteTags.adding(japan, to: "Ramen ja"), "Ramen #japan ")
        XCTAssertEqual(NoteTags.adding(japan, to: "#food "), "#food #japan ")
    }

    func testOffersEveryTagOnAnEmptyNote() {
        let offer = NoteTags.offer(for: "", from: tags("japan", "food"))
        XCTAssertEqual(offer.tags, tags("japan", "food"))
        XCTAssertTrue(offer.showsAdd)
        XCTAssertNil(offer.new)
    }

    func testAHashOnItsOwnOffersANewTagWhenThereAreNone() {
        XCTAssertEqual(NoteTags.offer(for: "#", from: []).new?.name, "")
        XCTAssertNil(NoteTags.offer(for: "#", from: tags("japan")).new)
        XCTAssertEqual(NoteTags.offer(for: "Ramen #", from: tags("japan")).tags, tags("japan"))
    }

    func testOffersANewTagBesideTheOnesItStarts() {
        let offer = NoteTags.offer(for: "Ramen #jap", from: tags("japan", "food"))
        XCTAssertEqual(offer.tags, tags("japan"))
        XCTAssertEqual(offer.new, NoteTag("jap"))
        XCTAssertNil(NoteTags.offer(for: "#japan", from: tags("japan")).new)
        XCTAssertNil(NoteTags.offer(for: "Invoice #42", from: []).new)
    }

    func testTheNotesOwnTagsComeFirstOnceItsWordIsFinished() {
        let offer = NoteTags.offer(for: "Ramen #food ", from: tags("japan", "food"))
        XCTAssertEqual(offer.tags, tags("food", "japan"))
        XCTAssertEqual(offer.applied, Set(tags("food")))
    }

    func testTagsDoNotCountTowardsTheLimit() {
        let words = String(repeating: "a", count: 50)
        XCTAssertEqual(NoteTags.limited(words + " #japan", to: 50), words + " #japan")
        XCTAssertEqual(NoteTags.limited(words + "b #japan", to: 50), words + " #japan")
        XCTAssertEqual(NoteTags.limited(words + "bcd", to: 50), words)
        XCTAssertLessThanOrEqual(NoteTags.limited(String(repeating: "#japan ", count: 60), to: 50).count, 200)
    }

    // MARK: Fetching

    @discardableResult
    private func make(_ note: String, amount: Double = 10, income: Bool = false, daysAgo: Double = 1) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.note = note
        transaction.amount = amount
        transaction.income = income
        transaction.date = Date.now.addingTimeInterval(-daysAgo * 86400)
        transaction.day = Calendar.current.startOfDay(for: transaction.wrappedDate)
        made.append(transaction)
        return transaction
    }

    private func notes(tagged name: String) throws -> Set<String> {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NoteTags.predicate(for: NoteTag(name))
        return Set(try context.fetch(request).map(\.wrappedNote))
    }

    func testFilteringFindsTheWholeTagOnly() throws {
        ["Ramen #zjapan", "#ZJapan flight", "#zjapan2027 hotel", "#zjapan-trip", "zjapan without", "#zjapan, sushi", "a#zjapan"].forEach { make($0) }
        try context.save()
        XCTAssertEqual(try notes(tagged: "zjapan"), ["Ramen #zjapan", "#ZJapan flight", "#zjapan, sushi"])
        XCTAssertEqual(try notes(tagged: "zjapan-trip"), ["#zjapan-trip"])

        // Not saved yet: matched in memory rather than by the store.
        make("Late #zjapan")
        XCTAssertTrue(try notes(tagged: "zjapan").contains("Late #zjapan"))
    }

    func testSummariesAddUpSpendingLessIncome() throws {
        make("Flight #zjapan", amount: 100, daysAgo: 9)
        make("Ramen #ZJapan #zfood", amount: 20, daysAgo: 1)
        make("Refund #zjapan", amount: 30, income: true, daysAgo: 2)
        make("Hotel #zjapan", amount: 500, daysAgo: -3)
        try context.save()

        let summaries = NoteTags.summaries(in: context, converter: CurrencyConverter(mainCurrency: "USD")).filter { $0.tag.key.hasPrefix("z") }
        XCTAssertEqual(summaries.map(\.tag.name), ["ZJapan", "zfood"])
        XCTAssertEqual(summaries.map(\.count), [3, 1])
        XCTAssertEqual(summaries.map(\.spent), [90, 20])
        // Upcoming ones still count as tags in use.
        XCTAssertEqual(NoteTags.all(in: context).first { $0 == NoteTag("zjapan") }?.name, "zjapan")
    }

    func testTheTitleLeavesTagsOut() {
        XCTAssertEqual(make("Ramen #japan").displayTitle, "Ramen")
        XCTAssertNotEqual(make("#japan").displayTitle, "")
        XCTAssertEqual(make("Invoice #42").displayTitle, "Invoice #42")
    }
}
