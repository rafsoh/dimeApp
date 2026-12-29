//
//  CategoryGroupsPerformanceTests.swift
//  dimeTests
//
//  Times groups and their budgets on ten years of transactions in a SQLite store, beside the same work for a
//  category budget and for Insights without groups. Prints each time as "PERF name: ms". The limits are loose, to
//  catch something going badly wrong rather than a slow machine.
//

import CoreData
@testable import dime
import XCTest

final class CategoryGroupsPerformanceTests: XCTestCase {
    private var context: NSManagedObjectContext!
    private var directory: URL!
    private var data: DataController { .shared }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: data.container.managedObjectModel)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: directory.appendingPathComponent("Main.sqlite"))
        context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
    }

    override func tearDownWithError() throws {
        context = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// The median of five runs, each reading from the store again rather than from objects in memory.
    @discardableResult
    private func time(_ name: String, _ work: () throws -> Void) rethrows -> Double {
        var times: [Double] = []
        for _ in 0 ..< 5 {
            context.reset()
            let begun = DispatchTime.now().uptimeNanoseconds
            try work()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - begun) / 1_000_000)
        }
        let median = times.sorted()[2]
        print("PERF \(name): \(String(format: "%.1f", median)) ms")
        return median
    }

    func testTenYearsOfTransactions() throws {
        let calendar = Calendar.current
        let month = try XCTUnwrap(calendar.dateInterval(of: .month, for: .now)).start
        let tenYearsAgo = try XCTUnwrap(calendar.date(byAdding: .year, value: -10, to: month))

        let categories = (0 ..< 24).map { index -> dime.Category in
            let category = Category(context: context)
            category.id = UUID(); category.name = "Category \(index)"; category.emoji = "🍜"; category.colour = "#EC7A58"
            category.order = Int64(index); category.dateCreated = tenYearsAgo; category.income = false
            return category
        }
        // Five a day, so about 18,000.
        let days = try XCTUnwrap(calendar.dateComponents([.day], from: tenYearsAgo, to: .now).day)
        for index in 0 ..< days * 5 {
            let transaction = Transaction(context: context)
            let date = min(tenYearsAgo.addingTimeInterval(Double(index) * 86_400 / 5), Date.now)
            transaction.id = UUID(); transaction.amount = Double(index % 90) + 0.5; transaction.note = "Row"
            transaction.date = date; transaction.day = calendar.startOfDay(for: date); transaction.income = false
            transaction.category = categories[index % categories.count]
        }
        let editor = CategoryGroupEditor(context: context)
        let groupIDs = try (0 ..< 5).map { index -> NSManagedObjectID in
            let group = try editor.makeGroup(name: "Group \(index)", colour: nil, categories: Array(categories[index * 4 ..< index * 4 + 4])).group
            let budget = editor.makeBudget(for: group, amount: 500, type: 3, startDate: month, accountScope: nil)
            budget.rolloverEnabled = true
            budget.rolloverAnchor = tenYearsAgo
            try context.obtainPermanentIDs(for: [group])
            return group.objectID
        }
        let categoryBudget = Budget(context: context)
        categoryBudget.id = UUID(); categoryBudget.amount = 200; categoryBudget.type = 3; categoryBudget.startDate = month
        categoryBudget.category = categories[0]; categoryBudget.rolloverEnabled = true; categoryBudget.rolloverAnchor = tenYearsAgo
        try context.obtainPermanentIDs(for: [categoryBudget])
        let categoryBudgetID = categoryBudget.objectID
        try context.save()
        print("PERF transactions: \(days * 5)")

        let converter = data.currencyConverter
        func group(_ index: Int = 0) throws -> (budget: GroupBudget, members: [dime.Category]) {
            let group = try XCTUnwrap(context.existingObject(with: groupIDs[index]) as? CategoryGroup)
            return (try XCTUnwrap(group.budget), group.members(in: context))
        }
        func single() throws -> Budget { try XCTUnwrap(context.existingObject(with: categoryBudgetID) as? Budget) }
        func rolledOver(_ budget: RolloverBudget, _ scope: BudgetScope) throws -> Double {
            let request = NSFetchRequest<Transaction>(entityName: "Transaction")
            request.predicate = BudgetRollover.spendingPredicate(BudgetRollover(budget), before: month, scope: scope, accounts: budget.accountPredicate)
            return try context.fetch(request).total(using: converter).value
        }

        let resolve = time("resolve groups") { _ = CategoryGroups.resolve(in: context, income: false) }
        try time("category budget, this month") { _ = try context.fetch(data.fetchRequestForBudgetTransactions(budget: single())).total(using: converter) }
        let period = try time("group budget, this month") {
            let (budget, members) = try group()
            _ = try context.fetch(data.fetchRequestForGroupBudgetTransactions(budget: budget, members: members)).total(using: converter)
        }
        try time("category budget, 10 years of rollover") {
            let budget = try single()
            XCTAssertGreaterThan(try rolledOver(budget, .category(XCTUnwrap(budget.category))), 0)
        }
        let rollover = try time("group budget, 10 years of rollover") {
            let (budget, members) = try group()
            XCTAssertGreaterThan(try rolledOver(budget, .members(members)), 0)
        }
        let plan = try time("Plan with 5 group budgets, all rolling over 10 years") {
            let budgets = data.visibleGroupBudgets(in: context)
            XCTAssertEqual(budgets.count, 5)
            for entry in budgets {
                _ = try context.fetch(data.fetchRequestForGroupBudgetTransactions(budget: entry.budget, members: entry.members)).total(using: converter)
                _ = try rolledOver(entry.budget, .members(entry.members))
            }
        }

        // A year in Insights and its widget: the reading is the same, and grouping adds up what was read.
        let year = NSFetchRequest<Transaction>(entityName: "Transaction")
        year.predicate = NSPredicate(format: "date >= %@", try XCTUnwrap(calendar.date(byAdding: .year, value: -1, to: .now)) as CVarArg)
        try time("Insights, a year without groups") { _ = InsightsCategoryTotal.make(from: try context.fetch(year), using: converter) }
        let insights = try time("Insights, a year with groups") {
            let rows = InsightsCategoryTotal.make(from: try context.fetch(year), groupedIn: context, income: false, using: converter)
            XCTAssertEqual(rows.filter { $0.slice.group != nil }.count, 5)
        }

        XCTAssertLessThan(resolve, 100)
        XCTAssertLessThan(period, 500)
        XCTAssertLessThan(rollover, 2000)
        XCTAssertLessThan(plan, 8000)
        XCTAssertLessThan(insights, 2000)
    }
}
