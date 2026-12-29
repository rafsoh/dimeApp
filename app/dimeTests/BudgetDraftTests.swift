//
//  BudgetDraftTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class BudgetDraftTests: XCTestCase {
    private let dataController = DataController.shared
    private var context: NSManagedObjectContext { dataController.container.viewContext }
    private let calendar = Calendar.current

    private var food: dime.Category!
    private var travel: dime.Category!
    private var transactions: [Transaction] = []
    private var created: [NSManagedObject] = []

    override func setUpWithError() throws {
        // The store is shared, so an overall budget left there would hide what these tests check.
        try XCTSkipIf(dataController.overallBudget != nil, "The test store already has an overall budget")
        food = makeCategory("Draft Food")
        travel = makeCategory("Draft Travel")
        transactions = [makeTransaction(12.5, in: food), makeTransaction(80, in: travel), makeTransaction(7, in: nil)]
        try context.save()
    }

    override func tearDownWithError() throws {
        if let overall = dataController.overallBudget { context.delete(overall) }
        for object in created where object.managedObjectContext != nil && !object.isDeleted {
            context.delete(object)
        }
        try context.save()
        created = []
        transactions = []
    }

    // MARK: - Start days

    func testStartDates() {
        // Tuesday 29 December 2026.
        let now = date(2026, 12, 29, hour: 15)

        XCTAssertEqual(draft(type: 1).startDate(today: now), date(2026, 12, 29))
        XCTAssertEqual(draft(type: 2, weekday: 1).startDate(today: now), date(2026, 12, 27))
        XCTAssertEqual(draft(type: 2, weekday: 3).startDate(today: now), date(2026, 12, 29))
        XCTAssertEqual(draft(type: 2, weekday: 4).startDate(today: now), date(2026, 12, 23))
        XCTAssertEqual(draft(type: 3, monthDay: 1).startDate(today: now), date(2026, 12, 1))
        XCTAssertEqual(draft(type: 3, monthDay: 28).startDate(today: now), date(2026, 12, 28))
        XCTAssertEqual(draft(type: 3, monthDay: lastDayOfMonthStartDay).startDate(today: now), date(2026, 11, 30))
        XCTAssertEqual(draft(type: 4, yearStart: date(2026, 4, 6)).startDate(today: now), date(2026, 4, 6))
    }

    func testCurrentStartRollsForwardLikeTheIPhonesPeriod() {
        let now = date(2026, 12, 29, hour: 15)
        for (type, start) in [(1, date(2026, 12, 20)), (2, date(2026, 11, 4)), (3, date(2026, 8, 15)), (4, date(2024, 6, 1))] {
            let current = BudgetDraft.currentStart(type: Int16(type), start: start, now: now)
            XCTAssertLessThanOrEqual(current, now)
            XCTAssertGreaterThan(BudgetDraft.nextStart(type: Int16(type), after: current), now)
        }
        // The same steps the iPhone's editor takes, against its own clock.
        for type in 1 ... 4 {
            let start = calendar.date(byAdding: .day, value: -400, to: calendar.startOfDay(for: .now))!
            XCTAssertEqual(BudgetDraft.currentStart(type: Int16(type), start: start), BudgetPeriod(type: type, start: start).current.start)
        }
    }

    // MARK: - Saving

    func testOverallBudgetIsCreatedEditedAndDeletedWithoutTouchingTransactionsOrBalances() throws {
        let before = snapshot()

        let budget = try dataController.saveBudget(draft(.overall, amount: 500), editing: nil).get()
        XCTAssertTrue(budget is MainBudget)
        XCTAssertEqual(dataController.overallBudget?.amount, 500)
        XCTAssertEqual(snapshot(), before)

        _ = try dataController.saveBudget(draft(.overall, amount: 650, type: 2), editing: budget).get()
        XCTAssertEqual(dataController.overallBudget?.amount, 650)
        XCTAssertEqual(dataController.overallBudget?.type, 2)
        XCTAssertEqual(snapshot(), before)

        dataController.delete(budget)
        XCTAssertNil(dataController.overallBudget)
        XCTAssertEqual(snapshot(), before)
    }

    func testCategoryBudgetIsCreatedEditedAndDeletedWithoutTouchingTransactionsOrBalances() throws {
        let before = snapshot()

        let budget = try dataController.saveBudget(draft(.category(food.objectID), amount: 200), editing: nil).get()
        XCTAssertEqual(food.budget?.amount, 200)
        _ = try dataController.saveBudget(draft(.category(travel.objectID), amount: 90), editing: budget).get()
        XCTAssertNil(food.budget)
        XCTAssertEqual(travel.budget?.amount, 90)
        XCTAssertEqual(snapshot(), before)

        dataController.delete(budget)
        XCTAssertNil(travel.budget)
        XCTAssertNotNil(travel.managedObjectContext)
        XCTAssertEqual(snapshot(), before)
    }

    func testOnlyOneOverallBudgetAndOnePerCategory() throws {
        _ = try dataController.saveBudget(draft(.overall, amount: 500), editing: nil).get()
        XCTAssertEqual(problem(dataController.saveBudget(draft(.overall, amount: 100), editing: nil)), .overallExists)
        XCTAssertEqual(dataController.overallBudget?.amount, 500)

        _ = try dataController.saveBudget(draft(.category(food.objectID), amount: 50), editing: nil).get()
        XCTAssertEqual(problem(dataController.saveBudget(draft(.category(food.objectID), amount: 10), editing: nil)), .categoryUnavailable)
        XCTAssertEqual(food.budget?.amount, 50)
    }

    func testAGroupBudgetCountsItsCategoriesAndThereIsOnlyOne() throws {
        let group = try CategoryGroupEditor(context: context).makeGroup(name: "Draft Group", colour: nil, categories: [food, travel]).group
        created.append(group)
        try context.save()
        let before = snapshot()

        var typed = draft(.group(group.objectID), amount: 200)
        typed.rollover = true
        let budget = try XCTUnwrap(dataController.saveBudget(typed, editing: nil).get() as? GroupBudget)
        XCTAssertEqual(budget.group, group)
        XCTAssertNotNil(budget.id)
        XCTAssertEqual(BudgetDraft(editing: budget, firstWeekday: 1).target, .group(group.objectID))
        XCTAssertEqual(problem(dataController.saveBudget(draft(.group(group.objectID), amount: 10), editing: nil)), .groupUnavailable)
        XCTAssertEqual(group.budget?.amount, 200)
        XCTAssertEqual(dataController.rolloverChange(saving: typed, over: budget), .unchanged)

        // Its categories can still have budgets of their own.
        _ = try dataController.saveBudget(draft(.category(food.objectID), amount: 50), editing: nil).get()
        XCTAssertEqual(snapshot(), before)

        dataController.delete(budget)
        XCTAssertNil(group.budget)
        XCTAssertFalse(group.isGone)
        XCTAssertEqual(snapshot(), before)
    }

    func testAGroupWithNoCategoriesOrOfIncomeCantHaveABudget() throws {
        let empty = CategoryGroup(context: context)
        empty.id = UUID()
        empty.name = "Draft Empty"
        created.append(empty)
        XCTAssertEqual(problem(dataController.saveBudget(draft(.group(empty.objectID), amount: 10), editing: nil)), .groupUnavailable)
        let income = CategoryGroup(context: context)
        income.id = UUID()
        income.income = true
        created.append(income)
        XCTAssertEqual(problem(dataController.saveBudget(draft(.group(income.objectID), amount: 10), editing: nil)), .groupUnavailable)
    }

    func testMissingValuesAndDeletedBudgetsAreRefused() throws {
        XCTAssertEqual(problem(dataController.saveBudget(draft(.overall, amount: 0), editing: nil)), .missingAmount)
        XCTAssertEqual(problem(dataController.saveBudget(draft(nil, amount: 10), editing: nil)), .missingTarget)

        let budget = try dataController.saveBudget(draft(.overall, amount: 500), editing: nil).get()
        dataController.delete(budget)
        XCTAssertEqual(problem(dataController.saveBudget(draft(.overall, amount: 600), editing: budget)), .deletedMeanwhile)
        XCTAssertNil(dataController.overallBudget)
    }

    func testRolloverFollowsTheIPhonesRules() throws {
        var typed = draft(.overall, amount: 500)
        typed.rollover = true
        let budget = try dataController.saveBudget(typed, editing: nil).get()
        XCTAssertTrue(budget.rolloverEnabled)
        XCTAssertEqual(budget.rolloverAnchor, typed.currentStart())
        XCTAssertEqual(budget.rolloverBalance, 0)

        XCTAssertEqual(dataController.rolloverChange(saving: typed, over: budget), .unchanged)
        var edited = typed
        edited.amount = 600
        XCTAssertEqual(dataController.rolloverChange(saving: edited, over: budget), .lockIn)
        edited.type = 2
        XCTAssertEqual(dataController.rolloverChange(saving: edited, over: budget), .reset)
        edited.rollover = false
        XCTAssertEqual(dataController.rolloverChange(saving: edited, over: budget), .stop)
    }

    func testEditingKeepsTheAccountsABudgetCounts() throws {
        // With no other account, Main alone is every account, and is saved as that.
        created.append(dataController.addAccount(named: "Draft Other"))
        let budget = try dataController.saveBudget(draft(.overall, amount: 500), editing: nil).get()
        budget.accountScope = AccountChoice.main.key
        let stored = budget.accountScope

        var edited = BudgetDraft(editing: budget, firstWeekday: 1)
        edited.amount = 700
        _ = try dataController.saveBudget(edited, editing: budget).get()
        XCTAssertEqual(budget.amount, 700)
        XCTAssertEqual(budget.accountScope, stored)
    }

    func testChoosingAccounts() throws {
        let card = dataController.addAccount(named: "Draft Card")
        created.append(card)
        let cardOnly = AccountScope([.account(card)])
        let before = snapshot()

        var typed = draft(.overall, amount: 500)
        typed.rollover = true
        typed.accounts = cardOnly
        let budget = try dataController.saveBudget(typed, editing: nil).get()
        XCTAssertEqual(budget.countedAccounts, cardOnly)
        XCTAssertEqual(BudgetDraft(editing: budget, firstWeekday: 1).accounts, cardOnly)

        // Other accounts restart rollover, as another category does.
        XCTAssertEqual(dataController.rolloverChange(saving: typed, over: budget), .unchanged)
        typed.accounts = .all
        XCTAssertEqual(dataController.rolloverChange(saving: typed, over: budget), .reset)

        // Every account picked is all of them, so one added later counts too.
        typed.accounts = AccountScope(dataController.budgetAccountChoices)
        _ = try dataController.saveBudget(typed, editing: budget).get()
        XCTAssertTrue(budget.countedAccounts.isAll)
        XCTAssertEqual(snapshot(), before)
    }

    func testADeletedAccountLeavesTheBudget() throws {
        let card = dataController.addAccount(named: "Draft Gone")
        created.append(card)
        var typed = draft(.overall, amount: 500)
        typed.accounts = AccountScope([.account(card)])
        let budget = try dataController.saveBudget(typed, editing: nil).get()

        dataController.deleteAccount(card, fate: .move(to: .main))
        XCTAssertTrue(BudgetDraft(editing: budget, firstWeekday: 1).accounts.isAll)
    }

    // MARK: - Helpers

    private struct Snapshot: Equatable {
        let count: Int
        let amounts: [Double]
        let dates: [Date?]
        let categories: [NSManagedObjectID?]
        let accounts: [NSManagedObjectID?]
        /// Main's balance: every transaction in it, income less expenses.
        let balance: Double
    }

    private func snapshot() -> Snapshot {
        let all = (try? context.fetch(Transaction.fetchRequest() as NSFetchRequest<Transaction>)) ?? []
        return Snapshot(
            count: all.count,
            amounts: transactions.map(\.amount),
            dates: transactions.map(\.date),
            categories: transactions.map { $0.category?.objectID },
            accounts: transactions.map { $0.account?.objectID },
            balance: all.filter { $0.account == nil }.reduce(0) { $0 + ($1.income ? $1.amount : -$1.amount) }
        )
    }

    private func problem(_ result: Result<RolloverBudget, BudgetSaveProblem>) -> BudgetSaveProblem? {
        if case let .failure(problem) = result { return problem }
        return nil
    }

    private func draft(_ target: BudgetDraft.Target? = .overall, amount: Double = 100, type: Int16 = 3, weekday: Int = 1, monthDay: Int = 1, yearStart: Date = .now) -> BudgetDraft {
        BudgetDraft(target: target, amount: amount, type: type, weekday: weekday, monthDay: monthDay, yearStart: yearStart, rollover: false)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func makeCategory(_ name: String) -> dime.Category {
        let category = dime.Category(context: context)
        category.id = UUID()
        category.name = name
        category.emoji = "🧪"
        category.income = false
        category.dateCreated = Date()
        created.append(category)
        return category
    }

    private func makeTransaction(_ amount: Double, in category: dime.Category?) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.amount = amount
        transaction.note = "Budget draft test"
        transaction.category = category
        transaction.income = false
        transaction.date = Date()
        created.append(transaction)
        return transaction
    }
}
