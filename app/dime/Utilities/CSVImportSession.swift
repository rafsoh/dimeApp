//
//  CSVImportSession.swift
//  dime
//
//  An import between opening a file and adding its rows: how its columns read, which categories and accounts they go
//  into, and which rows Dime already has. The iPhone's and the Mac's import screens both draw this.
//

import CoreData
import Foundation

/// Where a file's account name goes: into an account Dime has (Main included), or a new one named as in the file.
enum ImportAccountChoice: Hashable {
    case create
    case existing(AccountChoice)
}

enum ImportCategoryChoice: Hashable {
    case create
    case existing(Category)
    /// Imported without a category.
    case uncategorised
}

struct CSVImportSession {
    var table: CSVTable?
    var mapping = ColumnMapping()
    var dateFormat = ""
    var dateFormatOptions: [String] = []
    var parsed = ImportParseResult(rows: [], skipped: [:])
    var categories: [Category] = []
    var choices: [ImportCategoryKey: ImportCategoryChoice] = [:]
    var incomeOverrides: [ImportCategoryKey: Bool] = [:]
    var accounts: [Account] = []
    /// What each account name in the file was linked to, by `ImportedRow.accountKey`.
    var accountLinks: [String: ImportAccountChoice] = [:]
    /// Where every row goes when the file doesn't name accounts.
    var destination: AccountChoice = .main
    var duplicateRows: Set<Int> = []
    var skipDuplicates = true

    /// Starts over with a file: its columns are matched, and every choice goes back to its default.
    mutating func load(_ table: CSVTable, from dataController: DataController) {
        self.table = table
        mapping = ColumnMapping.detect(in: table)
        categories = dataController.getAllCategories(income: false) + dataController.getAllCategories(income: true)
        accounts = dataController.accounts()
        accountLinks = [:]
        destination = .main
        choices = [:]
        incomeOverrides = [:]
        detectDateFormat()
        reparse()
    }

    // MARK: - Columns

    mutating func detectDateFormat() {
        guard let table, let column = mapping[.date] else {
            dateFormatOptions = []
            dateFormat = ""
            return
        }
        dateFormatOptions = ImportParsing.dateFormats(fitting: Array(table.column(column).prefix(200)))
        dateFormat = dateFormatOptions.first ?? ""
    }

    mutating func setDateFormat(_ format: String) {
        guard format != dateFormat else { return }
        dateFormat = format
        reparse()
    }

    mutating func reparse() {
        guard let table, mapping.isComplete, !dateFormat.isEmpty else {
            parsed = ImportParseResult(rows: [], skipped: [:])
            return
        }
        parsed = ImportParseResult.build(table: table, mapping: mapping, dateFormat: dateFormat)
    }

    // MARK: - Categories

    func income(for key: ImportCategoryKey) -> Bool {
        key.income ?? incomeOverrides[key] ?? false
    }

    func income(for row: ImportedRow) -> Bool {
        income(for: ImportCategoryKey(name: row.categoryName, income: row.income))
    }

    /// The user's choice while it still fits the category's type, otherwise a category with the same name, otherwise a new one.
    func choice(for key: ImportCategoryKey) -> ImportCategoryChoice {
        let income = income(for: key)

        switch choices[key] {
        case let .existing(category) where category.income == income:
            return .existing(category)
        case .create where !key.name.isEmpty:
            return .create
        case .uncategorised:
            return .uncategorised
        case .existing, .create, nil:
            break
        }

        // A row without a category name can't name a new category.
        if key.name.isEmpty {
            return .uncategorised
        }

        if let match = categories.first(where: { $0.income == income && $0.wrappedName.compare(key.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return .existing(match)
        }
        return .create
    }

    // MARK: - Accounts

    /// Whether the file names accounts, so each name is linked to one in Dime.
    var linksAccounts: Bool {
        mapping[.account] != nil && parsed.accountNames.contains { !$0.name.isEmpty }
    }

    /// Accounts get a step when the file names them, or when there's more than Main to put its rows in.
    /// Someone with only Main, importing a file without accounts, never sees accounts at all.
    var showsAccountsStep: Bool {
        linksAccounts || !accounts.isEmpty
    }

    var accountOptions: [AccountChoice] {
        [.main] + accounts.filter { !$0.isGone }.map(AccountChoice.account)
    }

    /// The account a name in the file already is: Main by its name, an account by its name, or Main by
    /// Dime's own name for it, which is what Dime's exports say when Main was never renamed.
    func matchedAccount(_ name: String) -> AccountChoice? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            return .main
        }

        func same(_ other: String) -> Bool {
            other.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }

        if same(MainAccount.name) {
            return .main
        }

        if let account = accounts.first(where: { !$0.isGone && same($0.wrappedName) }) {
            return .account(account)
        }

        if same(MainAccount.defaultName) || same("Main") {
            return .main
        }

        return nil
    }

