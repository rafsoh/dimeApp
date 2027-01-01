//
//  GoalsTests.swift
//  dimeTests
//
//  Goals and debts are accounts. Putting money in or paying off is a transfer, so it never counts as spending or
//  income; spending from a goal counts as spending but not against a budget; a payment towards a debt with a
//  rate pays that month's interest first.
//

import CoreData
@testable import dime
import XCTest

final class GoalsTests: XCTestCase {
    private let dataController = DataController.shared
    private var inserted: [NSManagedObject] = []
    private var mainCurrency: String!

    private var context: NSManagedObjectContext {
        dataController.container.viewContext
    }

    private var converter: CurrencyConverter {
        dataController.currencyConverter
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

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func goal(target: Double = 3_000, alreadySaved: Double = 0) -> Account {
        let account = dataController.addGoal(named: "Trip \(UUID().uuidString.prefix(6))", symbol: "airplane", target: target, repeatsMonthly: false, deadline: nil, alreadySaved: alreadySaved)
        inserted.append(account)
        return account
    }

    private func debt(owed: Double, rate: Double = 0, payment: Double = 0) -> Account {
        let account = dataController.addDebt(named: "Loan \(UUID().uuidString.prefix(6))", symbol: "car", owed: owed, yearlyRate: rate, payment: payment)
        inserted.append(account)
        return account
    }

    @discardableResult
    private func spend(_ amount: Double, in account: Account?) -> Transaction {
        let transaction = dataController.insertTransaction(note: "Test", category: nil, income: false, amount: amount, currencyCode: mainCurrency, account: account, date: Date.now.addingTimeInterval(-60))
        inserted.append(transaction)
        try? context.save()
        return transaction
    }

    @discardableResult
    private func transfer(_ amount: Double, from: AccountChoice, to: AccountChoice) -> (outgoing: Transaction, incoming: Transaction) {
        let legs = dataController.saveTransfer(from: from, to: to, amount: amount, currencyCode: mainCurrency, date: Date.now.addingTimeInterval(-60), note: "")
        inserted.append(legs.outgoing)
        inserted.append(legs.incoming)
        return legs
    }

    // MARK: - Goal maths

    func testPerMonthCountsTheMonthsUntilTheDeadline() {
        let progress = GoalProgress(saved: 500, target: 3_000, deadline: date(2027, 6, 1), repeatsMonthly: false, savedThisMonth: 0, now: date(2026, 11, 28))

        XCTAssertEqual(progress.monthsLeft, 7)
        XCTAssertEqual(try XCTUnwrap(progress.perMonth), 2_500 / 7, accuracy: 0.0001)
        XCTAssertEqual(progress.share, 500 / 3_000, accuracy: 0.0001)
        XCTAssertFalse(progress.isReached)
        XCTAssertFalse(progress.isOverdue)
    }

    func testADeadlineThisMonthLeavesOneMonth() {
        let progress = GoalProgress(saved: 0, target: 300, deadline: date(2026, 11, 30), repeatsMonthly: false, savedThisMonth: 0, now: date(2026, 11, 28))

        XCTAssertEqual(progress.monthsLeft, 1)
        XCTAssertEqual(progress.perMonth, 300)
    }

    func testAPassedDeadlineIsOverdueWithNoMonthlyAmount() {
        let progress = GoalProgress(saved: 100, target: 300, deadline: date(2026, 10, 1), repeatsMonthly: false, savedThisMonth: 0, now: date(2026, 11, 28))

        XCTAssertNil(progress.monthsLeft)
        XCTAssertNil(progress.perMonth)
        XCTAssertTrue(progress.isOverdue)
        XCTAssertEqual(progress.remaining, 200)
    }

    func testTheDeadlineDayItselfIsStillInTime() {
        let deadline = date(2026, 11, 28)
        let progress = GoalProgress(saved: 100, target: 300, deadline: deadline, repeatsMonthly: false, savedThisMonth: 0, now: deadline.addingTimeInterval(11 * 60 * 60))

        XCTAssertFalse(progress.isOverdue)
        XCTAssertEqual(progress.monthsLeft, 1)
        XCTAssertEqual(progress.perMonth, 200)

        let dayAfter = GoalProgress(saved: 100, target: 300, deadline: deadline, repeatsMonthly: false, savedThisMonth: 0, now: deadline.addingTimeInterval(13 * 60 * 60))
        XCTAssertTrue(dayAfter.isOverdue)
        XCTAssertNil(dayAfter.monthsLeft)
    }

    func testAReachedGoalStaysFullAndNeedsNothingMore() {
        let progress = GoalProgress(saved: 3_200, target: 3_000, deadline: date(2027, 6, 1), repeatsMonthly: false, savedThisMonth: 0, now: date(2026, 11, 28))

        XCTAssertTrue(progress.isReached)
        XCTAssertEqual(progress.share, 1)
        XCTAssertEqual(progress.remaining, 0)
        XCTAssertNil(progress.perMonth)
        XCTAssertFalse(progress.isOverdue)
    }

    func testAMonthlyGoalFillsWithThisMonthOnly() {
        let progress = GoalProgress(saved: 2_400, target: 300, deadline: nil, repeatsMonthly: true, savedThisMonth: 150, now: date(2026, 11, 28))

        XCTAssertEqual(progress.share, 0.5, accuracy: 0.0001)
        XCTAssertEqual(progress.remaining, 150)
        XCTAssertFalse(progress.isReached)
        XCTAssertNil(progress.monthsLeft)
    }

    /// The reminder picker offers only days a reminder can be kept on. The last day of the month would remove it.
    func testTheReminderPickerOffersOnlyDaysThatAreKept() {
        let trip = goal()
        defer { SavingsReminders.set(nil, for: trip) }
        let grid = BudgetDayGrid(selection: .constant(15), title: { "\($0)" }, onPick: {})
        XCTAssertTrue(grid.offersLastDay)
        XCTAssertFalse(grid.withoutLastDay().offersLastDay)

        for day in [1, 15, 28] {
            SavingsReminders.set(day, for: trip)
            XCTAssertEqual(SavingsReminders.day(for: trip), day)
        }
        SavingsReminders.set(lastDayOfMonthStartDay, for: trip)
        XCTAssertNil(SavingsReminders.day(for: trip))
    }

    // MARK: - Debt maths

    func testWithoutInterestPaymentsDivideTheDebt() throws {
        let projection = try XCTUnwrap(DebtProjection.make(owed: 1_000, yearlyRate: 0, payment: 300))

        XCTAssertEqual(projection.months, 4)
        XCTAssertEqual(projection.interest, 0)
    }

    func testInterestLengthensTheDebt() throws {
        let projection = try XCTUnwrap(DebtProjection.make(owed: 6_900, yearlyRate: 6.9, payment: 310))
        let withoutInterest = try XCTUnwrap(DebtProjection.make(owed: 6_900, yearlyRate: 0, payment: 310))

        XCTAssertEqual(projection.months, 24)
        XCTAssertGreaterThan(projection.months, withoutInterest.months)
        XCTAssertEqual(projection.interest, 510, accuracy: 30)
    }

    func testAPaymentBelowTheInterestNeverEnds() {
        XCTAssertNil(DebtProjection.make(owed: 10_000, yearlyRate: 24, payment: 200))
        XCTAssertNil(DebtProjection.make(owed: 1_000, yearlyRate: 5, payment: 0))
    }

    func testNothingOwedIsAlreadyPaidOff() {
        XCTAssertEqual(DebtProjection.make(owed: 0, yearlyRate: 5, payment: 0), DebtProjection(months: 0, interest: 0))
    }

    func testMonthlyInterestIsToTheCent() {
        XCTAssertEqual(DebtProjection.monthlyInterest(owed: 6_900, yearlyRate: 6.9), 39.68)
        XCTAssertEqual(DebtProjection.monthlyInterest(owed: 6_900, yearlyRate: 0), 0)
    }

    func testPaidShareFollowsWhatWasBorrowed() {
        let status = DebtStatus(owed: 6_900, borrowed: 12_000, yearlyRate: 0, payment: 0)
        XCTAssertEqual(status.paidShare, 5_100 / 12_000, accuracy: 0.0001)
        XCTAssertFalse(status.isPaidOff)
        XCTAssertTrue(DebtStatus(owed: 0, borrowed: 12_000, yearlyRate: 0, payment: 0).isPaidOff)
    }

    // MARK: - Goals in the store

    func testAGoalsBalanceIsWhatWasSavedPlusWhatWentInLessWhatWasSpent() {
        let trip = goal(alreadySaved: 500)
        transfer(200, from: .main, to: .account(trip))
        spend(120, in: trip)

        XCTAssertEqual(trip.balance(using: converter).value, 580, accuracy: 0.0001)
        XCTAssertEqual(trip.goalProgress(using: converter).saved, 580, accuracy: 0.0001)
    }

    func testPuttingMoneyIntoAGoalIsNotSpending() {
        let before = dataController.getLogViewTotalSpent(type: 3)
        let trip = goal()
        transfer(250, from: .main, to: .account(trip))

        XCTAssertEqual(dataController.getLogViewTotalSpent(type: 3), before, accuracy: 0.0001)
    }

    func testSpendingFromAGoalLeavesBudgetsAlone() throws {
        let budget = MainBudget(context: context)
        budget.amount = 1_000
        budget.type = 3
        budget.startDate = Calendar.current.date(byAdding: .day, value: -2, to: Date.now)
        inserted.append(budget)
        try context.save()

        let before = dataController.budgetLeftover(overallBudget: budget).value
        let trip = goal()
        transfer(400, from: .main, to: .account(trip))
        let flights = spend(300, in: trip)

        XCTAssertEqual(dataController.budgetLeftover(overallBudget: budget).value, before, accuracy: 0.0001)
        XCTAssertFalse(budget.accountPredicate.evaluate(with: flights))

        let groceries = spend(40, in: nil)
        XCTAssertTrue(budget.accountPredicate.evaluate(with: groceries))
        XCTAssertEqual(dataController.budgetLeftover(overallBudget: budget).value, before - 40, accuracy: 0.0001)
    }

    func testDeletingAGoalReturnsWhatWentIn() {
        let trip = goal()
        let legs = transfer(200, from: .main, to: .account(trip))

        dataController.deleteAccount(trip)

        XCTAssertTrue(legs.outgoing.isGone)
        XCTAssertTrue(legs.incoming.isGone)
    }

    func testDeletingAGoalReturnsMoneyToTheAccountItCameFrom() {
        let savings = dataController.addAccount(named: "Savings \(UUID().uuidString.prefix(6))", symbol: "banknote")
        inserted.append(savings)
        let trip = goal()
        let legs = transfer(200, from: .account(savings), to: .account(trip))
        let flights = spend(50, in: trip)

        dataController.deleteAccount(trip)

        // Not a transfer from Savings to Main: the money never left Savings.
        XCTAssertTrue(legs.outgoing.isGone)
        XCTAssertTrue(legs.incoming.isGone)
        XCTAssertEqual(savings.balance(using: converter).value, 0, accuracy: 0.0001)
        // Spending from it stays, in Main.
        XCTAssertFalse(flights.isGone)
        XCTAssertNil(flights.account)
    }

    func testGoalsAndDebtsAreDoneOnceReachedOrPaidOff() {
        let trip = goal(target: 300)
        XCTAssertFalse(trip.isDone(using: converter))

        transfer(300, from: .main, to: .account(trip))
        XCTAssertTrue(trip.isDone(using: converter))

        // Taking money out moves it back.
        transfer(50, from: .account(trip), to: .main)
        XCTAssertFalse(trip.isDone(using: converter))

        let loan = debt(owed: 200)
        XCTAssertFalse(loan.isDone(using: converter))
        transfer(200, from: .main, to: .account(loan))
        XCTAssertTrue(loan.isDone(using: converter))
    }

    func testMonthlyGoalsAreNeverDone() {
        let investing = dataController.addGoal(named: "Investing \(UUID().uuidString.prefix(6))", symbol: "chart.line.uptrend.xyaxis", target: 100, repeatsMonthly: true, deadline: nil, alreadySaved: 0)
        inserted.append(investing)
        transfer(100, from: .main, to: .account(investing))

        XCTAssertTrue(investing.goalProgress(using: converter).isReached)
        XCTAssertFalse(investing.isDone(using: converter))
    }

    func testGoalsAndDebtsAreNotEverydayAccounts() throws {
        let trip = goal()
        let loan = debt(owed: 1_000)
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        request.predicate = AccountKind.everyday.predicate
        let everyday = try context.fetch(request)

        XCTAssertFalse(everyday.contains(trip))
        XCTAssertFalse(everyday.contains(loan))
        XCTAssertTrue(Account.budgetablePredicate.evaluate(with: loan))
        XCTAssertFalse(Account.budgetablePredicate.evaluate(with: trip))
    }

    // MARK: - Repeating transfers

    /// Every transaction in an account and the other leg of each transfer, so the test can clean them up.
    private func adoptTransactions(in account: Account) -> [Transaction] {
        let legs = (account.transactions as? Set<Transaction> ?? []).sorted { $0.wrappedDate < $1.wrappedDate }
        for leg in legs {
            inserted.append(leg)
            if let other = leg.transferCounterpart {
                inserted.append(other)
            }
        }
        return legs
    }

    func testARepeatingTransferLogsBothLegsOfEachOccurrence() throws {
        let trip = goal(target: 10_000)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -20, to: Date.now))
        dataController.saveTransfer(from: .main, to: .account(trip), amount: 100, currencyCode: mainCurrency, date: start, note: "Saving", repeatType: 1, repeatCoefficient: 7)

