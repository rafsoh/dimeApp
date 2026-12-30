//
//  OnboardingTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class OnboardingTests: XCTestCase {
    private let dataController = DataController.shared
    private var context: NSManagedObjectContext { dataController.container.viewContext }
    private let suite = "OnboardingTests"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        try deleteAll()
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try deleteAll()
    }

    // MARK: Showing again

    func testShowsUntilAccountsIsPassed() {
        XCTAssertTrue(Onboarding.isPending(in: defaults), "a fresh install")

        defaults.set(false, forKey: "firstLaunch")
        defaults.set(true, forKey: Onboarding.pendingKey)
        XCTAssertTrue(Onboarding.isPending(in: defaults), "left on Welcome or Accounts")

        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        XCTAssertFalse(Onboarding.isPending(in: defaults), "left after Accounts")
    }

    func testPeopleFromBeforeItExistedDoNotSeeIt() {
        defaults.set(false, forKey: "firstLaunch")
        XCTAssertFalse(Onboarding.isPending(in: defaults))
    }

    // MARK: Starting categories

    func testStartingCategoriesAreSavedOnce() throws {
        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        XCTAssertEqual(try categories(income: false).count, Onboarding.startingExpenses.count)
        XCTAssertEqual(try categories(income: true).count, Onboarding.startingIncomes.count)
        XCTAssertEqual(try categories(income: false).map(\.wrappedColour), Onboarding.startingExpenses.map { $0.colour })

        // Going back and on again after switching them all off keeps them off.
        try deleteAll()
        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        XCTAssertTrue(try categories(income: false).isEmpty)
    }

    func testNoStartingCategoriesWhenThereAreSomeAlready() throws {
        Onboarding.addCategory(name: "Imported", emoji: "📦", income: false, in: context)
        try context.save()

        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        XCTAssertEqual(try categories(income: false).map(\.wrappedName), ["Imported"])
    }

    func testStartingCategoriesGiveWayToTheSameOnesFromICloud() throws {
        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        let arrived = Onboarding.addCategory(name: "Eating out", emoji: "🍔", income: false, in: context)
        arrived.dateCreated = .distantPast
        try context.save()

        Onboarding.removeRepeatedStartingCategories(dataController: dataController, defaults: defaults)

        let burgers = try categories(income: false).filter { $0.wrappedEmoji == "🍔" }
        XCTAssertEqual(burgers, [arrived])
        XCTAssertEqual(try categories(income: false).count, Onboarding.startingExpenses.count)
    }

    func testAStartingCategoryWithALogStays() throws {
        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        let food = try XCTUnwrap(try categories(income: false).first { $0.wrappedEmoji == "🍔" })
        makeTransaction { $0.category = food }
        Onboarding.addCategory(name: "Eating out", emoji: "🍔", income: false, in: context).dateCreated = .distantPast
        try context.save()

        Onboarding.removeRepeatedStartingCategories(dataController: dataController, defaults: defaults)
        XCTAssertEqual(try categories(income: false).filter { $0.wrappedEmoji == "🍔" }.count, 2)
    }

    // The budget would go with its category.
    func testAStartingCategoryWithABudgetStays() throws {
        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        let food = try XCTUnwrap(try categories(income: false).first { $0.wrappedEmoji == "🍔" })
        let budget = Budget(context: context)
        budget.id = UUID()
        budget.amount = 100
        budget.type = 1
        budget.startDate = .now
        budget.dateCreated = .now
        budget.category = food
        Onboarding.addCategory(name: "Eating out", emoji: "🍔", income: false, in: context).dateCreated = .distantPast
        try context.save()

        Onboarding.removeRepeatedStartingCategories(dataController: dataController, defaults: defaults)
        XCTAssertNotNil(food.managedObjectContext)
        XCTAssertEqual(food.budget, budget)
        XCTAssertEqual(try categories(income: false).filter { $0.wrappedEmoji == "🍔" }.count, 2)
    }

    // Both devices run this once they've synced, so they have to agree on which copy goes.
    func testTwoDevicesSetUpTogetherKeepOneOfEachStartingCategory() throws {
        let otherSuite = suite + ".other"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        other.removePersistentDomain(forName: otherSuite)
        defer { other.removePersistentDomain(forName: otherSuite) }

        Onboarding.passedAccounts(dataController: dataController, defaults: defaults)
        let first = try categories(income: false) + categories(income: true)
        let second = first.map { category -> dime.Category in
            let copy = Onboarding.addCategory(name: category.wrappedName, emoji: category.wrappedEmoji, colour: category.wrappedColour, income: category.income, in: context)
            // The same moment, so the id has to decide.
            copy.dateCreated = category.dateCreated
            return copy
        }
        other.set(second.compactMap { $0.id?.uuidString }, forKey: Onboarding.seededCategoriesKey)
        other.set(Date.now, forKey: Onboarding.seededDateKey)
        try context.save()

        Onboarding.removeRepeatedStartingCategories(dataController: dataController, defaults: defaults)
        Onboarding.removeRepeatedStartingCategories(dataController: dataController, defaults: other)

        let left = try categories(income: false) + categories(income: true)
        XCTAssertEqual(left.count, first.count)
        XCTAssertEqual(Set(left.map(\.wrappedName)).count, first.count)
    }

    // MARK: Currency

    func testPickingACurrencyMovesTheBalancesJustTyped() throws {
        let manager = MainCurrencyChangeManager(dataController: dataController, backupManager: .shared)
        let old = dataController.currencyConverter.mainCurrency
        let new = old == "SGD" ? "EUR" : "SGD"
        defer { UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.set(old, forKey: "currency") }

        let balance = dataController.saveBalanceAdjustment(in: .main, difference: 100, currencyCode: old, date: .now, note: "")
        XCTAssertTrue(manager.changeDuringSetup(to: new))
        XCTAssertEqual(balance.currencyCode, new)
        XCTAssertEqual(balance.amount, 100)
        XCTAssertEqual(dataController.currencyConverter.mainCurrency, new)
    }

    func testPickingACurrencyAfterAnImportAsksFirst() throws {
        let manager = MainCurrencyChangeManager(dataController: dataController, backupManager: .shared)
        let old = dataController.currencyConverter.mainCurrency
        makeTransaction { $0.currencyCode = old }
        try context.save()

        XCTAssertFalse(manager.changeDuringSetup(to: old == "SGD" ? "EUR" : "SGD"))
        XCTAssertEqual(dataController.currencyConverter.mainCurrency, old)
    }

    // MARK: Tip under the first log

    func testTipGoesOnceSeen() {
        let tip = FirstLogTip(defaults: defaults)
        XCTAssertFalse(tip.isActive)

        tip.waitForFirstLog()
        // Leaving before the first log keeps it waiting, in this run and the next.
        tip.appWentToBackground()
        XCTAssertTrue(tip.isActive)
        XCTAssertTrue(FirstLogTip(defaults: defaults).isActive)

        tip.didShow()
        XCTAssertTrue(tip.isActive)
        XCTAssertFalse(FirstLogTip(defaults: defaults).isActive, "the next launch")
    }

    func testTipGoesWhenLeavingAfterSeeingIt() {
        let tip = FirstLogTip(defaults: defaults)
        tip.waitForFirstLog()
        tip.didShow()
        tip.appWentToBackground()
        XCTAssertFalse(tip.isActive)
    }

    // MARK: Helpers

    @discardableResult
    private func makeTransaction(_ configure: (Transaction) -> Void) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.amount = 5
        transaction.date = .now
        transaction.income = false
        configure(transaction)
        return transaction
    }

    private func categories(income: Bool) throws -> [dime.Category] {
        try context.fetch(dataController.fetchRequestForCategories(income: income))
    }

    private func deleteAll() throws {
        for name in ["Transaction", "Category"] {
            for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name)) {
                context.delete(object)
            }
        }
        try context.save()
    }
}
