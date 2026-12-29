//
//  TransactionCurrencyTests.swift
//  dimeTests
//
//  What logging and editing in another currency does to what's stored and to account balances, with the rules the
//  Mac's editor and Quick Add share with the iPhone, and that the first day of the week changes neither.
//

import CoreData
@testable import dime
import XCTest

final class TransactionCurrencyTests: XCTestCase {
    private struct Rates: ExchangeRateProviding {
        var units: [String: Double]
        func unitsPerDollar(of currencyCode: String, on _: Date) -> Double? { units[currencyCode] }
    }

    private let data = DataController.shared
    private let defaults = UserDefaults(suiteName: CurrencyConverter.appGroup)
    private var inserted: [NSManagedObject] = []
    private var savedWeekday: Any?

    private var context: NSManagedObjectContext { data.container.viewContext }
    private let converter = CurrencyConverter(mainCurrency: "USD", rates: Rates(units: ["USD": 1, "EUR": 0.5, "JPY": 100, "KWD": 0.25]))

    override func setUp() {
        savedWeekday = defaults?.object(forKey: "firstWeekday")
    }

    override func tearDownWithError() throws {
        defaults?.set(savedWeekday, forKey: "firstWeekday")
        for object in inserted where !object.isDeleted && object.managedObjectContext != nil { context.delete(object) }
        inserted = []
        try context.save()
    }

    private func add(_ amount: Double, _ code: String?, account: Account? = nil) -> Transaction {
        let transaction = data.insertTransaction(note: "Test", category: nil, income: false, amount: amount, currencyCode: code, account: account, date: Date.now.addingTimeInterval(-60))
        inserted.append(transaction)
        return transaction
    }

    private func account(_ code: String?) -> Account {
        let account = data.addAccount(named: "Travel test")
        account.currencyCode = code
        inserted.append(account)
        return account
    }

    private func balance(of transaction: Transaction, using converter: CurrencyConverter? = nil) -> MoneyTotal {
        let currencies = AccountCurrencies.load(in: context, mainCurrency: "USD")
        let key = AccountBalancesSummary.key(for: transaction)
        return DataController.balancesByAccount([transaction], using: converter ?? self.converter, currencies: currencies)[key] ?? MoneyTotal()
    }

    private func edit(_ transaction: Transaction, chosen: String? = nil) {
        transaction.currencyCode = TransactionEditRules.currency(stored: transaction.currencyCode, chosen: chosen, mainCurrency: "USD")
    }

    func testForeignExpenseInMain() {
        let transaction = add(20, "EUR")
        XCTAssertEqual(transaction.currencyCode, "EUR")
        XCTAssertEqual(transaction.wrappedAmount, 20)
        XCTAssertEqual(balance(of: transaction).value, -40, accuracy: 0.0001)
    }

    func testForeignExpenseInAnAccountWithItsOwnCurrency() {
        let travel = account("JPY")
        XCTAssertEqual(balance(of: add(20, "EUR", account: travel)).value, -4000, accuracy: 0.0001)
        XCTAssertEqual(balance(of: add(1500, "JPY", account: travel)).value, -1500, accuracy: 0.0001)
    }

    func testEditingWithoutPickingACurrencyKeepsIt() {
        let foreign = add(20, "EUR")
        edit(foreign)
        XCTAssertEqual(foreign.currencyCode, "EUR")
        XCTAssertEqual(balance(of: foreign).value, -40, accuracy: 0.0001)
    }

    func testMovingToAnotherAccountKeepsWhatItWasWorth() {
        let transaction = add(20, "EUR")
        transaction.account = account("JPY")
        edit(transaction)
        XCTAssertEqual(transaction.currencyCode, "EUR")
        XCTAssertEqual(balance(of: transaction).value, -4000, accuracy: 0.0001)
    }

    func testChangingTheCurrencyAndBack() {
        let transaction = add(20, "EUR")
        edit(transaction, chosen: "USD")
        XCTAssertEqual(balance(of: transaction).value, -20, accuracy: 0.0001)
        edit(transaction, chosen: "EUR")
        XCTAssertEqual(balance(of: transaction).value, -40, accuracy: 0.0001)
    }

    func testWithoutARateItIsLeftOutAndReportedNotCountedOneToOne() {
        let transaction = add(20, "EUR")
        let total = balance(of: transaction, using: CurrencyConverter(mainCurrency: "USD", rates: Rates(units: ["USD": 1])))
        XCTAssertEqual(total.value, 0)
        XCTAssertEqual(total.report.excludedCount, 1)
        XCTAssertEqual(transaction.wrappedAmount, 20)
        XCTAssertEqual(transaction.currencyCode, "EUR")
    }

    func testCurrenciesWithNoneAndThreeDecimals() {
        let yen = add(TransactionEditRules.amount(typed: 1500.5, currencyCode: "JPY"), "JPY")
        XCTAssertEqual(yen.wrappedAmount, 1500)
        XCTAssertEqual(balance(of: yen).value, -15, accuracy: 0.0001)
        let dinar = add(TransactionEditRules.amount(typed: 1.234, currencyCode: "KWD"), "KWD")
        XCTAssertEqual(dinar.wrappedAmount, 1.234)
        XCTAssertEqual(balance(of: dinar).value, -4.936, accuracy: 0.0001)
    }

    /// The Mac's Undo of a backdated repeat deletes everything it logged, so it has to be told about each one.
    func testABackdatedRepeatReportsTheOnesAlreadyDue() throws {
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -3, to: .now))
        var repeats: [Transaction] = []
        let first = data.newTransaction(note: "Test", category: nil, income: false, amount: 5, currencyCode: "EUR", date: start,
                                        repeatType: 1, repeatCoefficient: 1, delay: false) { repeats.append($0) }
        inserted.append(first)
        inserted += repeats
        XCTAssertEqual(repeats.count, 3)
        XCTAssertTrue(repeats.allSatisfy { $0.currencyCode == "EUR" && $0.wrappedAmount == 5 })
    }

    func testTheFirstDayOfTheWeekChangesNoTransactionBudgetOrBalance() throws {
        let transaction = add(20, "USD")
        let budget = MainBudget(context: context)
        budget.amount = 500
        budget.type = 2
        budget.startDate = Calendar.current.date(byAdding: .day, value: -3, to: Calendar.current.startOfDay(for: .now))
        inserted.append(budget)
        try context.save()

        let date = transaction.date, start = budget.startDate, end = budget.endDate
        let left = data.budgetLeftover(overallBudget: budget).value
        for weekday in 0 ... 7 {
            defaults?.set(weekday, forKey: "firstWeekday")
            XCTAssertEqual(transaction.wrappedAmount, 20)
            XCTAssertEqual(transaction.date, date)
            XCTAssertEqual(balance(of: transaction).value, -20)
            XCTAssertEqual(budget.amount, 500)
            XCTAssertEqual(budget.startDate, start)
            XCTAssertEqual(budget.endDate, end)
            XCTAssertEqual(data.budgetLeftover(overallBudget: budget).value, left)
        }
        XCTAssertFalse(context.hasChanges)
    }
}