        let legs = adoptTransactions(in: trip)

        // The first, then one 7 and one 14 days later.
        XCTAssertEqual(legs.count, 3)
        XCTAssertEqual(trip.balance(using: converter).value, 300, accuracy: 0.0001)
        XCTAssertEqual(Set(legs.compactMap(\.transferID)).count, 3)

        let outgoing = legs.compactMap(\.transferCounterpart)
        XCTAssertEqual(outgoing.count, 3)
        XCTAssertTrue(outgoing.allSatisfy { $0.account == nil && !$0.income })
        // Both legs repeat, and each logs its own side: only the latest occurrence's legs carry the repeat on.
        XCTAssertEqual(outgoing.filter { $0.recurringType > 0 }.count, 1)
        XCTAssertEqual(legs.filter { $0.recurringType > 0 }.count, 1)
        XCTAssertEqual(outgoing.last?.recurringType, 1)
        XCTAssertEqual(legs.last?.recurringType, 1)
    }

    func testARepeatingTransferStopsOnceTheGoalIsReached() throws {
        let trip = goal(target: 200)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -20, to: Date.now))
        dataController.saveTransfer(from: .main, to: .account(trip), amount: 100, currencyCode: mainCurrency, date: start, note: "", repeatType: 1, repeatCoefficient: 7)

        let legs = adoptTransactions(in: trip)

        XCTAssertEqual(legs.count, 2)
        XCTAssertEqual(trip.balance(using: converter).value, 200, accuracy: 0.0001)
        // Both legs stopped on the same occurrence, so nothing was left with only one side.
        let outgoing = legs.compactMap(\.transferCounterpart)
        XCTAssertEqual(outgoing.count, 2)
        XCTAssertTrue((legs + outgoing).allSatisfy { $0.recurringType == 0 })
    }

    func testARepeatingPaymentStopsOnceTheDebtIsPaidOff() throws {
        let loan = debt(owed: 150)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -20, to: Date.now))
        dataController.saveTransfer(from: .main, to: .account(loan), amount: 100, currencyCode: mainCurrency, date: start, note: "", repeatType: 1, repeatCoefficient: 7)

        let legs = adoptTransactions(in: loan)

        // 150 owed: the first payment and one more pay it off, and the third isn't logged.
        XCTAssertEqual(legs.count, 2)
        XCTAssertTrue(loan.debtStatus(using: converter).isPaidOff)
        XCTAssertTrue((legs + legs.compactMap(\.transferCounterpart)).allSatisfy { $0.recurringType == 0 })
    }

    func testRepeatingTransfersAreNotCharges() throws {
        let trip = goal()
        let legs = transfer(50, from: .main, to: .account(trip))
        legs.outgoing.recurringType = 3
        legs.outgoing.recurringCoefficient = 1
        try context.save()

        XCTAssertTrue(dataController.results(for: dataController.fetchRequestForRecurringTransactions(includingTransfers: true)).contains(legs.outgoing))
        XCTAssertFalse(InsightsRecurringCharge.make(dataController).contains { $0.transaction == legs.outgoing })
    }

    // MARK: - Converting accounts

    func testMakingACardADebtOwesWhatWasSpentOnIt() {
        let card = dataController.addAccount(named: "Card \(UUID().uuidString.prefix(6))")
        inserted.append(card)
        spend(120, in: card)
        spend(30, in: card)
        transfer(50, from: .main, to: .account(card))

        dataController.convertAccount(card, to: .debt)

        XCTAssertTrue(card.isDebt)
        XCTAssertEqual(card.debtStatus(using: converter).owed, 100, accuracy: 0.0001)
        XCTAssertEqual(card.targetAmount, 100, accuracy: 0.0001)
        XCTAssertEqual(dataController.entryCounts(in: card).expenses, 2)
        XCTAssertEqual(dataController.entryCounts(in: card).income, 0)

        dataController.convertAccount(card, to: .everyday)
        XCTAssertEqual(card.accountKind, .everyday)
        XCTAssertEqual(card.transactionCount, 3)
    }

    func testMakingSavingsAGoalStartsWithWhatsInIt() {
        let savings = dataController.addAccount(named: "Savings \(UUID().uuidString.prefix(6))")
        inserted.append(savings)
        transfer(500, from: .main, to: .account(savings))

        dataController.convertAccount(savings, to: .goal)
        let progress = savings.goalProgress(using: converter)

        XCTAssertTrue(savings.isGoal)
        XCTAssertEqual(progress.saved, 500, accuracy: 0.0001)
        XCTAssertFalse(progress.hasTarget)
    }

    // MARK: - Debts in the store

    func testADebtStartsAtWhatsOwedAndPaymentsBringItDown() {
        let loan = debt(owed: 1_000)
        XCTAssertEqual(loan.debtStatus(using: converter).owed, 1_000, accuracy: 0.0001)

        transfer(300, from: .main, to: .account(loan))
        let status = loan.debtStatus(using: converter)

        XCTAssertEqual(status.owed, 700, accuracy: 0.0001)
        XCTAssertEqual(status.paidShare, 0.3, accuracy: 0.0001)
    }

    func testAPaymentWithARatePaysTheMonthsInterestFirst() throws {
        let before = dataController.getLogViewTotalSpent(type: 3)
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        let legs = transfer(310, from: .main, to: .account(loan))

        let id = try XCTUnwrap(legs.incoming.transferID)
        let charge = try XCTUnwrap(dataController.interestCharges(forTransfer: id).first)
        inserted.append(charge)

        XCTAssertEqual(charge.amount, 39.68, accuracy: 0.0001)
        XCTAssertEqual(charge.account, loan)
        XCTAssertEqual(charge.splitID, legs.incoming.transferID)
        XCTAssertEqual(loan.debtStatus(using: converter).owed, 6_900 - 310 + 39.68, accuracy: 0.0001)
        XCTAssertEqual(dataController.getLogViewTotalSpent(type: 3), before + 39.68, accuracy: 0.0001)

        // Logged once per payment.
        XCTAssertNil(dataController.logInterest(forPayment: legs.incoming))

        // Deleting the payment takes its interest with it.
        dataController.deleteTransaction(legs.outgoing)
        XCTAssertTrue(charge.isGone)
        XCTAssertEqual(loan.debtStatus(using: converter).owed, 6_900, accuracy: 0.0001)
    }

    /// A debt in its own currency is owed, paid and charged interest in that currency, which needs no rates at all
    /// when the payment is in it too.
    func testADebtInItsOwnCurrencyChargesInterestInIt() throws {
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        loan.currencyCode = "ZZZ"
        let legs = dataController.saveTransfer(from: .main, to: .account(loan), amount: 310, currencyCode: "ZZZ", date: Date.now.addingTimeInterval(-60), note: "")
        inserted += [legs.outgoing, legs.incoming]

        let id = try XCTUnwrap(legs.incoming.transferID)
        let charge = try XCTUnwrap(dataController.interestCharges(forTransfer: id).first)
        inserted.append(charge)

        XCTAssertEqual(charge.currencyCode, "ZZZ")
        XCTAssertEqual(charge.amount, 39.68, accuracy: 0.0001)
        let status = loan.debtStatus(using: converter)
        XCTAssertEqual(status.owed, 6_900 - 310 + 39.68, accuracy: 0.0001)
        XCTAssertTrue(loan.balance(using: converter).report.isComplete)
    }

    func testAGoalInItsOwnCurrencyCountsWhatsSavedInIt() throws {
        let trip = goal(target: 500, alreadySaved: 100)
        trip.currencyCode = "ZZZ"
        let legs = dataController.saveTransfer(from: .main, to: .account(trip), amount: 50, currencyCode: "ZZZ", date: Date.now.addingTimeInterval(-60), note: "")
        inserted += [legs.outgoing, legs.incoming]

        let progress = trip.goalProgress(using: converter)
        XCTAssertEqual(progress.saved, 150, accuracy: 0.0001)
        XCTAssertEqual(progress.remaining, 350, accuracy: 0.0001)
        XCTAssertTrue(trip.balance(using: converter).report.isComplete)
    }

    func testAGoalsPaceCountsItsRepeatingTransferInItsOwnCurrency() throws {
        let trip = goal(target: 500, alreadySaved: 100)
        trip.currencyCode = "ZZZ"
        let legs = dataController.saveTransfer(from: .main, to: .account(trip), amount: 70, currencyCode: "ZZZ", date: Date.now.addingTimeInterval(-60), note: "")
        inserted += [legs.outgoing, legs.incoming]
        legs.incoming.setRecurrence(type: 3, every: 2, end: nil)
        try context.save()

        let pace = try XCTUnwrap(InsightsPace.make(account: trip, converter: converter))
        guard case let .adding(_, perMonth) = pace.state else { return XCTFail("Expected a pace, got \(pace.state)") }
        XCTAssertEqual(perMonth, 35, accuracy: 0.0001)
    }

    /// Without a rate between the two currencies there's nothing to convert with, so asking to convert keeps the
    /// numbers, as relabelling does.
    func testChangingAGoalsCurrencyWithoutARateKeepsItsAmounts() {
        let trip = goal(target: 500, alreadySaved: 100)
        dataController.setCurrency("ZZY", of: .account(trip), convertingStoredAmounts: true)

        XCTAssertEqual(trip.currencyCode, "ZZY")
        XCTAssertEqual(trip.targetAmount, 500)
        XCTAssertEqual(trip.startingBalance, 100)
    }

    func testInterestIsChargedOnceAMonthNotOnEveryPayment() throws {
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        let calendar = Calendar.current
        let thisMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: .now)).start
        let earlier = try XCTUnwrap(calendar.date(byAdding: .month, value: -2, to: thisMonth))
        let later = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: earlier))

        func pay(_ amount: Double, on date: Date) -> [Transaction] {
            let legs = dataController.saveTransfer(from: .main, to: .account(loan), amount: amount, currencyCode: mainCurrency, date: date, note: "")
            inserted += [legs.outgoing, legs.incoming]
            let charges = legs.incoming.transferID.map { dataController.interestCharges(forTransfer: $0) } ?? []
            inserted += charges
            return charges
        }

        // The first payment of the month pays the month's interest.
        let first = pay(150, on: earlier.addingTimeInterval(3 * 86_400))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.amount ?? 0, 39.68, accuracy: 0.0001)

        // More payments that month go all to what's owed.
        XCTAssertTrue(pay(80, on: earlier.addingTimeInterval(10 * 86_400)).isEmpty)
        XCTAssertTrue(pay(80, on: earlier.addingTimeInterval(20 * 86_400)).isEmpty)

        // The next month charges interest again, once.
        XCTAssertEqual(pay(150, on: later.addingTimeInterval(3 * 86_400)).count, 1)
        XCTAssertTrue(pay(150, on: later.addingTimeInterval(12 * 86_400)).isEmpty)
    }

    func testASecondPaymentMovedToAnotherMonthPaysThatMonthsInterest() throws {
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        let calendar = Calendar.current
        let thisMonth = try XCTUnwrap(calendar.dateInterval(of: .month, for: .now)).start
        let later = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: thisMonth)).addingTimeInterval(3 * 86_400)
        let earlier = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: later))

        func pay(editing leg: Transaction? = nil, on date: Date) throws -> (leg: Transaction, charges: [Transaction]) {
            let legs = dataController.saveTransfer(editing: leg, from: .main, to: .account(loan), amount: 150, currencyCode: mainCurrency, date: date, note: "")
            let charges = dataController.interestCharges(forTransfer: try XCTUnwrap(legs.incoming.transferID))
            inserted += [legs.outgoing, legs.incoming] + charges
            return (legs.incoming, charges)
        }

        XCTAssertEqual(try pay(on: later).charges.count, 1)
        let second = try pay(on: later.addingTimeInterval(86_400))
        XCTAssertTrue(second.charges.isEmpty)

        let moved = try pay(editing: second.leg, on: earlier)
        XCTAssertEqual(moved.charges.map(\.wrappedDate), [earlier])
        XCTAssertEqual(moved.charges.first?.amount ?? 0, 39.68, accuracy: 0.0001)

        // Interest the person deleted stays deleted.
        moved.charges.forEach(context.delete)
        try context.save()
        let again = try pay(editing: moved.leg, on: XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: earlier)))
        XCTAssertTrue(again.charges.isEmpty)
    }

    func testMovingAPaymentToAnotherDebtMovesItsInterest() throws {
        let car = debt(owed: 6_900, rate: 6.9, payment: 310)
        let card = debt(owed: 1_200, rate: 24, payment: 100)
        let legs = transfer(310, from: .main, to: .account(car))
        let id = try XCTUnwrap(legs.incoming.transferID)
        let charge = try XCTUnwrap(dataController.interestCharges(forTransfer: id).first)

        let edited = dataController.saveTransfer(editing: legs.incoming, from: .main, to: .account(card), amount: 310, currencyCode: mainCurrency, date: legs.incoming.wrappedDate, note: "")
        let transferID = try XCTUnwrap(edited.incoming.transferID)
        let charges = dataController.interestCharges(forTransfer: transferID)
        inserted.append(contentsOf: charges)

        // The car loan owes what it did before the payment; the card's interest is worked out from its own rate.
        XCTAssertTrue(charge.isGone)
        XCTAssertEqual(car.debtStatus(using: converter).owed, 6_900, accuracy: 0.0001)
        XCTAssertEqual(charges.count, 1)
        XCTAssertEqual(charges.first?.account, card)
        XCTAssertEqual(charges.first?.amount ?? 0, 24.0, accuracy: 0.0001)

        // Changing only the note leaves the interest as it is.
        dataController.saveTransfer(editing: edited.incoming, from: .main, to: .account(card), amount: 310, currencyCode: mainCurrency, date: edited.incoming.wrappedDate, note: "Card")
        XCTAssertEqual(dataController.interestCharges(forTransfer: transferID), charges)
    }

    func testAPaymentWithoutARateLogsNoInterest() {
        let loan = debt(owed: 500)
        let legs = transfer(100, from: .main, to: .account(loan))

        XCTAssertNil(dataController.logInterest(forPayment: legs.incoming))
    }

    func testMetadataEditsPreserveSyncedPaymentsAndOverpaymentCredits() {
        let loan = debt(owed: 100)
        for payment in [40.0, 80.0] {
            transfer(payment, from: .main, to: .account(loan))
            let balance = loan.balance(using: converter).value
            dataController.updateDebt(loan, name: "Renamed", symbol: "car", owed: nil, yearlyRate: 5, payment: 50)
            XCTAssertEqual(loan.balance(using: converter).value, balance)
            XCTAssertEqual(loan.targetAmount, 100)
        }
        // The first edit gave it a 5% rate, so the second payment paid a month's interest on the 60 still owed
        // first: 0.25, logged with it.
        XCTAssertEqual(loan.balance(using: converter).value, 20 - 0.25, accuracy: 0.0001)
    }

    func testCatchUpCountsInterestBeforeDecidingToStop() throws {
        let loan = debt(owed: 200, rate: 12, payment: 100)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: -4, to: .now))
        dataController.saveTransfer(from: .main, to: .account(loan), amount: 100, currencyCode: mainCurrency, date: start, note: "", repeatType: 3)
        let transactions = adoptTransactions(in: loan)
        let payments = transactions.filter(\.isTransfer)
        XCTAssertEqual(payments.count, 3)
        XCTAssertEqual(payments.compactMap(\.transferCounterpart).count, 3)
        XCTAssertEqual(transactions.filter { !$0.isTransfer }.count, 3)
        XCTAssertTrue(loan.debtStatus(using: converter).isPaidOff)
        XCTAssertTrue(payments.allSatisfy { $0.recurringType == 0 })
    }

    func testForeignPaymentPostsInterestOnceWhenRateIsAvailable() throws {
        struct Rates: ExchangeRateProviding {
            func unitsPerDollar(of code: String, on date: Date) -> Double? {
                code == "ZZZ" ? 10 : nil
            }
        }
        let loan = debt(owed: 1_000, rate: 12)
        let paymentDate = Date.now.addingTimeInterval(-60)
        XCTAssertFalse(dataController.canPricePayment(to: loan, currency: "ZZZ", on: paymentDate))
        let legs = dataController.saveTransfer(from: .main, to: .account(loan), amount: 1_000, currencyCode: "ZZZ", date: paymentDate, note: "")
        inserted += [legs.incoming, legs.outgoing]
        let id = try XCTUnwrap(legs.incoming.transferID)
        XCTAssertNil(dataController.logInterest(forPayment: legs.incoming))
        XCTAssertTrue(dataController.interestCharges(forTransfer: id).isEmpty)

        let withRate = CurrencyConverter(mainCurrency: "USD", rates: Rates())
        let charge = try XCTUnwrap(dataController.logInterest(forPayment: legs.incoming, using: withRate))
        inserted.append(charge)
        try context.save()
        XCTAssertEqual(charge.amount, 10, accuracy: 0.0001)
        XCTAssertEqual(charge.currencyCode, "USD")
        XCTAssertNil(dataController.logInterest(forPayment: legs.incoming, using: withRate))
    }

    func testInsightsKeepsTransfersWithZeroNet() {
        let trip = goal()
        transfer(100, from: .main, to: .account(trip))
        transfer(100, from: .account(trip), to: .main)
        let start = Date.now.addingTimeInterval(-3_600)
        let period = InsightsPeriod(type: 0, start: start)
        let overview = InsightsOverview.make(dataController, period: period, dates: [start], previousDates: [], previousCutoff: start, selection: .account(trip))
        XCTAssertEqual(overview.transfersNet, 0)
        XCTAssertEqual(overview.transfers.count, 2)
        XCTAssertTrue(overview.hasTransfers)
    }

    func testInsightsNetWorthAcrossEveryAccountMatchesTheLog() {
        let start = Date.now.addingTimeInterval(-3_600)
        let period = InsightsPeriod(type: 0, start: start)
        let before = InsightsOverview.make(dataController, period: period, dates: [start], previousDates: [], previousCutoff: start, selection: nil)

        let trip = goal(target: 3_000, alreadySaved: 600)
        _ = debt(owed: 1_000)
        transfer(100, from: .main, to: .account(trip))
        spend(50, in: nil)

        let after = InsightsOverview.make(dataController, period: period, dates: [start], previousDates: [], previousCutoff: start, selection: nil)
        // 600 already saved, less 1,000 owed, less 50 spent; the transfer only moved money.
        XCTAssertEqual(after.endBalance - before.endBalance, -450, accuracy: 0.001)
        XCTAssertEqual(after.balanceLine.last ?? 0, after.endBalance, accuracy: 0.001)
        // Transfers are one account's: across every account their sides cancel, so none are listed.
        XCTAssertFalse(after.hasTransfers)
    }

    func testMarchComparisonEndsBeforeAnyMarchTransactions() {
        let march = Calendar.current.startOfDay(for: date(2026, 3, 1))
        let period = InsightsPeriod(type: 2, start: march)
        XCTAssertEqual(period.previousComparisonEnd(now: date(2026, 3, 31)), march)
        XCTAssertEqual(period.previousComparisonEnd(now: date(2026, 3, 10)), date(2026, 2, 10))
    }

    func testMonthsCanStartOnTheirLastDay() {
        let calendar = Calendar.current
        let lastDay = lastDayOfMonthStartDay
        func start(_ date: Date) -> Date { calculateStartOfMonthPeriod(earliestDate: date, startOfMonthDay: lastDay) }
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.startOfDay(for: date(year, month, day)) }

        XCTAssertEqual(start(date(2025, 2, 10)), day(2025, 1, 31))
        XCTAssertEqual(start(date(2025, 2, 28)), day(2025, 2, 28))
        XCTAssertEqual(start(date(2024, 3, 15)), day(2024, 2, 29))
        XCTAssertEqual(start(date(2025, 4, 29)), day(2025, 3, 31))

        // Each period runs to the next month's last day, whatever this one's length.
        XCTAssertEqual(monthPeriodStart(after: day(2025, 1, 31), startDay: lastDay), day(2025, 2, 28))
        XCTAssertEqual(monthPeriodStart(after: day(2025, 2, 28), startDay: lastDay), day(2025, 3, 31))
        XCTAssertEqual(monthPeriodStart(after: day(2025, 2, 28), months: -1, startDay: lastDay), day(2025, 1, 31))
        XCTAssertEqual(monthPeriodStart(after: day(2025, 2, 28), months: -12, startDay: lastDay), day(2024, 2, 29))
        // On the 28th, a period starting on 28 February stays on the 28th.
        XCTAssertEqual(monthPeriodStart(after: day(2025, 2, 28), startDay: 28), day(2025, 3, 28))
        XCTAssertEqual(monthPeriodStart(after: day(2025, 1, 15), startDay: 15), day(2025, 2, 15))

        // A period starting on 31 January is the 28 days to 27 February.
        let january = InsightsPeriod(type: 2, start: day(2025, 1, 31))
        XCTAssertEqual(january.end, day(2025, 2, 28))
        XCTAssertEqual(january.dayCount, 28)
        XCTAssertEqual(january.shifted(by: -1).start, day(2024, 12, 31))
    }

    func testYearBarsAreTheUsersMonths() {
        let calendar = Calendar.current
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.startOfDay(for: date(year, month, day)) }
        let year = day(2025, 1, 1)

        // Starting on the 1st, the bars are the calendar months.
        let calendarMonths = yearMonthBarStarts(year: year, startDay: 1)
        XCTAssertEqual(calendarMonths, (0 ..< 12).map { calendar.date(byAdding: .month, value: $0, to: year)! })

        // On the last day, each bar is the month most of it falls in: 31 Jan – 27 Feb is February. The first bar
        // starts on 1 January and the last runs to 31 December, so the year keeps its own days.
        let lastDay = yearMonthBarStarts(year: year, startDay: lastDayOfMonthStartDay)
        XCTAssertEqual(lastDay.count, 12)
        XCTAssertEqual(lastDay[0], year)
        XCTAssertEqual(lastDay[1], day(2025, 1, 31))
        XCTAssertEqual(lastDay[2], day(2025, 2, 28))
        XCTAssertEqual(lastDay[3], day(2025, 3, 31))
        XCTAssertEqual(lastDay[11], day(2025, 11, 30))
        XCTAssertEqual(yearMonthBarIndex(of: day(2025, 1, 30), in: lastDay), 0)
        XCTAssertEqual(yearMonthBarIndex(of: day(2025, 1, 31), in: lastDay), 1)
        XCTAssertEqual(yearMonthBarIndex(of: day(2025, 12, 31), in: lastDay), 11)
        XCTAssertNil(yearMonthBarIndex(of: day(2026, 1, 1), in: lastDay))
        XCTAssertNil(yearMonthBarIndex(of: day(2024, 12, 31), in: lastDay))

        // Months starting early in the calendar month are named after it.
        let tenth = yearMonthBarStarts(year: year, startDay: 10)
        XCTAssertEqual(tenth[0], year)
        XCTAssertEqual(tenth[1], day(2025, 2, 10))
        XCTAssertEqual(tenth[11], day(2025, 12, 10))

        // The names match the month view's.
        XCTAssertEqual(monthPeriodNamedMonth(start: day(2025, 1, 31), startDay: lastDayOfMonthStartDay), day(2025, 2, 1))
        XCTAssertEqual(monthPeriodNamedMonth(start: day(2025, 1, 25), startDay: 25), day(2025, 2, 1))
        XCTAssertEqual(monthPeriodNamedMonth(start: day(2025, 1, 10), startDay: 10), day(2025, 1, 1))
        XCTAssertEqual(monthPeriodNamedMonth(start: day(2025, 1, 1), startDay: 1), day(2025, 1, 1))
    }

    func testMonthlyBudgetsCanStartOnTheLastDay() {
        let calendar = Calendar.current
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.startOfDay(for: date(year, month, day)) }

        // A budget on the last day keeps to it through February.
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 1, 31)), day(2025, 2, 28))
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 3, 31)), day(2025, 4, 30))
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 4, 30)), day(2025, 5, 31))
        XCTAssertEqual(monthlyBudgetStart(after: day(2024, 2, 29)), day(2024, 3, 31))
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 1, 31), months: 3), day(2025, 4, 30))
        XCTAssertEqual(BudgetPeriod(type: 3, start: day(2025, 4, 30)).end, day(2025, 5, 31))

        // Other days keep their day, as adding months does.
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 1, 15)), day(2025, 2, 15))
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 1, 28)), day(2025, 2, 28))
        XCTAssertEqual(monthlyBudgetStart(after: day(2025, 3, 15), months: -1), day(2025, 2, 15))
        XCTAssertEqual(BudgetPeriod(type: 3, start: day(2025, 1, 15)).shifted(by: 2).start, day(2025, 3, 15))
    }

    func testQuarterIsACalendarQuarterOfThirteenWeeks() {
        let start = InsightsPeriod.start(containing: date(2026, 8, 15), type: InsightsPeriod.quarterType, firstDayOfMonth: 15)
        let quarter = InsightsPeriod(type: InsightsPeriod.quarterType, start: start)
        let calendar = Calendar.current
        XCTAssertEqual(quarter.start, calendar.startOfDay(for: date(2026, 7, 1)))
        XCTAssertEqual(quarter.end, calendar.startOfDay(for: date(2026, 10, 1)))
        XCTAssertEqual(quarter.shifted(by: -1).start, calendar.startOfDay(for: date(2026, 4, 1)))
        XCTAssertTrue(quarter.comparesWithPrevious)

        // July to September is 92 days: twelve weeks, then the last one takes the day left over.
        let days = quarter.dataDates
        XCTAssertEqual(days.count, 92)
        let bars = quarter.barRanges(for: days)
        XCTAssertEqual(bars.count, 13)
        XCTAssertEqual(bars.last?.count, 8)

        // January to March 2026 is 90 days: the thirteenth week is six days long.
        let first = InsightsPeriod(type: InsightsPeriod.quarterType, start: calendar.startOfDay(for: date(2026, 1, 1)))
        let firstBars = first.barRanges(for: first.dataDates)
        XCTAssertEqual(firstBars.count, 13)
        XCTAssertEqual(firstBars.last?.count, 6)
        XCTAssertEqual(first.chartValues(Array(repeating: 1, count: 90)).reduce(0, +), 90)
    }

    func testCustomRangeBarsGrowWithItsLength() {
        let calendar = Calendar.current
        func custom(_ from: Date, _ to: Date) -> InsightsPeriod {
            InsightsPeriod.custom(from...to)
        }

        let fortnight = custom(date(2026, 3, 1), date(2026, 3, 14))
        XCTAssertEqual(fortnight.dayCount, 14)
        XCTAssertEqual(fortnight.barUnit, .day)
        XCTAssertFalse(fortnight.comparesWithPrevious)
        XCTAssertEqual(fortnight.end, calendar.startOfDay(for: date(2026, 3, 15)))

        let twoMonths = custom(date(2026, 3, 1), date(2026, 4, 29))
        XCTAssertEqual(twoMonths.barUnit, .week)
        XCTAssertEqual(twoMonths.barRanges(for: twoMonths.dataDates).count, 9)

        let year = custom(date(2025, 6, 10), date(2026, 6, 9))
        XCTAssertEqual(year.barUnit, .month)
        XCTAssertTrue(year.countsMonths)
        // June 2025 from the 10th, then a month at a time to June 2026.
        XCTAssertEqual(year.dataDates.count, 13)
        XCTAssertEqual(year.dataDates.first, calendar.startOfDay(for: date(2025, 6, 10)))

        let years = custom(date(2023, 6, 1), date(2026, 5, 31))
        XCTAssertEqual(years.barUnit, .year)
        XCTAssertEqual(years.barRanges(for: years.dataDates).count, 4)
        XCTAssertEqual(years.chartAverage(10), 120)
    }

    func testEditingWhatsOwedKeepsThePayments() {
        let loan = debt(owed: 1_000)
        transfer(200, from: .main, to: .account(loan))

        dataController.updateDebt(loan, name: loan.wrappedName, symbol: "car", owed: 900, yearlyRate: 0, payment: 0)

        XCTAssertEqual(loan.debtStatus(using: converter).owed, 900, accuracy: 0.0001)
        XCTAssertEqual(loan.transactionCount, 1)
        // Owing 100 more than Dime knew of; the 200 paid off stays paid off.
        XCTAssertEqual(loan.targetAmount, 1_100, accuracy: 0.0001)
        XCTAssertEqual(loan.debtStatus(using: converter).paidShare, 200.0 / 1_100, accuracy: 0.0001)
    }

    func testLogBalancesCountWhatAGoalAndADebtStartedWith() {
        let context = dataController.container.viewContext
        let before = dataController.accountBalancesSummary(type: 5, in: context)

        let trip = goal(target: 3_000, alreadySaved: 600)
        let loan = debt(owed: 1_000)
        transfer(100, from: .main, to: .account(trip))

        let after = dataController.accountBalancesSummary(type: 5, in: context)

        XCTAssertEqual(after.balance(of: .account(trip)).value, trip.balance(using: converter).value, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(trip)).value, 700, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(loan)).value, -1_000, accuracy: 0.001)
        // 600 already saved, less 1,000 owed; the transfer only moved money.
        XCTAssertEqual(after.total.value - before.total.value, -400, accuracy: 0.001)
    }

    // MARK: - Money moving into goals and debts

    // Reported as "funding a goal didn't take it out of my account" and "paying a debt didn't lower my balance".
    // Both do: the account it came from goes down by what was moved. What doesn't change is the net worth, which
    // counts goals and debts too, and spending, which leaves transfers out. Only a debt's interest is spent.

    private func everydayAccount() -> Account {
        let account = dataController.addAccount(named: "Checking \(UUID().uuidString.prefix(6))", symbol: "banknote")
        inserted.append(account)
        return account
    }

    func testFundingAGoalTakesItOutOfTheAccountItCameFrom() {
        let checking = everydayAccount()
        let trip = goal()
        let before = dataController.accountBalancesSummary(type: 5, in: context)
        let spentBefore = dataController.getLogViewTotalSpent(type: 3)

        transfer(100, from: .account(checking), to: .account(trip))

        let after = dataController.accountBalancesSummary(type: 5, in: context)
        XCTAssertEqual(after.balance(of: .account(checking)).value - before.balance(of: .account(checking)).value, -100, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(trip)).value - before.balance(of: .account(trip)).value, 100, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .main).value, before.balance(of: .main).value, accuracy: 0.001)
        XCTAssertEqual(after.total.value, before.total.value, accuracy: 0.001)
        XCTAssertEqual(dataController.getLogViewTotalSpent(type: 3), spentBefore, accuracy: 0.001)
        // The goal's own page agrees with the log.
        XCTAssertEqual(trip.balance(using: converter).value, after.balance(of: .account(trip)).value, accuracy: 0.001)
        XCTAssertEqual(checking.balance(using: converter).value, -100, accuracy: 0.001)
    }

    func testPayingADebtWithoutInterestTakesItOutOfTheAccountAndLeavesTheNetWorth() {
        let checking = everydayAccount()
        let loan = debt(owed: 1_000)
        let before = dataController.accountBalancesSummary(type: 5, in: context)
        let spentBefore = dataController.getLogViewTotalSpent(type: 3)

        transfer(200, from: .account(checking), to: .account(loan))

        let after = dataController.accountBalancesSummary(type: 5, in: context)
        XCTAssertEqual(after.balance(of: .account(checking)).value - before.balance(of: .account(checking)).value, -200, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(loan)).value, -800, accuracy: 0.001)
        XCTAssertEqual(loan.debtStatus(using: converter).owed, 800, accuracy: 0.001)
        XCTAssertEqual(after.total.value, before.total.value, accuracy: 0.001)
        XCTAssertEqual(dataController.getLogViewTotalSpent(type: 3), spentBefore, accuracy: 0.001)
    }

    func testPayingADebtWithInterestLowersTheNetWorthByTheInterestOnly() throws {
        let checking = everydayAccount()
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        let before = dataController.accountBalancesSummary(type: 5, in: context)
        let spentBefore = dataController.getLogViewTotalSpent(type: 3)

        let legs = transfer(310, from: .account(checking), to: .account(loan))
        let charge = try XCTUnwrap(dataController.interestCharges(forTransfer: XCTUnwrap(legs.incoming.transferID)).first)
        inserted.append(charge)
        try context.save()

        let after = dataController.accountBalancesSummary(type: 5, in: context)
        XCTAssertEqual(charge.amount, 39.68, accuracy: 0.0001)
        XCTAssertEqual(after.balance(of: .account(checking)).value - before.balance(of: .account(checking)).value, -310, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(loan)).value - before.balance(of: .account(loan)).value, 310 - 39.68, accuracy: 0.001)
        XCTAssertEqual(after.total.value - before.total.value, -39.68, accuracy: 0.001)
        XCTAssertEqual(dataController.getLogViewTotalSpent(type: 3), spentBefore + 39.68, accuracy: 0.001)
    }

    func testTheCashBalanceLeavesGoalsAndDebtsOut() {
        let checking = everydayAccount()
        let trip = goal(alreadySaved: 600)
        let loan = debt(owed: 1_000)
        let before = dataController.accountBalancesSummary(type: 5, in: context)

        transfer(100, from: .account(checking), to: .account(trip))
        transfer(200, from: .main, to: .account(loan))

        let after = dataController.accountBalancesSummary(type: 5, in: context)
        XCTAssertTrue(after.hasGoalsOrDebts)
        // What went into the goal and the debt left the cash balance; the net worth only moved it.
        XCTAssertEqual(after.cash.value - before.cash.value, -300, accuracy: 0.001)
        XCTAssertEqual(after.total.value, before.total.value, accuracy: 0.001)
        // The goal's 600 and the debt's 1,000 are in the net worth, not the cash balance, and so is what went in.
        XCTAssertEqual((after.total.value - after.cash.value) - (before.total.value - before.cash.value), 300, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(trip)).value, 700, accuracy: 0.001)
        XCTAssertEqual(after.balance(of: .account(loan)).value, -800, accuracy: 0.001)
    }

    func testCorrectingADebtTypedTooHighLowersWhatWasBorrowed() {
        let loan = debt(owed: 10_000)

        dataController.updateDebt(loan, name: loan.wrappedName, symbol: "car", owed: 1_000, yearlyRate: 0, payment: 0)

        XCTAssertEqual(loan.targetAmount, 1_000, accuracy: 0.0001)
        XCTAssertEqual(loan.debtStatus(using: converter).paidShare, 0, accuracy: 0.0001)
    }

    // MARK: - Shortcuts

    private func transfers(into account: Account) -> [Transaction] {
        liveTransactions(in: account).filter { $0.income && $0.isTransfer }
    }

    private func liveTransactions(in account: Account) -> [Transaction] {
        (account.transactions as? Set<Transaction> ?? []).filter { !$0.isGone }
    }

    /// The ids remembered as "left without a category". Interest on a payment is marked before the save.
    private var keptUncategorisedCount: Int {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.stringArray(forKey: "autoCategoriseKeptUncategorised")?.count ?? 0
    }

    /// Another writer changes the account. With automatic merging off and the strict merge policy, the next save
    /// of this context fails instead of quietly taking the other writer's values.
    private func conflictNextSave(of account: Account) throws -> String {
        context.automaticallyMergesChangesFromParent = false
        context.mergePolicy = NSErrorMergePolicy

        let renamed = "Renamed \(UUID().uuidString.prefix(6))"
        let accountID = account.objectID
        let writer = dataController.container.newBackgroundContext()
        try writer.performAndWait {
            let copy = try XCTUnwrap(writer.existingObject(with: accountID) as? Account)
            copy.name = renamed
            try writer.save()
        }
        return renamed
    }

    /// What the view context still holds, by entity, for a failure message.
    private var pendingSummary: String {
        func names(_ objects: Set<NSManagedObject>) -> String {
            objects.compactMap(\.entity.name).sorted().joined(separator: ",")
        }
        return "inserted [\(names(context.insertedObjects))] updated [\(names(context.updatedObjects))] deleted [\(names(context.deletedObjects))]"
    }

    private func restoreSavePolicy(merges: Bool, mergePolicy: Any) {
        context.automaticallyMergesChangesFromParent = merges
        context.mergePolicy = mergePolicy
    }

    @available(iOS 16, *)
    func testShortcutTransferIsSaved() throws {
        let trip = goal()
        try context.save()

        let legs = try dataController.saveTransferForShortcut(from: .main, to: .account(trip), amount: 40, currencyCode: mainCurrency, date: Date.now)
        inserted.append(legs.outgoing)
        inserted.append(legs.incoming)

        XCTAssertFalse(context.hasChanges)
        XCTAssertFalse(legs.incoming.objectID.isTemporaryID)
        XCTAssertEqual(transfers(into: trip).count, 1)
    }

    /// A failed save says so, and leaves nothing behind for a later save to commit alongside the retry, while the
    /// app's own unsaved edits stay. The goal the transfer touched is put back, including a rename saved elsewhere,
    /// so the conflict doesn't fail every save after this one.
    @available(iOS 16, *)
    func testShortcutTransferThatFailsToSaveThrowsAndIsTakenBack() throws {
        let trip = goal()
        try context.save()

        let merges = context.automaticallyMergesChangesFromParent
        let mergePolicy = context.mergePolicy
        defer { restoreSavePolicy(merges: merges, mergePolicy: mergePolicy) }
        let renamed = try conflictNextSave(of: trip)

        let unsavedEdit = dataController.insertTransaction(note: "Unsaved", category: nil, income: false, amount: 5, currencyCode: mainCurrency, date: Date.now)
        inserted.append(unsavedEdit)
        let insertedBefore = context.insertedObjects

        do {
            let legs = try dataController.saveTransferForShortcut(from: .main, to: .account(trip), amount: 40, currencyCode: mainCurrency, date: Date.now)
            inserted.append(legs.outgoing)
            inserted.append(legs.incoming)
            XCTFail("A conflicted save should throw")
        } catch let error as CustomError {
            guard case .coreDataSave = error else {
                XCTFail("Expected coreDataSave, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected coreDataSave, got \(error)")
            return
        }

        XCTAssertEqual(context.insertedObjects, insertedBefore, "Left behind: \(pendingSummary)")
        XCTAssertTrue(context.insertedObjects.contains(unsavedEdit))
        XCTAssertTrue(transfers(into: trip).isEmpty)
        XCTAssertFalse(trip.hasChanges)
        XCTAssertEqual(trip.wrappedName, renamed)

        // The strict policy is still in force, so this only succeeds if the goal's conflict was cleared.
        XCTAssertTrue(dataController.saveChanges())
        XCTAssertFalse(unsavedEdit.objectID.isTemporaryID)
        context.refresh(trip, mergeChanges: false)
        XCTAssertTrue(transfers(into: trip).isEmpty)
        XCTAssertEqual(trip.wrappedName, renamed)
        XCTAssertNil(dataController.saveFailure)
    }

    /// Interest is inserted with the payment and marked "leave uncategorised" before the save. A failed save takes
    /// both back, and doesn't leave the debt dirty.
    @available(iOS 16, *)
    func testShortcutDebtPaymentThatFailsToSaveDropsTheInterest() throws {
        let loan = debt(owed: 6_900, rate: 6.9, payment: 310)
        try context.save()

        let merges = context.automaticallyMergesChangesFromParent
        let mergePolicy = context.mergePolicy
        defer { restoreSavePolicy(merges: merges, mergePolicy: mergePolicy) }
        let renamed = try conflictNextSave(of: loan)
        let keptBefore = keptUncategorisedCount

        do {
            let legs = try dataController.saveTransferForShortcut(from: .main, to: .account(loan), amount: 310, currencyCode: mainCurrency, date: Date.now)
            inserted.append(legs.outgoing)
            inserted.append(legs.incoming)
            inserted.append(contentsOf: legs.incoming.transferID.map { dataController.interestCharges(forTransfer: $0) } ?? [])
            XCTFail("A conflicted save should throw")
        } catch let error as CustomError {
            guard case .coreDataSave = error else {
                XCTFail("Expected coreDataSave, got \(error)")
                return
            }
        } catch {
            XCTFail("Expected coreDataSave, got \(error)")
            return
        }

        XCTAssertTrue(liveTransactions(in: loan).isEmpty)
        XCTAssertFalse(loan.hasChanges)
        XCTAssertFalse(context.hasChanges, "Left behind: \(pendingSummary)")
        XCTAssertEqual(loan.wrappedName, renamed)
        XCTAssertEqual(keptUncategorisedCount, keptBefore)
        XCTAssertNil(dataController.saveFailure)
    }
}