    /// The user's link while its account still exists, otherwise an account with the same name, otherwise a new one.
    func accountChoice(for name: String) -> ImportAccountChoice {
        let key = ImportedRow.normalizedAccountName(name)

        switch accountLinks[key] {
        case let .existing(choice) where choice.account?.isGone != true:
            return .existing(choice)
        case .create where !key.isEmpty:
            return .create
        case .existing, .create, nil:
            break
        }

        return matchedAccount(name).map(ImportAccountChoice.existing) ?? .create
    }

    // MARK: - Duplicates

    var rowsToImport: [ImportedRow] {
        guard skipDuplicates, !duplicateRows.isEmpty else { return parsed.rows }
        return parsed.rows.enumerated().filter { !duplicateRows.contains($0.offset) }.map(\.element)
    }

    func duplicateKey(date: Date, amount: Double, note: String, income: Bool, currencyCode: String?, mainCurrency: String) -> String {
        let day = Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate
        // Kept as a Double: a stored amount too large for Int, once in cents, used to crash here (DIME-IOS-4H).
        let cents = (amount * 100).rounded()
        return "\(day)|\(cents)|\(note.trimmingCharacters(in: .whitespaces).lowercased())|\(income)|\((currencyCode ?? mainCurrency).uppercased())"
    }

