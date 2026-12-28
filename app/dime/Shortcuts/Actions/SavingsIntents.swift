//
//  SavingsIntents.swift
//  dime
//
//  Shortcuts actions for goals and debts: put money into a goal, pay towards a debt, and read where one stands.
//  Money moves as a transfer from the account the action names, or else from the last used everyday account, as
//  it does from the goal's or debt's page.
//

import AppIntents
import Foundation

@available(iOS 16.4, *)
enum SavingsIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notFound
    case notAGoal
    case notADebt
    case noAmount
    case missingRate
    case sameAccount

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notFound:
            return "That goal or debt no longer exists."
        case .notAGoal:
            return "Choose a goal, not a debt."
        case .notADebt:
            return "Choose a debt, not a goal."
        case .missingRate:
            return "No exchange rate yet"
        case .noAmount:
            return "Enter an amount above zero."
        case .sameAccount:
            return "Choose another account to move the money from."
        }
    }
}

@available(iOS 16.4, *)
struct AddToGoalIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Money to a Goal"
    static var description = IntentDescription("Moves money into a goal from the account you choose, or from your last used account.")

    @Parameter(title: "Goal", requestValueDialog: IntentDialog("Which goal?"))
    var goal: SavingsEntity

    @Parameter(title: "Amount", requestValueDialog: IntentDialog("How much?"))
    var amount: Double

    @Parameter(title: "From", description: "The account the money comes out of. Leave it empty to use your last used account.")
    var from: AccountEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$amount) to \(\.$goal) from \(\.$from)")
    }

    @MainActor
    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let dataController = DataController.shared
        try await dataController.requireLoadedStore()

        guard let account = dataController.savingsAccount(withID: goal.id) else { throw SavingsIntentError.notFound }
        guard account.isGoal else { throw SavingsIntentError.notAGoal }
        guard amount > 0 else { throw SavingsIntentError.noAmount }

        let source = try sourceAccount(self.from, parameter: $from, to: account)
        // In the goal's currency, which everything about it is in.
        try dataController.saveTransferForShortcut(from: source, to: .account(account), amount: amount, currencyCode: account.currency(mainCurrency: dataController.mainCurrency), date: .now)

        let saved = account.balance(using: dataController.currencyConverter).value
        let formatter = BudgetFormatter.current.inCurrency(of: account)
        return .result(value: saved, dialog: "Added. \(account.wrappedName) has \(formatter.money(saved)) in it.")
    }
}

@available(iOS 16.4, *)
struct PayDebtIntent: AppIntent {
    static var title: LocalizedStringResource = "Pay Towards a Debt"
    static var description = IntentDescription("Logs a payment towards a debt from the account you choose, or from your last used account. With a rate, that month's interest is logged too.")

    @Parameter(title: "Debt", requestValueDialog: IntentDialog("Which debt?"))
    var debt: SavingsEntity

    @Parameter(title: "Amount", requestValueDialog: IntentDialog("How much?"))
    var amount: Double

    @Parameter(title: "From", description: "The account the payment comes out of. Leave it empty to use your last used account.")
    var from: AccountEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Pay \(\.$amount) towards \(\.$debt) from \(\.$from)")
    }

    @MainActor
    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let dataController = DataController.shared
        try await dataController.requireLoadedStore()

        guard let account = dataController.savingsAccount(withID: debt.id) else { throw SavingsIntentError.notFound }
        guard account.isDebt else { throw SavingsIntentError.notADebt }
        guard amount > 0 else { throw SavingsIntentError.noAmount }

        let source = try sourceAccount(self.from, parameter: $from, to: account)
        let date = Date.now
        // In the debt's currency, which everything about it is in.
        let currency = account.currency(mainCurrency: dataController.mainCurrency)
        guard account.interestRate <= 0 || dataController.canPricePayment(to: account, currency: currency, on: date) else {
            throw SavingsIntentError.missingRate
        }
        try dataController.saveTransferForShortcut(from: source, to: .account(account), amount: amount, currencyCode: currency, date: date)

        let owed = max(account.debtStatus(using: dataController.currencyConverter).owed, 0)
        let formatter = BudgetFormatter.current.inCurrency(of: account)
        return .result(value: owed, dialog: "Paid. \(formatter.money(owed)) left on \(account.wrappedName).")
    }
}

/// Where Add to Goal or Pay Debt takes the money from: the account the action names, or else the last used everyday
/// account, as the goal's or debt's page starts with. A named account deleted since the shortcut was set up is asked
/// for again, rather than the money quietly leaving another account. Shortcuts was the one way to fund a goal
/// without seeing which account paid, and a card used last could pay without the person noticing.
@available(iOS 16.4, *)
@MainActor
private func sourceAccount(_ entity: AccountEntity?, parameter: IntentParameter<AccountEntity?>, to destination: Account) throws -> AccountChoice {
    let dataController = DataController.shared
    guard let entity else {
        return AccountPreferences.lastUsed(among: dataController.accounts(of: .everyday))
    }

    guard let choice = dataController.accountChoices().first(where: { $0.key == entity.id }) else {
        throw parameter.needsValueError("Which account? The one this shortcut used was deleted.")
    }
    guard choice != .account(destination) else {
        throw SavingsIntentError.sameAccount
    }
    return choice
}

@available(iOS 16.4, *)
struct GetSavingsIntent: AppIntent {
    static var title: LocalizedStringResource = "Get a Goal or Debt"
    static var description = IntentDescription("Gives what's saved in a goal, or what's left on a debt.")

    @Parameter(title: "Goal or Debt", requestValueDialog: IntentDialog("Which goal or debt?"))
    var account: SavingsEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$account)")
    }

    @MainActor
    func perform() async throws -> some ReturnsValue<Double> & ProvidesDialog {
        let dataController = DataController.shared
        try await dataController.requireLoadedStore()

        guard let saved = dataController.savingsAccount(withID: account.id) else { throw SavingsIntentError.notFound }

        let formatter = BudgetFormatter.current.inCurrency(of: saved)
        let summary = SavingsSummary(account: saved, formatter: formatter, converter: dataController.currencyConverter)
        return .result(value: summary.amount, dialog: "\(saved.wrappedName): \(formatter.money(summary.amount)) \(summary.status).")
    }
}
