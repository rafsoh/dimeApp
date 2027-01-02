//
//  AccountsTests.swift
//  dimeTests
//
//  Account changes preserve transactions unless explicitly deleted, and transfers never count as spending or income.
//

import CoreData
@testable import dime
import XCTest

/// Picks the account Insights shows, or none. The app the tests run in can have its Insights page open, which follows
/// the setting a moment later and may first write back the account before. So this waits for the page to catch up.
func setInsightsAccount(_ key: String?, file: StaticString = #filePath, line: UInt = #line) {
    let defaults = UserDefaults(suiteName: CurrencyConverter.appGroup)
    for _ in 0 ..< 10 {
        defaults?.set(key, forKey: InsightsAccountFilter.key)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        if InsightsAccountFilter.selection == key ?? "" { return }
    }
    XCTFail("Insights kept another account", file: file, line: line)
}

final class AccountsTests: XCTestCase {
    private let dataController = DataController.shared
    private var inserted: [NSManagedObject] = []
    private var mainCurrency: String!

    private var context: NSManagedObjectContext {
        dataController.container.viewContext
    }

    /// What the Log shows for one type.
    private static func shown(_ kind: EntryKind, through now: Date) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "date <= %@", now as NSDate), LogFilters.predicate(for: kind)])
    }

    override func setUpWithError() throws {
        mainCurrency = CurrencyConverter.mainCurrency(in: UserDefaults(suiteName: CurrencyConverter.appGroup))
    }

    override func tearDownWithError() throws {
        for object in inserted where !object.isDeleted && object.managedObjectContext != nil {
            context.delete(object)
        }
        inserted = []
        try context.save()
    }

    // MARK: - Helpers

    private func makeAccount(_ name: String) -> Account {
        let account = dataController.addAccount(named: name)
        inserted.append(account)
        return account
    }

    @discardableResult
    private func add(_ amount: Double, income: Bool = false, account: Account? = nil, category: dime.Category? = nil, minutesAgo: Double = 1) -> Transaction {
        let transaction = dataController.insertTransaction(note: "Test", category: category, income: income, amount: amount, currencyCode: mainCurrency, account: account, date: Date.now.addingTimeInterval(-minutesAgo * 60))
        inserted.append(transaction)
        return transaction
    }

    @discardableResult
    private func transfer(_ amount: Double, from: AccountChoice, to: AccountChoice, minutesAgo: Double = 1) -> (outgoing: Transaction, incoming: Transaction) {
        let legs = dataController.saveTransfer(from: from, to: to, amount: amount, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-minutesAgo * 60), note: "")
        inserted.append(legs.outgoing)
        inserted.append(legs.incoming)
        return legs
    }

    private func count(_ predicate: NSPredicate) throws -> Int {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = predicate
        return try context.count(for: request)
    }

    /// Every total a transfer must leave alone.
    private func totals(budget: MainBudget) -> [Double] {
        var values: [Double] = []

        for type in 1 ... 5 {
            values.append(dataController.getLogViewTotalSpent(type: type))
            values.append(dataController.getLogViewTotalIncome(type: type))
            values.append(dataController.getLogViewTotalNet(type: type).value)
            values.append(dataController.getShortcutInsights(type: 1, timeframe: type, optionalIncome: nil, categories: []))
        }

        let calendar = Calendar.current
        let month = calendar.date(from: calendar.dateComponents([.year, .month], from: Date.now))!

        for income in [false, true] {
            values.append(dataController.getInsights(type: 2, date: month, income: income).amount)
            values.append(dataController.results(for: dataController.fetchRequestForWidgetInsights(type: .month, income: income).fetchRequest).total(using: .current()).value)
        }

        let summary = dataController.getInsightsSummary(type: 2, date: month)
        values += [summary.spent, summary.income, summary.net]
        values.append(dataController.budgetLeftover(overallBudget: budget).value)

        return values
    }

    // MARK: - Hidden balances

    func testMainAndTheNewestAccountShowUntilSomeoneChooses() {
        func account(_ name: String, daysAgo: Double, kind: AccountKind = .everyday) -> AccountChoice {
            let account = makeAccount(name)
            account.dateCreated = Date.now.addingTimeInterval(-daysAgo * 86_400)
            account.accountKind = kind
            return .account(account)
        }
        let card = account("Card", daysAgo: 1)
        let savings = account("Savings", daysAgo: 9)
        let trip = account("Trip", daysAgo: 0, kind: .goal)

        func shown(_ choices: [AccountChoice], stored: String? = nil) -> [AccountChoice] {
            HiddenBalances(stored: stored, of: choices).shown(of: choices)
        }
        XCTAssertEqual(shown([.main, card, savings, trip]), [.main, card])
        XCTAssertEqual(shown([.main, trip]), [.main, trip])
        XCTAssertEqual(shown([.main]), [.main])
        // Everything was picked, which isn't the same as nothing picked yet.
        XCTAssertEqual(shown([.main, card, savings, trip], stored: ""), [.main, card, savings, trip])
    }

    func testHidingABalanceOnlyTakesItsLineAway() {
        let savings = AccountChoice.account(makeAccount("Savings"))
        let card = AccountChoice.account(makeAccount("Card"))
        let choices: [AccountChoice] = [.main, savings, card]

        var hidden = HiddenBalances(stored: "", of: choices)
        XCTAssertEqual(hidden.count(of: choices), 0)

        hidden.set(savings, hidden: true)
        hidden.set(.main, hidden: true)
        XCTAssertEqual(hidden.shown(of: choices), [card])

        // As it's read back the next time the app opens.
        hidden = HiddenBalances(stored: hidden.stored, of: choices)
        XCTAssertEqual(hidden.shown(of: choices), [card])
        XCTAssertEqual(hidden.count(of: choices), 2)
        // Savings was deleted.
        XCTAssertEqual(hidden.count(of: [.main, card]), 1)

        hidden.set(savings, hidden: false)
        hidden.set(.main, hidden: false)
        XCTAssertEqual(hidden.shown(of: choices), choices)
    }

    // MARK: - Transfers

    func testTransfersLeaveEveryTotalUnchanged() throws {
        let savings = makeAccount("Savings")
        add(42.5)
        add(1_000, income: true)

        let budget = MainBudget(context: context)
        budget.amount = 500
        budget.type = 3
        budget.startDate = Calendar.current.date(byAdding: .day, value: -3, to: Date.now)
        inserted.append(budget)
        try context.save()

        let before = totals(budget: budget)

        transfer(750, from: .main, to: .account(savings))
        transfer(120, from: .account(savings), to: .main, minutesAgo: 2)

        XCTAssertEqual(totals(budget: budget), before)
    }

    func testATransferIsTwoLegsInTheirAccounts() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(300, from: .main, to: .account(savings))

        XCTAssertEqual(legs.outgoing.transferID, legs.incoming.transferID)
        XCTAssertNotNil(legs.outgoing.transferID)
        XCTAssertFalse(legs.outgoing.income)
        XCTAssertTrue(legs.incoming.income)
        XCTAssertNil(legs.outgoing.account)
        XCTAssertEqual(legs.incoming.account, savings)
        XCTAssertNil(legs.outgoing.category)
        XCTAssertEqual(legs.outgoing.recurringType, 0)
        XCTAssertEqual(legs.outgoing.transferCounterpart, legs.incoming)
        XCTAssertEqual(legs.incoming.transferCounterpart, legs.outgoing)
        XCTAssertEqual(legs.incoming.transferAccounts?.from, .main)
        XCTAssertEqual(legs.incoming.transferAccounts?.to, .account(savings))
        XCTAssertEqual(legs.outgoing.displayTitle, "\(MainAccount.name) → Savings")
    }

    func testShownTransferAccountsMatchTheFetchedOnes() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(300, from: .main, to: .account(savings))
        for leg in [legs.outgoing, legs.incoming] {
            XCTAssertEqual(leg.shownTransferAccounts?.from, .main)
            XCTAssertEqual(leg.shownTransferAccounts?.to, .account(savings))
        }
        XCTAssertNil(add(5).shownTransferAccounts)

        context.delete(legs.incoming)
        try context.save()
        XCTAssertEqual(legs.outgoing.shownTransferAccounts?.from, .main)
        XCTAssertNil(legs.outgoing.shownTransferAccounts?.to)
    }

    func testListsShowATransferOnce() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(300, from: .main, to: .account(savings))
        let request = dataController.fetchRequestForRecentTransactions(type: .day)
        let shown = dataController.results(for: request).oneLegPerTransfer()

        XCTAssertTrue(shown.contains(legs.outgoing))
        XCTAssertFalse(shown.contains(legs.incoming))
    }

    func testLogTypeFiltersSeparateTransfersFromExpensesAndIncome() throws {
        let savings = makeAccount("Savings")
        let expense = add(25)
        let income = add(50, income: true)
        let past = transfer(100, from: .main, to: .account(savings))
        let future = transfer(200, from: .main, to: .account(savings), minutesAgo: -60 * 24 * 30)
        let now = Date.now

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        let fixtures = Set([expense, income, past.outgoing, past.incoming, future.outgoing, future.incoming])

        request.predicate = Self.shown(.expense, through: now)
        XCTAssertEqual(Set(try context.fetch(request)).intersection(fixtures), [expense])

        request.predicate = Self.shown(.income, through: now)
        XCTAssertEqual(Set(try context.fetch(request)).intersection(fixtures), [income])

        request.predicate = Self.shown(.transfer, through: now)
        let transfers = try context.fetch(request).filter { fixtures.contains($0) }
        XCTAssertEqual(Set(transfers), [past.outgoing, past.incoming])
        XCTAssertEqual(transfers.oneLegPerTransfer(), [past.outgoing])
    }

    // An incoming leg whose outgoing one is gone, such as deleted on a device from before transfers, still shows.
    func testATransferMissingItsOutgoingLegStillShows() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(300, from: .main, to: .account(savings))
        context.delete(legs.outgoing)
        try context.save()

        let request = dataController.fetchRequestForRecentTransactions(type: .day)
        let shown = dataController.results(for: request).oneLegPerTransfer()

        XCTAssertTrue(shown.contains(legs.incoming))
    }

    func testDeletingEitherLegDeletesTheTransfer() throws {
        let savings = makeAccount("Savings")
        let first = transfer(80, from: .main, to: .account(savings))
        let id = try XCTUnwrap(first.outgoing.transferID)

        dataController.deleteTransaction(first.incoming)
        XCTAssertEqual(try count(NSPredicate(format: "transferID == %@", id as CVarArg)), 0)

        let second = transfer(80, from: .main, to: .account(savings))
        let secondID = try XCTUnwrap(second.outgoing.transferID)

        dataController.deleteTransaction(second.outgoing)
        XCTAssertEqual(try count(NSPredicate(format: "transferID == %@", secondID as CVarArg)), 0)
    }

    func testEditingAnExpenseIntoATransferKeepsItAndAddsTheOtherLeg() throws {
        let savings = makeAccount("Savings")
        let expense = add(55)
        let id = expense.id

        let legs = dataController.saveTransfer(editing: expense, from: .main, to: .account(savings), amount: 60, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-30), note: "Top up")
        inserted.append(legs.incoming)

        XCTAssertEqual(legs.outgoing, expense)
        XCTAssertEqual(expense.id, id)
        XCTAssertEqual(expense.amount, 60)
        XCTAssertEqual(legs.incoming.amount, 60)
        XCTAssertEqual(legs.incoming.note, "Top up")
        XCTAssertEqual(legs.incoming.account, savings)
    }

    func testEditingALegWhoseOtherHalfIsMissingRecreatesIt() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(90, from: .main, to: .account(savings))
        let id = try XCTUnwrap(legs.outgoing.transferID)
        context.delete(legs.outgoing)
        try context.save()

        let edited = dataController.saveTransfer(editing: legs.incoming, from: .main, to: .account(savings), amount: 95, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-30), note: "")
        inserted.append(edited.outgoing)

        XCTAssertEqual(edited.incoming, legs.incoming)
        XCTAssertEqual(edited.outgoing.transferID, id)
        XCTAssertFalse(edited.outgoing.income)
        XCTAssertNil(edited.outgoing.account)
        XCTAssertEqual(try count(NSPredicate(format: "transferID == %@", id as CVarArg)), 2)
    }

    func testEndingATransferKeepsOneLegAsATransaction() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(70, from: .main, to: .account(savings))

        dataController.endTransfer(keeping: legs.outgoing)
        try context.save()

        XCTAssertNil(legs.outgoing.transferID)
        XCTAssertTrue(legs.incoming.isDeleted || legs.incoming.managedObjectContext == nil)
        XCTAssertFalse(legs.outgoing.isDeleted)
    }

    func testRecurringChargesLeaveTransfersOut() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(10, from: .main, to: .account(savings))
        legs.outgoing.recurringType = 1
        legs.outgoing.recurringCoefficient = 1
        try context.save()

        XCTAssertFalse(dataController.results(for: dataController.fetchRequestForRecurringTransactions()).contains(legs.outgoing))
        XCTAssertTrue(dataController.results(for: dataController.fetchRequestForRecurringTransactions(includingTransfers: true)).contains(legs.outgoing))
    }

    func testRecurringTransfersLogWholeTransfersBetweenTheSameAccounts() throws {
        let savings = makeAccount("Savings")
        let start = Calendar.current.date(byAdding: .day, value: -3, to: Date.now)!
        var occurrences: [Transaction] = []
        let legs = dataController.saveTransfer(from: .main, to: .account(savings), amount: 25, currencyCode: mainCurrency, date: start, note: "Savings (recurring transfer test)", repeatType: 1, repeatCoefficient: 1) { occurrences.append($0) }
        inserted += [legs.outgoing, legs.incoming] + occurrences

        // Three days back, daily: the next three days are logged, each as a transfer with both legs.
        XCTAssertEqual(occurrences.count, 6)
        let byTransfer = Dictionary(grouping: occurrences) { $0.transferID }
        XCTAssertEqual(byTransfer.count, 3)
        for pair in byTransfer.values {
            XCTAssertEqual(pair.count, 2)
            XCTAssertEqual(pair.first { !$0.income }?.accountChoice, .main)
            XCTAssertEqual(pair.first { $0.income }?.accountChoice, .account(savings))
            XCTAssertNil(pair.first?.category)
        }

        // Only the latest occurrence's legs keep repeating.
        XCTAssertEqual(occurrences.filter { $0.recurringType > 0 }.count, 2)
        XCTAssertEqual(legs.outgoing.recurringType, 0)
        XCTAssertEqual(legs.incoming.recurringType, 0)

        // Nothing more is due, so a later pass logs nothing twice.
        dataController.updateRecurringTransactions()
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "note == %@", "Savings (recurring transfer test)")
        XCTAssertEqual(try context.count(for: request), 8)
    }

    func testStoppingARecurringTransferStopsBothLegs() throws {
        let savings = makeAccount("Savings")
        let legs = dataController.saveTransfer(from: .main, to: .account(savings), amount: 5, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-60), note: "", repeatType: 3, repeatCoefficient: 1)
        inserted += [legs.outgoing, legs.incoming]
        XCTAssertEqual(legs.incoming.recurringType, 3)

        dataController.stopRecurring(legs.outgoing)

        XCTAssertEqual(legs.outgoing.recurringType, 0)
        XCTAssertEqual(legs.incoming.recurringType, 0)
    }

    // MARK: - Accounts

    func testDeletingAnAccountMovesEverythingInItToMain() throws {
        let card = makeAccount("Card")
        let spend = add(12, account: card)
        let template = TemplateTransaction(context: context)
        template.id = UUID()
        template.amount = 4
        template.account = card
        inserted.append(template)
        try context.save()

        dataController.deleteAccount(card)

        XCTAssertFalse(spend.isDeleted)
        XCTAssertNotNil(spend.managedObjectContext)
        XCTAssertNil(spend.account)
        XCTAssertEqual(spend.accountChoice, .main)
        XCTAssertFalse(template.isDeleted)
        XCTAssertNil(template.account)
        XCTAssertEqual(try count(NSPredicate(format: "self == %@", spend)), 1)
    }

    // A transfer with Main would be from Main to Main, so it goes with the account. One with another account
    // stays, now from Main, and everything else in the account moves to Main.
    func testDeletingAnAccountRemovesOnlyItsTransfersWithMain() throws {
        let savings = makeAccount("Savings")
        let card = makeAccount("Card")
        let withMain = transfer(100, from: .main, to: .account(savings))
        let withCard = transfer(40, from: .account(savings), to: .account(card))
        let spend = add(12, account: savings)

        XCTAssertEqual(dataController.transfersCollapsing(from: savings, to: .main), [withMain.incoming])

        dataController.deleteAccount(savings)

        XCTAssertNil(withMain.outgoing.managedObjectContext)
        XCTAssertNil(withMain.incoming.managedObjectContext)
        XCTAssertNil(withCard.outgoing.account)
        XCTAssertEqual(withCard.incoming.account, card)
        XCTAssertEqual(withCard.outgoing.transferID, withCard.incoming.transferID)
        XCTAssertNil(spend.account)
        XCTAssertNotNil(spend.managedObjectContext)
    }

    func testMovingADeletedAccountsContentsToAnotherAccount() throws {
        let source = makeAccount("Source")
        let destination = makeAccount("Destination")
        let spend = add(12, account: source)
        let template = try XCTUnwrap(dataController.addQuickAddTemplate(from: spend))
        inserted.append(template)
        let collapsing = transfer(30, from: .account(source), to: .account(destination))
        let remaining = transfer(40, from: .main, to: .account(source))

        dataController.deleteAccount(source, fate: .move(to: .account(destination)))

        XCTAssertTrue(source.isGone)
        XCTAssertEqual(spend.account, destination)
        XCTAssertEqual(template.account, destination)
        XCTAssertTrue(collapsing.outgoing.isGone)
        XCTAssertTrue(collapsing.incoming.isGone)
        XCTAssertFalse(remaining.outgoing.isGone)
        XCTAssertEqual(remaining.incoming.account, destination)
    }

    func testDeletingAnAccountsContentsRemovesBothTransferLegs() throws {
        let source = makeAccount("Source")
        let other = makeAccount("Other")
        let spend = add(12, account: source)
        let unrelated = add(15, account: other)
        let template = try XCTUnwrap(dataController.addQuickAddTemplate(from: spend))
        inserted.append(template)
        let legs = transfer(30, from: .account(other), to: .account(source))

        dataController.deleteAccount(source, fate: .delete)

        XCTAssertTrue(source.isGone)
        XCTAssertTrue(spend.isGone)
        XCTAssertTrue(template.isGone)
        XCTAssertTrue(legs.outgoing.isGone)
        XCTAssertTrue(legs.incoming.isGone)
        XCTAssertEqual(unrelated.account, other)
    }

    // Deleting the contents undoes what they did to every other account, and changes nothing else.
    func testDeletingAnAccountsContentsLeavesTheOtherBalancesRight() throws {
        let source = makeAccount("Source")
        let other = makeAccount("Other")
        let bystander = makeAccount("Bystander")
        source.startingBalance = 500
        other.startingBalance = 200
        bystander.startingBalance = 70
        add(12, account: source)
        add(90, income: true, account: source)
        add(15, account: other)
        add(8, account: bystander)
        transfer(30, from: .account(other), to: .account(source))
        transfer(20, from: .account(source), to: .account(other))
        try context.save()
        func balance(_ account: Account) -> Double { account.balance(using: dataController.currencyConverter).value }
        XCTAssertEqual(balance(source), 588, accuracy: 0.001)
        XCTAssertEqual(balance(other), 175, accuracy: 0.001)
        XCTAssertEqual(balance(bystander), 62, accuracy: 0.001)

        dataController.deleteAccount(source, fate: .delete)

        // 200 less its own 15: both transfers are gone from this side too.
        XCTAssertEqual(balance(other), 185, accuracy: 0.001)
        XCTAssertEqual(balance(bystander), 62, accuracy: 0.001)
    }

    func testMovingADeletedAccountsContentsLeavesTheOtherBalancesRight() throws {
        let source = makeAccount("Source")
        let destination = makeAccount("Destination")
        let bystander = makeAccount("Bystander")
        destination.startingBalance = 200
        add(12, account: source)
        add(90, income: true, account: source)
        transfer(30, from: .account(destination), to: .account(source))
        transfer(20, from: .account(source), to: .account(bystander))
        try context.save()
        func balance(_ account: Account) -> Double { account.balance(using: dataController.currencyConverter).value }

        dataController.deleteAccount(source, fate: .move(to: .account(destination)))

        // It takes on the 12 and the 90, gets its own 30 back, and is now where the 20 came from.
        XCTAssertEqual(balance(destination), 258, accuracy: 0.001)
        XCTAssertEqual(balance(bystander), 20, accuracy: 0.001)
    }

    // What was in a goal before Dime has no transaction to move, so it leaves the total, as the delete sheet says.
    // Everything else stays.
    func testDeletingAGoalDropsOnlyItsStartingBalance() throws {
        let from = makeAccount("From")
        add(900, income: true, account: from)
        let goal = dataController.addGoal(named: "Trip \(UUID().uuidString)", symbol: "airplane", target: 2_000, repeatsMonthly: false, deadline: nil, alreadySaved: 500)
        inserted.append(goal)
        transfer(100, from: .account(from), to: .account(goal))
        try context.save()
        func balance(_ account: Account) -> Double { account.balance(using: dataController.currencyConverter).value }
        let inMain = NSPredicate(format: "account == nil")
        let mainBefore = try count(inMain)
        XCTAssertEqual(balance(from) + balance(goal), 1_400, accuracy: 0.001)

        dataController.deleteAccount(goal)

        XCTAssertEqual(balance(from), 900, accuracy: 0.001)
        XCTAssertEqual(try count(inMain), mainBefore)
    }

    func testDeletingAnAccountNeverCountsAsABulkDeletion() throws {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let previous = defaults?.object(forKey: DataController.lastBulkDeletionKey)
        defer { defaults?.set(previous, forKey: DataController.lastBulkDeletionKey) }
        defaults?.removeObject(forKey: DataController.lastBulkDeletionKey)

        let card = makeAccount("Card")
        for _ in 0 ..< 12 {
            add(1, account: card)
        }
        try context.save()

        dataController.deleteAccount(card)

        XCTAssertNil(defaults?.object(forKey: DataController.lastBulkDeletionKey))
    }

    // Sync can delete an account while a page that picked it is still open.
    func testAnAccountDeletedMeanwhileIsNeitherDeletedAgainNorLinked() throws {
        let savings = makeAccount("Savings")
        dataController.deleteAccount(savings)
        XCTAssertNil(savings.managedObjectContext)

        dataController.deleteAccount(savings)
        dataController.renameAccount(.account(savings), to: "Renamed")

        let legs = transfer(50, from: .main, to: .account(savings))

        XCTAssertNil(legs.outgoing.account)
        XCTAssertNil(legs.incoming.account)
        XCTAssertFalse(context.hasChanges)
    }

    func testNewAccountsGoLastAndMainStaysFirst() throws {
        let first = makeAccount("First")
        let second = makeAccount("Second")

        XCTAssertGreaterThan(second.order, first.order)

        let choices = dataController.accountChoices()
        XCTAssertEqual(choices.first, .main)
        XCTAssertLessThan(try XCTUnwrap(choices.firstIndex(of: .account(first))), try XCTUnwrap(choices.firstIndex(of: .account(second))))
    }

    func testAccountNamesMustBeUniqueIncludingMain() throws {
        let card = makeAccount("Card")

        XCTAssertEqual(dataController.accountNameCheck("  "), .missingName)
        XCTAssertEqual(dataController.accountNameCheck("card"), .duplicateName)
        XCTAssertEqual(dataController.accountNameCheck(MainAccount.name.uppercased()), .duplicateName)
        XCTAssertEqual(dataController.accountNameCheck("Card", editing: .account(card)), .none)
        XCTAssertEqual(dataController.accountNameCheck("Savings"), .none)
    }

    func testRecurringOccurrencesStayInTheirAccount() throws {
        let card = makeAccount("Card")
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -3, to: Date.now)!
        let recurring = dataController.insertTransaction(note: "Gym (accounts test)", category: nil, income: false, amount: 9, currencyCode: mainCurrency, account: card, date: start, repeatType: 1, repeatCoefficient: 1)
        inserted.append(recurring)
        try context.save()

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "note == %@", "Gym (accounts test)")
        let occurrences = try context.fetch(request)
        inserted += occurrences

        XCTAssertGreaterThan(occurrences.count, 1)
        XCTAssertTrue(occurrences.allSatisfy { $0.account == card })
    }

    func testQuickAddTemplatesKeepTheirAccount() throws {
        let card = makeAccount("Card")
        let spend = add(6.5, account: card)
        let template = try XCTUnwrap(dataController.addQuickAddTemplate(from: spend))
        inserted.append(template)

        XCTAssertEqual(template.account, card)

        let logged = dataController.logQuickAddTemplate(template)
        inserted.append(logged)
        XCTAssertEqual(logged.account, card)
    }

    func testLastUsedAccountFallsBackToMainOnceDeleted() throws {
        let card = makeAccount("Card")
        AccountPreferences.record(.account(card))
        XCTAssertEqual(AccountPreferences.lastUsed(among: dataController.accounts()), .account(card))

        dataController.deleteAccount(card)
        XCTAssertEqual(AccountPreferences.lastUsed(among: dataController.accounts()), .main)
    }

    // MARK: - Scopes

    func testScopeStorageIsStable() {
        let scope = AccountScope(keys: ["B", "main", "A"])
        XCTAssertEqual(scope.storage, "A,B,main")
        XCTAssertEqual(AccountScope(storage: scope.storage), scope)
        XCTAssertEqual(AccountScope(storage: nil), .all)
        XCTAssertEqual(AccountScope(storage: ""), .all)
        XCTAssertEqual(AccountScope(storage: " , "), .all)
        XCTAssertNil(AccountScope.all.storage)
    }

    func testBudgetsCountOnlyTheirAccounts() throws {
        let card = makeAccount("Card")
        let cash = makeAccount("Cash")
        add(10)
        add(20, account: card)
        add(40, account: cash)
        transfer(1_000, from: .account(card), to: .account(cash))

        let budget = MainBudget(context: context)
        budget.amount = 100
        budget.type = 3
        budget.startDate = Calendar.current.date(byAdding: .day, value: -2, to: Date.now)
        inserted.append(budget)
        try context.save()

        let everything = 100 - dataController.budgetLeftover(overallBudget: budget).value

        budget.countedAccounts = AccountScope([.account(card)])
        XCTAssertEqual(100 - dataController.budgetLeftover(overallBudget: budget).value, 20, accuracy: 0.0001)

        budget.countedAccounts = AccountScope([.main, .account(cash)])
        XCTAssertEqual(100 - dataController.budgetLeftover(overallBudget: budget).value, everything - 20, accuracy: 0.0001)

        // With every account it counts deleted, the budget counts everything rather than nothing.
        budget.countedAccounts = AccountScope([.account(card)])
        dataController.deleteAccount(card)
        XCTAssertNil(budget.countedAccounts.predicate(in: context))
        XCTAssertEqual(100 - dataController.budgetLeftover(overallBudget: budget).value, everything, accuracy: 0.0001)
    }

    func testDeletedAccountsSpendingCountsWhereMainDoes() throws {
        let card = makeAccount("Card")
        let spend = add(33, account: card)

        let mainOnly = try XCTUnwrap(AccountScope([.main]).predicate(in: context))
        XCTAssertFalse(mainOnly.evaluate(with: spend))

        dataController.deleteAccount(card)
        XCTAssertTrue(mainOnly.evaluate(with: spend))
    }

    // MARK: - Import

    func testExportedTransfersPairUpOnImport() {
        let date = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let rows = [
            ImportedRow(date: date, amount: 50, note: "", categoryName: "", income: false, currencyCode: "EUR", accountName: "Main", isTransferLeg: true),
            ImportedRow(date: date, amount: 12, note: "Lunch", categoryName: "Food", income: false, currencyCode: "EUR", accountName: "Card"),
            ImportedRow(date: date, amount: 50, note: "", categoryName: "", income: true, currencyCode: "EUR", accountName: "Savings", isTransferLeg: true),
            // A lone leg stays an ordinary row.
            ImportedRow(date: date, amount: 7, note: "", categoryName: "", income: true, currencyCode: "EUR", accountName: "Savings", isTransferLeg: true)
        ]

        let pairs = ImportedRow.transferPairs(in: rows)
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.outgoing, 0)
        XCTAssertEqual(pairs.first?.incoming, 2)
    }

    func testExportWritesAccountsAndTransferTypes() throws {
        let savings = makeAccount("Savings")
        let legs = transfer(25, from: .main, to: .account(savings))
        let spend = add(3, account: savings)

        let csv = ExportCSV.text(for: [legs.outgoing, legs.incoming, spend], mainCurrency: mainCurrency)
        let table = try XCTUnwrap(CSVTable.parse(csv))
        let mapping = ColumnMapping.detect(in: table)

        XCTAssertNotNil(mapping[.account])
        let parsed = ImportParseResult.build(table: table, mapping: mapping, dateFormat: ExportCSV.dateFormat)
        XCTAssertEqual(parsed.rows.count, 3)
        XCTAssertEqual(parsed.rows.filter(\.isTransferLeg).count, 2)
        XCTAssertEqual(Set(parsed.rows.map(\.accountName)), [MainAccount.name, "Savings"])
        XCTAssertEqual(ImportedRow.transferPairs(in: parsed.rows).count, 1)
    }

    // MARK: - Icons

    func testEveryIconExistsAndAppearsOnce() {
        XCTAssertEqual(Set(AccountIcons.all).count, AccountIcons.all.count)
        XCTAssertTrue(AccountIcons.all.contains(AccountIcons.defaultSymbol))

        for symbol in AccountIcons.all {
            XCTAssertEqual(AccountIcons.displayable(symbol), symbol, "\(symbol) isn't an SF Symbol here")
        }
    }

    func testIconsAreGuessedFromNames() {
        XCTAssertEqual(AccountIcons.guess(for: "Amex Gold"), "creditcard")
        XCTAssertEqual(AccountIcons.guess(for: "Gift card"), "giftcard")
        XCTAssertEqual(AccountIcons.guess(for: "Rainy day fund"), "umbrella")
        XCTAssertEqual(AccountIcons.guess(for: "Brokerage"), "chart.line.uptrend.xyaxis")
        XCTAssertEqual(AccountIcons.guess(for: "Joint account"), "person.2")
        // Whole words: a card isn't a car.
        XCTAssertEqual(AccountIcons.guess(for: "Car loan"), "car")
        XCTAssertEqual(AccountIcons.guess(for: "Wallet"), AccountIcons.defaultSymbol)
        XCTAssertTrue(AccountIcons.all.contains(AccountIcons.guess(for: "Anything at all")))
    }

    func testAccountsKeepThePickedIconAndGuessOneOtherwise() throws {
        let picked = dataController.addAccount(named: "Travel", symbol: "globe")
        inserted.append(picked)
        let guessed = makeAccount("Holiday")

        XCTAssertEqual(picked.wrappedSymbol, "globe")
        XCTAssertEqual(guessed.wrappedSymbol, "airplane")

        dataController.renameAccount(.account(picked), to: "Trips", symbol: "airplane")
        XCTAssertEqual(picked.wrappedName, "Trips")
        XCTAssertEqual(picked.wrappedSymbol, "airplane")

        // An account without one, such as from before icons, still has an icon.
        guessed.symbol = nil
        XCTAssertEqual(guessed.wrappedSymbol, "airplane")
    }

    // MARK: - Import

    func testImportListsAccountNamesOnceEachMostUsedFirst() {
        let date = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let rows = [
            ImportedRow(date: date, amount: 1, note: "", categoryName: "Food", income: false, accountName: "Card"),
            ImportedRow(date: date, amount: 2, note: "", categoryName: "Food", income: false, accountName: " cash "),
            ImportedRow(date: date, amount: 3, note: "", categoryName: "Food", income: false, accountName: "CARD"),
            ImportedRow(date: date, amount: 4, note: "", categoryName: "Food", income: false, accountName: "")
        ]

        let names = ImportParseResult(rows: rows, skipped: [:]).accountNames

        XCTAssertEqual(names.map(\.name), ["Card", "cash", ""])
        XCTAssertEqual(names.map(\.count), [2, 1, 1])
    }

    // Transfers take no category, so linking categories leaves them out; a lone leg is an ordinary row and stays.
    func testImportedTransfersAreLeftOutOfCategories() {
        let date = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let rows = [
            ImportedRow(date: date, amount: 50, note: "", categoryName: "", income: false, accountName: "Main", isTransferLeg: true),
            ImportedRow(date: date, amount: 50, note: "", categoryName: "", income: true, accountName: "Savings", isTransferLeg: true),
            ImportedRow(date: date, amount: 12, note: "Lunch", categoryName: "Food", income: false, accountName: "Card"),
            ImportedRow(date: date, amount: 7, note: "", categoryName: "", income: true, accountName: "Savings", isTransferLeg: true)
        ]

        let parsed = ImportParseResult(rows: rows, skipped: [:])

        XCTAssertEqual(parsed.pairedTransferRows, [0, 1])
        XCTAssertEqual(parsed.categoryKeys.map(\.key.name), ["Food", ""])
        XCTAssertEqual(parsed.categoryKeys.map(\.count), [1, 1])
    }

    // Shortcuts' New Transaction saves on a background context (DIME-IOS-Y); the app must see it in Main.
    @MainActor
    func testShortcutTransactionsAreSavedInTheBackgroundAndSeenInMain() async throws {
        guard #available(iOS 16, *) else { throw XCTSkip("Shortcuts actions need iOS 16.") }

        let category = dime.Category(context: context)
        category.id = UUID()
        category.name = "Shortcut test"
        category.emoji = "⚡️"
        inserted.append(category)
        try context.save()

        let objectID = try await dataController.newTransactionInBackground(note: "", categoryID: category.objectID, income: false, amount: 12.5, currencyCode: mainCurrency, repeatType: 2)
        let transaction = try XCTUnwrap(try context.existingObject(with: objectID) as? Transaction)
        inserted.append(transaction)

        XCTAssertFalse(objectID.isTemporaryID)
        XCTAssertEqual(transaction.amount, 12.5)
        XCTAssertEqual(transaction.currencyCode, mainCurrency)
        XCTAssertEqual(transaction.category, category)
        // An empty note stays empty; the title shows the category's name, so it follows a rename.
        XCTAssertEqual(transaction.note, "")
        XCTAssertEqual(transaction.displayTitle, "Shortcut test")
        XCTAssertNil(transaction.account)
        XCTAssertEqual(transaction.recurringType, 2)
        XCTAssertTrue(transaction.onceRecurring)
        XCTAssertNotNil(transaction.id)
    }

    // Shortcuts can pick the account; one deleted before the save lands is Main, like any account deleted meanwhile.
    @MainActor
    func testShortcutTransactionsGoIntoTheirAccount() async throws {
        guard #available(iOS 16, *) else { throw XCTSkip("Shortcuts actions need iOS 16.") }

        let card = makeAccount("Shortcut card")
        let objectID = try await dataController.newTransactionInBackground(note: "Coffee", categoryID: nil, income: false, amount: 4, currencyCode: mainCurrency, accountID: card.objectID, repeatType: 0)
        let transaction = try XCTUnwrap(try context.existingObject(with: objectID) as? Transaction)
        inserted.append(transaction)

        XCTAssertEqual(transaction.account, card)

        let gone = makeAccount("Shortcut gone")
        let goneID = gone.objectID
        dataController.deleteAccount(gone)

        let laterID = try await dataController.newTransactionInBackground(note: "Lunch", categoryID: nil, income: false, amount: 9, currencyCode: mainCurrency, accountID: goneID, repeatType: 0)
        let later = try XCTUnwrap(try context.existingObject(with: laterID) as? Transaction)
        inserted.append(later)

        XCTAssertNil(later.account)
    }

    @MainActor
    func testShortcutAccountsAreMainAndEveryAccount() async throws {
        guard #available(iOS 16, *) else { throw XCTSkip("Shortcuts actions need iOS 16.") }

        let savings = makeAccount("Shortcut savings")
        let query = AccountQuery()

        let suggested = try await query.suggestedEntities().map(\.id)
        XCTAssertEqual(suggested.first, MainAccount.key)
        XCTAssertTrue(suggested.contains(savings.key))

        let matched = try await query.entities(matching: "shortcut sav").map(\.id)
        XCTAssertEqual(matched, [savings.key])

        let key = savings.key
        dataController.deleteAccount(savings)
        let resolved = try await query.entities(for: [MainAccount.key, key]).map(\.id)
        XCTAssertEqual(resolved, [MainAccount.key])
    }

    func testShortcutInsightsCountOnlyTheirAccounts() throws {
        let card = makeAccount("Insights card")
        let everythingBefore = dataController.shortcutInsightsTotal(type: 3, timeframe: 5, optionalIncome: false, categories: []).value

        add(10, account: card)
        add(5)
        transfer(100, from: .main, to: .account(card))
        try context.save()

        let cardOnly = AccountScope(keys: [card.key]).predicate(in: context)
        XCTAssertEqual(dataController.shortcutInsightsTotal(type: 3, timeframe: 5, optionalIncome: false, categories: [], accounts: cardOnly).value, 10, accuracy: 0.001)

        let everything = dataController.shortcutInsightsTotal(type: 3, timeframe: 5, optionalIncome: false, categories: []).value
        XCTAssertEqual(everything - everythingBefore, 15, accuracy: 0.001)
    }

    // MARK: - Balances

    func testBalancesCountEachAccountAndTransfersOnlyMoveMoney() throws {
        let before = dataController.accountBalancesSummary(type: 5, in: context)
        let beforeThisYear = dataController.accountBalancesSummary(type: 4, in: context)

        let savings = makeAccount("Balances savings")
        let card = makeAccount("Balances card")

        add(100, income: true)
        add(40, account: card)
        // Logged more than a year ago: in the balance, but not in this year's change.
        add(10, account: card, minutesAgo: 60 * 24 * 800)
        transfer(30, from: .main, to: .account(savings))
        // Upcoming: not in any balance yet.
        add(500, income: true, account: savings, minutesAgo: -60 * 24)
        try context.save()

        let after = dataController.accountBalancesSummary(type: 5, in: context)

        XCTAssertEqual(after.total.value - before.total.value, 50, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .main).value - before.balance(of: .main).value, 70, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(savings)).value, 30, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(card)).value, -50, accuracy: 0.001)

        let thisYear = dataController.accountBalancesSummary(type: 4, in: context)

        XCTAssertEqual(thisYear.totalChange.value - beforeThisYear.totalChange.value, 60, accuracy: 0.001)
        XCTAssertEqual(thisYear.change(of: .account(savings)).value, 30, accuracy: 0.001)
        XCTAssertEqual(thisYear.change(of: .account(card)).value, -40, accuracy: 0.001)
        XCTAssertEqual(thisYear.balance(of: .account(card)).value, -50, accuracy: 0.001)
    }

    func testAnAccountWithNothingLoggedHasAZeroBalance() {
        let empty = makeAccount("Balances empty")
        let summary = dataController.accountBalancesSummary(type: 5, in: context)

        XCTAssertEqual(summary.balance(of: .account(empty)).value, 0)
        XCTAssertEqual(summary.change(of: .account(empty)).value, 0)
    }

    // MARK: - Accounts in their own currency

    /// One rate until a day ago and another since, for any currency but the main one, which is the pivot here.
    private struct ChangingRates: ExchangeRateProviding {
        let mainCurrency: String
        let change = Date.now.addingTimeInterval(-86_400)

        func unitsPerDollar(of currencyCode: String, on date: Date) -> Double? {
            currencyCode == mainCurrency ? 1 : (date < change ? 2 : 4)
        }
    }

    private var foreignCurrency: String {
        mainCurrency == "EUR" ? "JPY" : "EUR"
    }

    func testAForeignAccountsBalanceIsInItsOwnCurrencyAndCountsAtTodaysRate() throws {
        let converter = CurrencyConverter(mainCurrency: mainCurrency, rates: ChangingRates(mainCurrency: mainCurrency))
        let before = dataController.accountBalancesSummary(type: 5, in: context, using: converter)

        let travel = makeAccount("Balances travel")
        travel.currencyCode = foreignCurrency
        let twoDaysAgo = 60.0 * 24 * 2
        let income = dataController.insertTransaction(note: "Test", category: nil, income: true, amount: 100, currencyCode: foreignCurrency, account: travel, date: Date.now.addingTimeInterval(-twoDaysAgo * 60))
        inserted.append(income)
        // 10 in the main currency was 20 in the account's two days ago.
        add(10, account: travel, minutesAgo: twoDaysAgo)
        try context.save()

        let after = dataController.accountBalancesSummary(type: 5, in: context, using: converter)

        XCTAssertEqual(after.currencies.foreignCurrency(of: travel.key), foreignCurrency)
        XCTAssertEqual(after.balance(of: .account(travel)).value, 80, accuracy: 0.001)
        XCTAssertEqual(after.change(of: .account(travel)).value, 80, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .main).value, before.balance(of: .main).value, accuracy: 0.001)
        // 80 in the account's currency is a quarter of that in the main currency today.
        XCTAssertEqual(after.total.value - before.total.value, 20, accuracy: 0.001)
        XCTAssertEqual(after.totalChange.value - before.totalChange.value, 20, accuracy: 0.001)

        let balances = try XCTUnwrap(dataController.accountBalancesSummary(type: 5, in: context, using: converter).balances[travel.key])
        XCTAssertEqual(balances.value, 80, accuracy: 0.001)
    }

    func testAnAccountWithoutACurrencyIsInTheMainCurrency() throws {
        let card = makeAccount("Currency card")
        XCTAssertNil(card.currencyCode)
        XCTAssertEqual(card.currency(mainCurrency: "sgd"), "SGD")
        XCTAssertEqual(AccountChoice.main.currency(mainCurrency: "sgd"), "SGD")

        card.currencyCode = " jpy "
        XCTAssertEqual(card.currency(mainCurrency: "SGD"), "JPY")
        XCTAssertEqual(AccountChoice.account(card).currency(mainCurrency: "SGD"), "JPY")
        XCTAssertEqual(AccountCurrencies.load(in: context, mainCurrency: "SGD").foreignCurrency(of: card.key), "JPY")
        XCTAssertNil(AccountCurrencies.load(in: context, mainCurrency: "JPY").foreignCurrency(of: card.key))
        try context.save()
    }

    func testNewTransactionsInAForeignAccountUseItsCurrency() throws {
        let travel = makeAccount("Currency travel")
        travel.currencyCode = foreignCurrency

        XCTAssertEqual(dataController.currencyForNewTransaction(in: .account(travel)), foreignCurrency)
        XCTAssertEqual(dataController.currencyForNewEntry(in: .account(travel)), foreignCurrency)
        XCTAssertEqual(dataController.currencyForNewTransaction(in: .main), mainCurrency)

        let spend = dataController.insertTransaction(note: "Test", category: nil, income: false, amount: 5, account: travel, date: .now)
        inserted.append(spend)
        XCTAssertEqual(spend.currencyCode, foreignCurrency)
        try context.save()
    }

    /// With every account in the main currency, the net worth adds up exactly as it did before accounts had currencies.
    func testWithoutForeignAccountsHeldTotalsAreTheUsualTotals() throws {
        let card = makeAccount("Currency plain card")
        add(12.34, account: card)
        add(0.1, income: true)
        add(0.2, income: true, account: card)
        try context.save()

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        let transactions = dataController.results(for: request)
        let converter = dataController.currencyConverter
        let held = transactions.heldTotal(using: converter, currencies: AccountCurrencies())
        let usual = transactions.total(using: converter, signed: true)
        XCTAssertEqual(held.value.bitPattern, usual.value.bitPattern)
        XCTAssertEqual(held.report, usual.report)
    }

    /// Puts rates in the shared store, which Insights reads, with one unit of the main currency worth a quarter of
    /// `code` on each of `dates`. Returns what puts the store back as it was.
    private func cacheRates(of code: String, on dates: [Date]) throws -> () -> Void {
        let store = ExchangeRateStore.shared
        let original = store.snapshot
        let interval = store.changeCheckInterval

        func load(_ cache: ExchangeRateCache) throws {
            store.removeAll()
            guard cache != ExchangeRateCache() else { return }
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(cache).write(to: store.fileURL, options: .atomic)
            store.changeCheckInterval = 0
            store.reloadIfChanged()
            store.changeCheckInterval = interval
        }

        var cache = original
        for date in dates {
            let day = RateDay(date: date, calendar: store.calendar).string
            var rates = cache.days[day] ?? DayRates(source: .currencyAPI, unitsPerDollar: [:])
            let main = mainCurrency.uppercased() == CurrencyConverter.pivotCurrency ? 1 : rates.unitsPerDollar[mainCurrency.uppercased()] ?? 1
            rates.unitsPerDollar[mainCurrency.uppercased()] = main
            rates.unitsPerDollar[code] = main / 4
            cache.days[day] = rates
        }
        try load(cache)
        return { try? load(original) }
    }

    /// Insights for one account is in that account's currency throughout, as its balance is: the income and spending
    /// totals, their bars, the categories and the totals in the sheets it opens.
    @MainActor
    func testInsightsOfAnAccountFollowItsCurrency() throws {
        let code = "ZZX"
        let calendar = Calendar(identifier: .gregorian)
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 6, day: 11, hour: 12)))
        func period(_ type: Int) -> InsightsPeriod {
            InsightsPeriod(type: type, start: InsightsPeriod.start(containing: day, type: type, firstDayOfMonth: monthStartDaySetting()))
        }
        let periods = [1, 2, 3, InsightsPeriod.quarterType].map(period)
        let earlier = periods.map { $0.shifted(by: -1).start.addingTimeInterval(12 * 3600) }
        let restoreRates = try cacheRates(of: code, on: [day] + earlier)
        defer { restoreRates() }

        let selected = UserDefaults(suiteName: CurrencyConverter.appGroup)?.string(forKey: InsightsAccountFilter.key)
        defer {
            setInsightsAccount(selected)
            InsightsFilter.current = LogFilters()
        }

        let formatter = InsightsFormatter(layout: CurrencyLayout.of(code), showCents: true)

        for (period, before) in zip(periods, earlier) {
            let name = "period type \(period.type)"
            let savings = makeAccount("Insights savings \(period.type)")
            @discardableResult
            func log(_ amount: Double, income: Bool = true, in currency: String? = nil, on date: Date = day) -> Transaction {
                let transaction = dataController.insertTransaction(note: "Test", category: nil, income: income, amount: amount, currencyCode: currency ?? mainCurrency, account: savings, date: date)
                inserted.append(transaction)
                return transaction
            }
            // In the main currency 400 + 400 came in and 200 went out; in the account's, 100 + 100 and 50.
            let earned = log(400)
            let earnedAbroad = log(100, in: code)
            log(200, income: false)
            // Half as much in the period before.
            log(400, on: before)
            log(100, income: false, on: before)
            try context.save()

            setInsightsAccount(savings.key)
            func dashboard() -> InsightsDashboardData {
                InsightsDashboardData(period: period, dataController: dataController, incomeTracking: true, firstDay: before, selection: .account(savings))
            }

            XCTAssertEqual(dashboard().income, 800, accuracy: 0.001, name)

            savings.currencyCode = code
            try context.save()

            let data = dashboard()
            let income = try XCTUnwrap(data.incomeSide)
            XCTAssertEqual(data.income, 200, accuracy: 0.001, name)
            XCTAssertEqual(data.spent, 50, accuracy: 0.001, name)
            XCTAssertEqual(income.buckets.reduce(0) { $0 + $1.value }, 200, accuracy: 0.001, name)
            XCTAssertEqual(income.categories.reduce(0) { $0 + $1.amount }, 200, accuracy: 0.001, name)
            XCTAssertEqual(data.spentSide.categories.reduce(0) { $0 + $1.amount }, 50, accuracy: 0.001, name)
            XCTAssertEqual(income.previous, 100, accuracy: 0.001, name)
            XCTAssertEqual(try XCTUnwrap(income.change), 1, accuracy: 0.001, name)
            XCTAssertEqual(try XCTUnwrap(data.spentSide.change), 1, accuracy: 0.001, name)
            XCTAssertEqual(income.amountReport.convertedCount, 1, name)
            // The balance moved by what came in less what went out, in the same currency.
            XCTAssertEqual(data.overview.endBalance - data.overview.startBalance, 150, accuracy: 0.001, name)
            XCTAssertEqual(data.net, 150, accuracy: 0.001, name)

            XCTAssertEqual(insightsCategoryChange(dataController, period: period, slice: .uncategorised(income: true), amount: 200), 100, name)
            XCTAssertEqual(insightsAccountChange(dataController, period: period, account: .account(savings), amount: 50), 100, name)
            XCTAssertEqual(InsightsTallyList(title: "", items: [earnedAbroad], formatter: formatter).totalText, formatter.string(100), name)

            // Filtered to a category, which adds up on its own.
            InsightsFilter.current.base.categories = [.uncategorised]
            let narrowed = dashboard()
            InsightsFilter.current = LogFilters()
            XCTAssertTrue(narrowed.isNarrowed, name)
            XCTAssertEqual(narrowed.income, 200, accuracy: 0.001, name)
            XCTAssertEqual(narrowed.incomeSide?.categories.reduce(0) { $0 + $1.amount } ?? 0, 200, accuracy: 0.001, name)

            // Nothing stored changed.
            XCTAssertEqual(earned.amount, 400)
            XCTAssertEqual(earned.currencyCode, mainCurrency)
        }

        // Across every account Insights stays in the main currency.
        setInsightsAccount("")
        let everywhere = InsightsSeries.make(dataController, period: periods[0], income: true, accounts: nil)
        XCTAssertEqual(everywhere.amount, dataController.getInsights(type: 1, date: periods[0].start, income: true).amount)
        XCTAssertGreaterThanOrEqual(everywhere.amount, 3_200)
    }

    // MARK: - Balance adjustments

    @discardableResult
    private func adjust(_ difference: Double, in account: AccountChoice, minutesAgo: Double = 1, note: String = "") -> Transaction {
        let adjustment = dataController.saveBalanceAdjustment(in: account, difference: difference, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-minutesAgo * 60), note: note)
        inserted.append(adjustment)
        return adjustment
    }

    func testBalanceAdjustmentsLeaveEveryTotalUnchanged() throws {
        let card = makeAccount("Adjusted card")
        add(42.5)
        add(1_000, income: true)

        let budget = MainBudget(context: context)
        budget.amount = 500
        budget.type = 3
        budget.startDate = Calendar.current.date(byAdding: .day, value: -3, to: Date.now)
        inserted.append(budget)
        try context.save()

        let before = totals(budget: budget)

        adjust(-44.5, in: .main)
        adjust(250, in: .account(card), minutesAgo: 2)

        XCTAssertEqual(totals(budget: budget), before)
    }

    func testABalanceAdjustmentMovesOnlyItsAccountsBalance() throws {
        let card = makeAccount("Adjustment balances card")
        add(100, income: true, account: card)
        try context.save()

        let before = dataController.accountBalancesSummary(type: 5, in: context)

        let lower = adjust(-44.5, in: .account(card))
        // Backdated, as when setting what an account held before Dime knew of it.
        adjust(20, in: .main, minutesAgo: 60 * 24 * 40)

        let after = dataController.accountBalancesSummary(type: 5, in: context)

        XCTAssertEqual(after.balance(of: .account(card)).value, 55.5, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .main).value - before.balance(of: .main).value, 20, accuracy: 0.001)
        XCTAssertEqual(after.total.value - before.total.value, -24.5, accuracy: 0.001)

        XCTAssertTrue(lower.isBalanceAdjustment)
        XCTAssertTrue(lower.isTransfer)
        XCTAssertFalse(lower.isTransferBetweenAccounts)
        XCTAssertFalse(lower.income)
        XCTAssertEqual(lower.amount, 44.5)
        XCTAssertEqual(lower.signedAdjustment, -44.5)
        XCTAssertEqual(lower.account, card)
        XCTAssertNil(lower.category)
        XCTAssertNil(lower.transferCounterpart)
        XCTAssertNil(lower.transferAccounts)
        XCTAssertEqual(lower.displayTitle, String(localized: "Balance adjustment"))
    }

    func testTransfersAreNeverBalanceAdjustments() throws {
        let savings = makeAccount("Adjustment savings")
        let legs = transfer(30, from: .main, to: .account(savings))
        let expense = add(5)

        XCTAssertFalse(legs.outgoing.isBalanceAdjustment)
        XCTAssertFalse(legs.incoming.isBalanceAdjustment)
        XCTAssertFalse(expense.isBalanceAdjustment)

        let adjustment = adjust(12, in: .main)
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        let fixtures = Set([legs.outgoing, legs.incoming, expense, adjustment])

        request.predicate = BalanceAdjustmentPredicate.only
        XCTAssertEqual(Set(try context.fetch(request)).intersection(fixtures), [adjustment])

        request.predicate = BalanceAdjustmentPredicate.excluded
        XCTAssertEqual(Set(try context.fetch(request)).intersection(fixtures), [legs.outgoing, legs.incoming, expense])

        // The log's Transfer filter and the widgets' recent list leave it out.
        request.predicate = Self.shown(.transfer, through: .now)
        XCTAssertFalse(try context.fetch(request).contains(adjustment))

        let recent = dataController.results(for: dataController.fetchRequestForRecentTransactionsWithCount(type: .day, count: 50))
        XCTAssertFalse(recent.contains(adjustment))
        XCTAssertTrue(recent.contains(expense))
    }

    func testEditingAnAdjustmentChangesItsDifferenceAndDeletingItUndoesIt() throws {
        let card = makeAccount("Adjustment edit card")
        add(10, account: card)
        try context.save()

        let adjustment = adjust(60, in: .account(card), note: "Bank sync")
        XCTAssertEqual(dataController.accountBalancesSummary(type: 5, in: context).balance(of: .account(card)).value, 50, accuracy: 0.001)

        dataController.saveBalanceAdjustment(editing: adjustment, in: .account(card), difference: -15, currencyCode: mainCurrency, date: adjustment.wrappedDate, note: "Fees")
        XCTAssertTrue(adjustment.isBalanceAdjustment)
        XCTAssertFalse(adjustment.income)
        XCTAssertEqual(adjustment.amount, 15)
        XCTAssertEqual(adjustment.wrappedNote, "Fees")
        XCTAssertEqual(dataController.accountBalancesSummary(type: 5, in: context).balance(of: .account(card)).value, -25, accuracy: 0.001)

        dataController.deleteTransaction(adjustment)
        XCTAssertEqual(dataController.accountBalancesSummary(type: 5, in: context).balance(of: .account(card)).value, -10, accuracy: 0.001)
    }

    func testAdjustmentsExportAndImportAsAdjustments() throws {
        let card = makeAccount("Adjustment export card")
        let up = adjust(42.8, in: .account(card), note: "Interest")
        let down = adjust(-3, in: .main)
        let spend = add(3, account: card)

        let csv = ExportCSV.text(for: [up, down, spend], mainCurrency: mainCurrency)
        XCTAssertTrue(csv.contains(",\(CSVExport.adjustmentInType),"))
        XCTAssertTrue(csv.contains(",\(CSVExport.adjustmentOutType),"))

        let table = try XCTUnwrap(CSVTable.parse(csv))
        let parsed = ImportParseResult.build(table: table, mapping: ColumnMapping.detect(in: table), dateFormat: ExportCSV.dateFormat)

        XCTAssertEqual(parsed.rows.count, 3)
        let adjustments = parsed.rows.filter(\.isBalanceAdjustment)
        XCTAssertEqual(adjustments.count, 2)
        XCTAssertEqual(Set(adjustments.compactMap(\.income)), [true, false])
        XCTAssertTrue(adjustments.allSatisfy { !$0.isTransferLeg && $0.categoryName.isEmpty })
        // Only the expense has a category to match.
        XCTAssertEqual(parsed.categoryKeys.count, 1)
    }
}
