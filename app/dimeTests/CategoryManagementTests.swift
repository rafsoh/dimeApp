//
//  CategoryManagementTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class CategoryManagementTests: XCTestCase {
    private let dataController = DataController.shared
    private var context: NSManagedObjectContext { dataController.container.viewContext }
    private var created: [NSManagedObject] = []
    /// The store's own categories, whose order is put back after each test.
    private var orders: [NSManagedObjectID: Int64] = [:]

    override func setUpWithError() throws {
        for category in dataController.getAllCategories(income: false) + dataController.getAllCategories(income: true) {
            orders[category.objectID] = category.order
        }
    }

    override func tearDownWithError() throws {
        for object in created where object.managedObjectContext != nil && !object.isDeleted {
            context.delete(object)
        }
        for (id, order) in orders {
            (try? context.existingObject(with: id) as? dime.Category)?.order = order
        }
        try context.save()
        created = []
        orders = [:]
    }

    func testAddedCategoryGoesLastAndTrimsItsName() throws {
        let first = try add("  Test Tea ", "🫖")
        let second = try add("Test Cake", "🍰")

        XCTAssertEqual(first.wrappedName, "Test Tea")
        XCTAssertEqual(first.colour, "#279AF4")
        XCTAssertEqual(second.order, first.order + 1)
        XCTAssertEqual(dataController.getAllCategories(income: false).last, second)
        XCTAssertNotNil(second.id)
    }

    func testIncomeCategoriesAreGreenAndCheckedApartFromExpenses() throws {
        _ = try add("Test Refund", "🪃")
        let income = try add("Test Refund", "🪃", income: true)

        XCTAssertTrue(income.income)
        XCTAssertEqual(income.colour, "#76FBB0")
    }

    func testRepeatsAndMissingValuesAreRefused() throws {
        _ = try add("Test Tea", "🫖")
        let count = dataController.getAllCategories(income: false).count

        XCTAssertEqual(problem(name: "Test Tea", emoji: "🫖"), .duplicate)
        XCTAssertEqual(problem(name: " Test Tea ", emoji: "🧉"), .duplicateName)
        XCTAssertEqual(problem(name: "Test Mate", emoji: "🫖"), .duplicateEmoji)
        XCTAssertEqual(problem(name: "   ", emoji: "🧉"), .missingName)
        XCTAssertEqual(problem(name: "Test Mate", emoji: ""), .missingEmoji)
        XCTAssertEqual(dataController.getAllCategories(income: false).count, count)
    }

    func testEditingKeepsTransactionsBudgetAndPlace() throws {
        let category = try add("Test Tea", "🫖")
        let other = try add("Test Cake", "🍰")
        let transaction = makeTransaction(in: category)
        let budget = Budget(context: context)
        budget.amount = 40
        budget.category = category
        created.append(budget)
        try context.save()
        let order = category.order

        _ = try dataController.updateCategory(category, name: "Test Coffee", emoji: "🧉", colour: "#EC7A58").get()
        XCTAssertEqual(category.wrappedName, "Test Coffee")
        XCTAssertEqual(category.colour, "#EC7A58")
        XCTAssertEqual(category.order, order)
        XCTAssertEqual(transaction.category, category)
        XCTAssertEqual(category.budget?.amount, 40)

        // Saving it unchanged isn't a repeat of itself, but taking another's name is.
        XCTAssertNoThrow(try dataController.updateCategory(category, name: "Test Coffee", emoji: "🧉", colour: "#EC7A58").get())
        XCTAssertThrowsError(try dataController.updateCategory(category, name: other.wrappedName, emoji: "🧉", colour: "#EC7A58").get())
        XCTAssertEqual(category.wrappedName, "Test Coffee")
    }

    func testReorderingNumbersFromZeroAndKeepsUnlistedOnesLast() throws {
        let first = try add("Test A", "🫖")
        let second = try add("Test B", "🍰")
        let third = try add("Test C", "🧉")
        let income = try add("Test D", "🪃", income: true)
        let incomeOrder = income.order

        dataController.reorderCategories([third.objectID, first.objectID], income: false)

        let all = dataController.getAllCategories(income: false)
        XCTAssertEqual(all.map(\.order), Array(0 ..< Int64(all.count)))
        XCTAssertEqual(Array(all.prefix(2)), [third, first])
        XCTAssertTrue(all.dropFirst(2).contains(second))
        XCTAssertEqual(income.order, incomeOrder)
    }

    // MARK: - Helpers

    private func add(_ name: String, _ emoji: String, income: Bool = false) throws -> dime.Category {
        let category = try dataController.addCategory(name: name, emoji: emoji, colour: "#279AF4", income: income).get()
        created.append(category)
        return category
    }

    private func problem(name: String, emoji: String) -> CategoryError? {
        if case let .failure(problem) = dataController.addCategory(name: name, emoji: emoji, colour: "#279AF4", income: false) {
            return problem.reason
        }
        return nil
    }

    private func makeTransaction(in category: dime.Category) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.amount = 5
        transaction.category = category
        transaction.date = Date()
        created.append(transaction)
        return transaction
    }
}