    /// Rows that match a transaction already in Dime by day, amount, note and type. Each existing transaction matches
    /// one row, so repeated purchases in the file beyond what Dime has are still imported.
    mutating func findDuplicates(in dataController: DataController, mainCurrency: String) {
        let dates = parsed.rows.map(\.date)
        guard let first = dates.min(), let last = dates.max(),
              let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: last))
        else {
            duplicateRows = []
            return
        }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "date >= %@ AND date < %@", Calendar.current.startOfDay(for: first) as NSDate, end as NSDate)

        var existing: [String: Int] = [:]
        for transaction in dataController.results(for: request) {
            existing[duplicateKey(date: transaction.wrappedDate, amount: transaction.amount, note: transaction.wrappedNote, income: transaction.income, currencyCode: transaction.currencyCode, mainCurrency: mainCurrency), default: 0] += 1
        }

        var duplicates = Set<Int>()
        for (index, row) in parsed.rows.enumerated() {
            // Notes left empty are saved as the category's name.
            let savedNote = row.note.isEmpty ? row.categoryName : row.note
            let key = duplicateKey(date: row.date, amount: row.amount, note: savedNote, income: income(for: row), currencyCode: row.currencyCode, mainCurrency: mainCurrency)
            if let count = existing[key], count > 0 {
                existing[key] = count - 1
                duplicates.insert(index)
            }
        }
        duplicateRows = duplicates
    }

    // MARK: - Import

    /// Adds the rows, with any new categories and accounts, in one save. `colours` are the category colours to give
    /// out. Returns how many rows were added.
    func run(in dataController: DataController, colours: [String]) -> Int {
        let rows = rowsToImport
        guard !rows.isEmpty else { return 0 }
        let transactionsBefore = dataController.transactionCount()

        var created: [String: Category] = [:]
        var nextOrder: [Bool: Int64] = [
            false: (categories.filter { !$0.income }.map(\.order).max() ?? -1) + 1,
            true: (categories.filter { $0.income }.map(\.order).max() ?? -1) + 1
        ]
        var unusedColours = colours.filter { colour in !categories.contains { $0.wrappedColour == colour } }

        // Accounts as linked on the accounts step. A name linked to a new account makes it once; a file
        // that names no accounts goes into the one picked for it, Main unless there are others. An account
        // deleted meanwhile, such as by sync, can't be linked, so its rows go to Main.
        var createdAccounts: [String: Account] = [:]
        var nextAccountOrder = (dataController.accounts().map(\.order).max() ?? -1) + 1
        let usesLinks = linksAccounts
        let fileDestination = destination.account.flatMap { $0.isGone ? nil : $0 }

        func account(named name: String) -> Account? {
            guard usesLinks else {
                return fileDestination
            }

            switch accountChoice(for: name) {
            case let .existing(choice):
                return choice.account.flatMap { $0.isGone ? nil : $0 }
            case .create:
                let key = ImportedRow.normalizedAccountName(name)

                if let made = createdAccounts[key] {
                    return made
                }

                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let new = Account(context: dataController.container.viewContext)
                new.id = UUID()
                new.name = trimmed
                new.symbol = AccountIcons.guess(for: trimmed)
                new.dateCreated = Date.now
                new.order = nextAccountOrder
                nextAccountOrder += 1
                createdAccounts[key] = new
                return new
            }
        }

        // A leg without its other half is imported as an ordinary expense or income, so nothing is dropped.
        var pairedIndices = Set<Int>()

        for (outIndex, inIndex) in ImportedRow.transferPairs(in: rows) {
            pairedIndices.insert(outIndex)
            pairedIndices.insert(inIndex)

            let transferID = UUID()
            // Both legs move the same amount, in what it left in: without a currency, the currency of the
            // account it came from.
            let sent = rows[outIndex].currencyCode ?? dataController.currencyForNewTransaction(in: AccountChoice(account(named: rows[outIndex].accountName)))
            for (index, isIncome) in [(outIndex, false), (inIndex, true)] {
                let leg = rows[index]
                let transaction = dataController.insertTransaction(note: leg.note, category: nil, income: isIncome, amount: leg.amount, currencyCode: sent, account: account(named: leg.accountName), date: leg.date)
                transaction.transferID = transferID
            }
        }

        for (index, row) in rows.enumerated() where !pairedIndices.contains(index) {
            // In its account's currency when the file doesn't say, like anything new in the account.
            if row.isBalanceAdjustment, let income = row.income {
                let transaction = dataController.insertTransaction(note: row.note, category: nil, income: income, amount: row.amount, currencyCode: row.currencyCode, account: account(named: row.accountName), date: row.date)
                transaction.transferID = transaction.id
                continue
            }

            let key = ImportCategoryKey(name: row.categoryName, income: row.income)
            let income = income(for: key)
            let category: Category?

            switch choice(for: key) {
            case let .existing(existing):
                category = existing
            case .uncategorised:
                category = nil
            case .create:
                let createdKey = "\(row.categoryName.lowercased())|\(income)"
                if let match = created[createdKey] {
                    category = match
                } else {
                    let new = Category(context: dataController.container.viewContext)
                    new.id = UUID()
                    new.name = row.categoryName
                    new.emoji = ImportCategoryDefaults.emoji(for: row.categoryName, income: income)
                    new.dateCreated = Date.now
                    new.income = income
                    new.order = nextOrder[income] ?? 0
                    nextOrder[income] = new.order + 1
                    if income {
                        new.colour = "#76FBB1"
                    } else {
                        new.colour = unusedColours.isEmpty ? colours[created.count % colours.count] : unusedColours.removeFirst()
                    }
                    created[createdKey] = new
                    category = new
                }
            }

            _ = dataController.insertTransaction(note: row.note, category: category, income: income, amount: row.amount, currencyCode: row.currencyCode, account: account(named: row.accountName), date: row.date)
        }

        dataController.save()
        dataController.refreshExchangeRates()
        DataIntegrityLog.breadcrumb(
            "csv import finished",
            numbers: [
                "rows": rows.count,
                "categoriesCreated": created.count,
                "accountsCreated": createdAccounts.count,
                "transactionsBefore": transactionsBefore,
                "transactionsAfter": dataController.transactionCount()
            ]
        )

        return rows.count
    }
}

extension CSVTable {
    /// Spreadsheet apps often save CSVs in a legacy encoding.
    static func text(from data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }
}
