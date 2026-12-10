//
//  LogApplePayIntent.swift
//  dime
//
//  Logs an Apple Pay payment from a Wallet "Transaction" automation (iOS 17 and later). The automation runs
//  without anyone watching, so this action never stops to ask: whatever it can't work out is left empty.
//

import AppIntents
import CoreData
import Foundation

@available(iOS 16.4, *)
struct LogApplePayIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Apple Pay Transaction"

    static var description = IntentDescription("Logs a payment from a Wallet transaction automation, without asking anything. Set up in Settings, Apple Pay.")

    // Text, not a number: Shortcuts turns the Wallet Amount into text as the iPhone's region writes it, with its
    // currency, and a number parameter drops the currency or misreads "4,50".
    @Parameter(title: "Amount", description: "The transaction's Amount, such as $4.50 or 4,50 €. Its currency is kept.")
    var amount: String

    @Parameter(title: "Merchant", description: "The transaction's Merchant, logged as the note.")
    var merchant: String?

    @Parameter(title: "Card", description: "The transaction's Card or Pass. An account named like the card gets the payment.")
    var card: String?

    @Parameter(title: "Category", description: "Leave it empty to use the category this merchant had last time.")
    var category: ExpenseCategoryEntity?

    @Parameter(title: "Account", description: "Leave it empty to use the account named like the card, or your main account.")
    var account: AccountEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant)") {
            \.$card
            \.$category
            \.$account
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let reading = WalletTransactionReading(text: amount) else {
            // Wallet sometimes hands over a blank Amount, or 0, when the card's bank is slow to report the
            // payment. Saying so, rather than logging nothing in silence, tells the user to add it by hand.
            if WalletTransactionReading.isMissingAmount(amount) {
                throw LogApplePayError.noAmount
            }
            throw LogApplePayError.unreadableAmount(amount)
        }

        let dataController = DataController.shared
        try await dataController.requireLoadedStore()

        let note = WalletTransactionReading.note(fromMerchant: merchant)
        // A negative amount is money back from the merchant.
        let income = reading.isRefund

        // The same payment twice within a couple of minutes is one payment run twice: by an automation that
        // fired again, or by an older automation still set up next to this one.
        if let duplicateID = await dataController.recentApplePayDuplicate(note: note, amount: reading.amount, income: income, currencyCode: reading.currencyCode ?? dataController.currencyForNewTransaction()),
           let duplicate = try? dataController.container.viewContext.existingObject(with: duplicateID) as? Transaction {
            return .result(dialog: "Already saved.") {
                ShortcutTransactionView(transaction: duplicate)
            }
        }

        // A chosen category wins; No Category means none. Otherwise the merchant's category from last time, so
        // the second coffee at the same café files itself. A category deleted since is treated as left empty.
        let chosenCategory = income ? nil : category?.id
        let categoryID: NSManagedObjectID?

        if chosenCategory == CategoryEntityOptions.noCategoryID {
            categoryID = nil
        } else {
            categoryID = await dataController.applePayCategory(chosen: chosenCategory, note: note, income: income)
        }

        // A chosen account wins, if it still exists. Otherwise the account named like the card, else Main.
        let choices = dataController.accountChoices()
        let accounts = choices.filter { !$0.isMain }
        let accountChoice: AccountChoice

        if let account, let choice = choices.first(where: { $0.key == account.id }) {
            accountChoice = choice
        } else if let index = WalletTransactionReading.accountIndex(forCard: card, among: accounts.map(\.name)) {
            accountChoice = accounts[index]
        } else {
            accountChoice = .main
        }

        let objectID = try await dataController.newTransactionInBackground(note: note, categoryID: categoryID, income: income, amount: reading.amount, currencyCode: reading.currencyCode, accountID: accountChoice.account?.objectID, repeatType: 0)

        guard let transaction = try? dataController.container.viewContext.existingObject(with: objectID) as? Transaction else {
            throw CustomError.coreDataSave
        }

        // Feature Lab: a new merchant with no category is given one by Apple Intelligence, when it's on.
        if categoryID == nil {
            await AutoCategorizer.shared.waitForCategory(of: transaction, upTo: 5)
        }

        return .result(dialog: income ? "Income successfully logged." : "Expense successfully logged.") {
            ShortcutTransactionView(transaction: transaction)
        }
    }
}

@available(iOS 16.4, *)
enum LogApplePayError: Swift.Error, CustomLocalizedStringResourceConvertible {
    case unreadableAmount(String)
    case noAmount

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noAmount:
            return "Wallet didn't share this payment's amount, so Dime didn't log it. Add it in Dime instead."
        case let .unreadableAmount(text):
            return "Dime couldn't find an amount in “\(text)”. In the automation, tap Amount and choose the transaction's Amount."
        }
    }
}

extension DataController {
    /// Seconds within which the same Apple Pay payment counts as logged already.
    static let applePayDuplicateWindow: TimeInterval = 120

    /// A transaction logged in the last couple of minutes with the same note, amount, currency and direction.
    func recentApplePayDuplicate(note: String, amount: Double, income: Bool, currencyCode: String) async -> NSManagedObjectID? {
        await readInBackground { context in
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            request.predicate = TransferPredicate.excluding(NSPredicate(
                format: "note ==[cd] %@ AND income == %@ AND amount > %@ AND amount < %@ AND currencyCode ==[c] %@ AND date >= %@",
                note, NSNumber(value: income), NSNumber(value: amount - 0.005), NSNumber(value: amount + 0.005),
                currencyCode, Date.now.addingTimeInterval(-Self.applePayDuplicateWindow) as NSDate
            ))
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            request.fetchLimit = 1

            return context.fetchReportingFailure(request).first?.objectID
        }
    }

    /// The category to log an Apple Pay payment under: the chosen one if it still exists, else the category of
    /// the latest transaction with the same note. Read in the background, like every Shortcuts lookup.
    func applePayCategory(chosen: UUID?, note: String, income: Bool) async -> NSManagedObjectID? {
        await readInBackground { context in
            if let chosen {
                let request: NSFetchRequest<Category> = Category.fetchRequest()
                request.predicate = NSPredicate(format: "id == %@", chosen as CVarArg)
                request.fetchLimit = 1

                if let category = context.fetchReportingFailure(request).first {
                    return category.objectID
                }
            }

            guard !note.isEmpty else {
                return nil
            }

            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            request.predicate = TransferPredicate.excluding(NSPredicate(
                format: "note ==[cd] %@ AND income == %@ AND category != nil AND date <= %@",
                note, NSNumber(value: income), Date.now as NSDate
            ))
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            request.fetchLimit = 1

            return context.fetchReportingFailure(request).first?.category?.objectID
        }
    }
}
