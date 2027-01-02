//
//  Accounts.swift
//  dime
//
//  Accounts and transfers. Built into the app, the widget and both intent extensions.
//

import CoreData
import Foundation

// MARK: - Main account

/// The account every transaction without an `Account` belongs to.
///
/// Main is never stored as an object. Transactions from before accounts existed, from older app versions still
/// syncing, and from accounts that were deleted all have no account, so they're all Main without anything having
/// to be migrated or backfilled. Two devices can't each create a Main and end up with duplicates.
enum MainAccount {
    /// Stands for Main wherever accounts are saved by key: budget scopes and the last used account.
    static let key = "main"

    static let nameKey = "mainAccountName"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")
    }

    static var defaultName: String {
        String(localized: "Main")
    }

    /// Main's name: the user's own, or "Main".
    static var name: String {
        let custom = defaults?.string(forKey: nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? defaultName : custom
    }

    /// Renames Main on this device and, through iCloud key-value storage, on the user's other devices.
    /// An empty name goes back to "Main".
    static func rename(to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = trimmed == defaultName ? "" : trimmed

        if stored.isEmpty {
            defaults?.removeObject(forKey: nameKey)
            NSUbiquitousKeyValueStore.default.removeObject(forKey: nameKey)
        } else {
            defaults?.set(stored, forKey: nameKey)
            NSUbiquitousKeyValueStore.default.set(stored, forKey: nameKey)
        }
    }

    static let symbolKey = "mainAccountSymbol"

    /// Main's icon: the user's own, or a wallet.
    static var symbol: String {
        let custom = defaults?.string(forKey: symbolKey) ?? ""
        return custom.isEmpty ? AccountIcons.defaultSymbol : custom
    }

    /// Changes Main's icon here and, through iCloud key-value storage, on the user's other devices.
    /// The default icon is stored as nothing, like the default name.
    static func setSymbol(_ newSymbol: String?) {
        let stored = newSymbol == AccountIcons.defaultSymbol ? nil : newSymbol

        if let stored, !stored.isEmpty {
            defaults?.set(stored, forKey: symbolKey)
            NSUbiquitousKeyValueStore.default.set(stored, forKey: symbolKey)
        } else {
            defaults?.removeObject(forKey: symbolKey)
            NSUbiquitousKeyValueStore.default.removeObject(forKey: symbolKey)
        }
    }

    /// The name and icon in iCloud key-value storage, by key. Reading it can wait on the system's sync
    /// daemon, so launch reads it off the main thread.
    static func iCloudValues() -> [String: String] {
        let store = NSUbiquitousKeyValueStore.default
        var values: [String: String] = [:]

        for key in [nameKey, symbolKey] {
            if let value = store.string(forKey: key), !value.isEmpty {
                values[key] = value
            }
        }

        return values
    }

    /// Takes the name and icon another device set, as `iCloudValues()` read them. On the main thread, since
    /// views read these defaults. At launch iCloud may not have delivered anything yet, so a missing value only
    /// clears this device's when iCloud says it changed. Returns whether the name or icon changed.
    @discardableResult
    static func adopt(_ values: [String: String], clearingIfMissing: Bool) -> Bool {
        let before = (name, symbol)

        for key in [nameKey, symbolKey] {
            if let value = values[key] {
                defaults?.set(value, forKey: key)
            } else if clearingIfMissing {
                defaults?.removeObject(forKey: key)
            }
        }

        return before != (name, symbol)
    }
}

// MARK: - Icons

/// The SF Symbols an account can have. A short list rather than the whole catalogue: each means something
/// for money, and each is drawn alone, without colour, so accounts never look like categories.
enum AccountIcons {
    /// Main's, and an account's that has none and whose name suggests nothing.
    static let defaultSymbol = "wallet.bifold"

    /// In the order the picker shows them: where money is kept, what it's kept for, then what it's for in life.
    static let all = [
        "wallet.bifold", "creditcard", "banknote", "building.columns", "giftcard", "iphone",
        "lock", "umbrella", "chart.line.uptrend.xyaxis", "chart.pie", "archivebox", "star",
        "house", "car", "airplane", "globe", "briefcase", "building.2",
        "person.2", "person", "heart", "gift", "graduationcap", "pawprint"
    ]

    /// An icon that suits an account's name, for accounts made without picking one, such as by an import
    /// or from a suggestion.
    static func guess(for name: String) -> String {
        let lowered = name.lowercased()

        // The suggested names, in the user's language.
        let suggested = [
            (String(localized: "Credit Card"), "creditcard"),
            (String(localized: "Debit Card"), "creditcard"),
            (String(localized: "Savings"), "building.columns"),
            (String(localized: "Cash"), "banknote")
        ]

        if let match = suggested.first(where: { lowered.contains($0.0.lowercased()) }) {
            return match.1
        }

        // Whole words, so "car" doesn't match "card".
        let words = Set(lowered.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })

        for (keywords, symbol) in keywordSymbols where keywords.contains(where: { $0.contains(" ") ? lowered.contains($0) : words.contains($0) }) {
            return symbol
        }

        return defaultSymbol
    }

    private static let keywordSymbols: [(keywords: [String], symbol: String)] = [
        (["gift card", "giftcard", "voucher"], "giftcard"),
        (["card", "credit", "debit", "visa", "mastercard", "amex"], "creditcard"),
        (["emergency", "rainy day"], "umbrella"),
        (["invest", "investment", "investments", "broker", "brokerage", "stocks", "shares", "isa", "pension", "retirement", "401k", "crypto"], "chart.line.uptrend.xyaxis"),
        (["savings", "saving", "bank", "checking", "chequing", "current"], "building.columns"),
        (["cash"], "banknote"),
        (["paypal", "venmo", "revolut", "wise", "monzo", "phone"], "iphone"),
        (["travel", "holiday", "holidays", "vacation", "trip"], "airplane"),
        (["home", "house", "rent", "mortgage"], "house"),
        (["car", "auto"], "car"),
        (["business", "work", "company"], "briefcase"),
        (["joint", "family", "shared", "household"], "person.2"),
        (["school", "college", "university", "tuition", "education"], "graduationcap"),
        (["gift", "gifts"], "gift"),
        (["pet", "pets", "dog", "cat"], "pawprint")
    ]
}

// MARK: - Goals and debts

/// What an account is for, stored as `Account.kind`. Goals and debts are accounts, so money moves into them with
/// transfers, which spending and income already leave out. A kind this version doesn't know reads as an
/// everyday account, so nothing a newer version writes can hide an account here.
enum AccountKind: Int16 {
    case everyday = 0
    /// Money set aside: a balance that grows towards a target, or by an amount every month.
    case goal = 1
    /// Money owed, such as a loan or a card: a balance below zero that payments bring back up.
    case debt = 2

    /// Matches the accounts of this kind. Everyday matches any kind it doesn't know too.
    var predicate: NSPredicate {
        switch self {
        case .everyday:
            // Nil too: an account synced from a version before kinds may arrive without one.
            return NSPredicate(format: "kind == nil OR (kind != %d AND kind != %d)", AccountKind.goal.rawValue, AccountKind.debt.rawValue)
        case .goal, .debt:
            return NSPredicate(format: "kind == %d", rawValue)
        }
    }
}

extension Account {
    var accountKind: AccountKind {
        get { AccountKind(rawValue: kind) ?? .everyday }
        set { kind = newValue.rawValue }
    }

    var isGoal: Bool {
        accountKind == .goal
    }

    var isDebt: Bool {
        accountKind == .debt
    }

    /// Matches the accounts a budget can be limited to: everyday accounts and debts, such as a card. Spending from a
    /// goal never counts towards a budget.
    static var budgetablePredicate: NSPredicate {
        NSPredicate(format: "kind == nil OR kind != %d", AccountKind.goal.rawValue)
    }
}

enum GoalPredicate {
    /// Leaves out spending from a goal. Budgets use it: the money was set aside when it moved into the goal,
    /// so spending it later doesn't count against this period's budget. Insights still count it as spending.
    static var notFromGoals: NSPredicate {
        NSPredicate(format: "%K == nil OR account.kind == nil OR account.kind != %d", #keyPath(Transaction.account), AccountKind.goal.rawValue)
    }
}

enum DeleteAccountFate {
    case move(to: AccountChoice)
    case delete
}

// MARK: - Choosing an account

/// An account a transaction can be in: Main, or one of the user's accounts.
enum AccountChoice: Hashable, Identifiable {
    case main
    case account(Account)

    init(_ account: Account?) {
        if let account {
            self = .account(account)
        } else {
            self = .main
        }
    }

    var account: Account? {
        if case let .account(account) = self {
            return account
        }
        return nil
    }

    var isMain: Bool {
        account == nil
    }

    /// Saved in budget scopes and preferences. An account's id, or "main".
    var key: String {
        switch self {
        case .main:
            return MainAccount.key
        case let .account(account):
            return account.key
        }
    }

    var id: String {
        key
    }

    var name: String {
        account?.wrappedName ?? MainAccount.name
    }

    /// The SF Symbol saved for the account. Draw it with `AccountIconView`, which stands in for one this iOS lacks.
    var symbol: String {
        account?.wrappedSymbol ?? MainAccount.symbol
    }

    /// Matches the transactions in this account.
    var predicate: NSPredicate {
        if let account {
            return NSPredicate(format: "%K == %@", #keyPath(Transaction.account), account)
        }
        return NSPredicate(format: "%K == nil", #keyPath(Transaction.account))
    }
}

/// The accounts whose balances don't show in the Log, by `AccountChoice.key`. Only their lines go: they keep their
/// logs, and still count in the net worth.
struct HiddenBalances: Equatable {
    /// Nothing is saved here until someone picks.
    static let storageKey = "hiddenBalances"

    private var keys: Set<String>

    /// What's `stored`, or before anything was picked, every one of `choices` but Main and the newest account.
    init(stored: String?, of choices: [AccountChoice]) {
        if let stored {
            keys = Set(stored.split(separator: ",").map(String.init))
        } else {
            let newest = Self.newest(of: choices)
            keys = Set(choices.filter { !$0.isMain && $0 != newest }.map(\.key))
        }
    }

    /// The everyday account created last, or the goal or debt, for someone with no others.
    private static func newest(of choices: [AccountChoice]) -> AccountChoice? {
        let accounts = choices.compactMap(\.account)
        let everyday = accounts.filter { $0.accountKind == .everyday }
        // Accounts created together, as an import does, go by their order.
        return (everyday.isEmpty ? accounts : everyday)
            .max { ($0.dateCreated ?? .distantPast, $0.order) < ($1.dateCreated ?? .distantPast, $1.order) }
            .map(AccountChoice.account)
    }

    /// How they're saved.
    var stored: String {
        keys.sorted().joined(separator: ",")
    }

    func contains(_ choice: AccountChoice) -> Bool {
        keys.contains(choice.key)
    }

    mutating func set(_ choice: AccountChoice, hidden: Bool) {
        if hidden {
            keys.insert(choice.key)
        } else {
            keys.remove(choice.key)
        }
    }

    func shown(of choices: [AccountChoice]) -> [AccountChoice] {
        choices.filter { !contains($0) }
    }

    /// How many of `choices` are hidden. An account that was hidden and then deleted isn't counted.
    func count(of choices: [AccountChoice]) -> Int {
        choices.filter(contains).count
    }
}

extension Account {
    var wrappedName: String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Account") : trimmed
    }

    /// Its icon, or one guessed from its name for an account that has none.
    var wrappedSymbol: String {
        let stored = (symbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return stored.isEmpty ? AccountIcons.guess(for: wrappedName) : stored
    }

    /// Accounts are matched by id everywhere they're saved by key, so one made before ids (never, today) still has a key.
    var key: String {
        id?.uuidString ?? objectID.uriRepresentation().absoluteString
    }

    var transactionCount: Int {
        transactions?.count ?? 0
    }

    /// Order, then key, so devices that synced accounts with the same order still agree.
    ///
    /// Each key is worked out once up front. `key` builds a UUID string (or an object URI), and reading it inside
    /// the comparator did that n log n times on the main thread, enough to hang a Shortcuts account lookup
    /// (DIME-IOS-8S).
    static func sortedForDisplay(_ accounts: [Account]) -> [Account] {
        accounts
            .map { (order: $0.order, key: $0.key, account: $0) }
            .sorted { ($0.order, $0.key) < ($1.order, $1.key) }
            .map(\.account)
    }
}

// MARK: - Scopes

/// Which accounts something counts, such as a budget. Saved as a comma-separated list of account keys;
/// nothing saved means every account, so budgets from before accounts existed keep counting everything.
struct AccountScope: Equatable, Hashable {
    /// Nil for every account.
    let keys: Set<String>?

    static let all = AccountScope(keys: nil)

    init(keys: Set<String>?) {
        if let keys, !keys.isEmpty {
            self.keys = keys
        } else {
            self.keys = nil
        }
    }

    init(storage: String?) {
        let keys = (storage ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        self.init(keys: Set(keys))
    }

    init(_ choices: [AccountChoice]) {
        self.init(keys: Set(choices.map(\.key)))
    }

    var isAll: Bool {
        keys == nil
    }

    /// Sorted, so saving the same scope twice gives the same string.
    var storage: String? {
        keys.map { $0.sorted().joined(separator: ",") }
    }

    func includes(_ choice: AccountChoice) -> Bool {
        keys?.contains(choice.key) ?? true
    }

    /// The scope without accounts that no longer exist. A scope left with none counts every account
    /// rather than nothing, so deleting accounts can never make a budget silently stop counting.
    func resolved(existingAccountKeys: Set<String>) -> AccountScope {
        guard let keys else {
            return .all
        }

        let remaining = keys.filter { $0 == MainAccount.key || existingAccountKeys.contains($0) }
        return AccountScope(keys: remaining)
    }

    /// Matches transactions in the scope, or nil for every account.
    ///
    /// Transactions of a deleted account have moved to Main, so they count wherever Main does.
    func predicate(existingAccountKeys: Set<String>) -> NSPredicate? {
        guard let keys = resolved(existingAccountKeys: existingAccountKeys).keys else {
            return nil
        }

        var predicates = [NSPredicate]()

        if keys.contains(MainAccount.key) {
            predicates.append(NSPredicate(format: "%K == nil", #keyPath(Transaction.account)))
        }

        let ids = keys.compactMap(UUID.init(uuidString:))

        if !ids.isEmpty {
            predicates.append(NSPredicate(format: "%K IN %@", "account.id", ids as NSArray))
        }

        return NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
    }

    /// The scope's predicate against the accounts in a context, or nil for every account.
    func predicate(in context: NSManagedObjectContext) -> NSPredicate? {
        guard !isAll else {
            return nil
        }

        return predicate(existingAccountKeys: AccountScope.accountKeys(in: context))
    }

    static func accountKeys(in context: NSManagedObjectContext) -> Set<String> {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        return Set(context.fetchReportingFailure(request).map(\.key))
    }
}

// MARK: - Currencies

/// An account's currency is the one its balance is kept and shown in, and the default for what's added to it. It
/// doesn't label anything: each transaction names its own currency, and an account can hold several.
///
/// - Main is always in the main currency.
/// - An account without a currency is in the main currency too, whatever that is: every account before 3.3, so
///   migrating writes nothing.
/// - A balance adds up what's in the account in its currency, each transaction at the rate on its own date, when the
///   money moved. Totals across accounts, such as the net worth, then take each balance at the latest rate.
///   Accounts in the main currency add up exactly as before.
extension Account {
    /// The account's currency, in upper case. `mainCurrency` for an account without one.
    func currency(mainCurrency: String) -> String {
        let stored = (currencyCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return stored.isEmpty ? mainCurrency.uppercased() : stored
    }

    /// Converts into this account's currency, with `converter`'s rates. Amounts without a currency are still in the
    /// main currency.
    func ledgerConverter(from converter: CurrencyConverter) -> CurrencyConverter {
        converter.converting(into: currency(mainCurrency: converter.unlabelledCurrency))
    }
}

extension AccountChoice {
    /// Main's is always the main currency.
    func currency(mainCurrency: String) -> String {
        account?.currency(mainCurrency: mainCurrency) ?? mainCurrency.uppercased()
    }
}

/// The accounts whose currency isn't the main currency, by `AccountChoice.key`. Empty for almost everyone, and then
/// every total adds up as it always did.
struct AccountCurrencies: Equatable {
    var byKey: [String: String] = [:]

    var isEmpty: Bool {
        byKey.isEmpty
    }

    /// The currency of the account `key` names, or nil for one in the main currency.
    func foreignCurrency(of key: String) -> String? {
        byKey[key]
    }

    static func load(in context: NSManagedObjectContext, mainCurrency: String) -> AccountCurrencies {
        let request: NSFetchRequest<Account> = Account.fetchRequest()
        request.predicate = NSPredicate(format: "%K != nil", #keyPath(Account.currencyCode))
        var currencies = AccountCurrencies()
        let main = mainCurrency.uppercased()

        for account in context.fetchReportingFailure(request) where !account.isDeleted {
            let currency = account.currency(mainCurrency: main)
            if currency != main {
                currencies.byKey[account.key] = currency
            }
        }

        return currencies
    }
}

extension Sequence where Element == Transaction {
    /// What these transactions add to the accounts they're in, together, in the converter's currency: each in its
    /// account's currency at the rate on its date, then at the latest rate (see `CurrencyConverter.heldAmount`).
    /// Expenses subtract. With every account in the main currency it's `total(using:signed: true)`, to the bit.
    func heldTotal(using converter: CurrencyConverter, currencies: AccountCurrencies, now: Date = Date()) -> MoneyTotal {
        guard !currencies.isEmpty else {
            return total(using: converter, signed: true)
        }

        var total = MoneyTotal()

        for transaction in self {
            let entry = transaction.money
            let value: Double
            if let currency = currencies.foreignCurrency(of: AccountChoice(transaction.account).key) {
                value = converter.heldAmount(of: entry, inAccountCurrency: currency, now: now, report: &total.report)
            } else {
                value = converter.amount(of: entry, report: &total.report)
            }

            if entry.income {
                total.value += value
            } else {
                total.value -= value
            }
        }

        return total
    }
}

// MARK: - Transfers

/// A transfer is two transactions sharing a `transferID`: an expense leaving one account and an income arriving
/// in the other. Keeping both legs as transactions lets each account's list and totals include it, while
/// spending, income, budgets and insights leave every transfer out.
enum TransferPredicate {
    /// Leaves transfers out. Every total of spending or income uses this: moving money between accounts is
    /// neither, and counting it would inflate both.
    static var excluded: NSPredicate {
        NSPredicate(format: "%K == nil", #keyPath(Transaction.transferID))
    }

    /// Adds `excluded` to a predicate.
    static func excluding(_ predicate: NSPredicate?) -> NSPredicate {
        guard let predicate else {
            return excluded
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, excluded])
    }
}

extension Sequence where Element == Transaction {
    /// Each transfer once, for lists that span every account: by its outgoing leg, or by its incoming leg when
    /// the outgoing one isn't among these, such as one deleted on a device from before transfers. Both legs
    /// share a date, so a list by date has both unless one is gone. Not done in a fetch, which can't tell.
    func oneLegPerTransfer() -> [Transaction] {
        let transactions = Array(self)
        let outgoing = Set(transactions.compactMap { $0.isTransfer && !$0.income ? $0.transferID : nil })

        return transactions.filter { transaction in
            guard transaction.income, let transferID = transaction.transferID else {
                return true
            }
            return !outgoing.contains(transferID)
        }
    }
}

extension Transaction {
    var isTransfer: Bool {
        transferID != nil
    }

    var accountChoice: AccountChoice {
        AccountChoice(account)
    }

    var accountName: String {
        accountChoice.name
    }

    /// The other leg of a transfer, or nil when this isn't one or the other leg hasn't synced yet.
    var transferCounterpart: Transaction? {
        guard let transferID, let context = managedObjectContext else {
            return nil
        }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K == %@ AND self != %@", #keyPath(Transaction.transferID), transferID as CVarArg, self)
        request.fetchLimit = 1
        return context.fetchReportingFailure(request).first
    }

    /// Where a transfer's money comes from and goes to. Nil when this isn't a transfer.
    /// A leg whose other half hasn't synced yet still names its own side.
    var transferAccounts: (from: AccountChoice?, to: AccountChoice?)? {
        guard isTransferBetweenAccounts else {
            return nil
        }

        let counterpart = transferCounterpart?.accountChoice

        if income {
            return (counterpart, accountChoice)
        }
        return (accountChoice, counterpart)
    }

    /// "Main → Savings", for a transfer.
    ///
    /// Log rows read this two or three times each while drawing. Every read used to fetch the other leg, a scan of
    /// every transaction since `transferID` has no index, and a list of transfers held the main thread for seconds
    /// (DIME-IOS-88). On the main thread it now looks the leg up in `TransferLegIndex`, built once per change.
    var transferTitle: String? {
        guard let accounts = shownTransferAccounts else {
            return nil
        }

        let from = accounts.from?.name ?? "…"
        let to = accounts.to?.name ?? "…"
        return "\(from) → \(to)"
    }

    /// `transferAccounts` for lists and search, which ask for every row: looked up in `TransferLegIndex`.
    var shownTransferAccounts: (from: AccountChoice?, to: AccountChoice?)? {
        guard isTransferBetweenAccounts else {
            return nil
        }

        let counterpart: Transaction?
        if let indexed = TransferLegIndex.counterpart(of: self) {
            counterpart = indexed
        } else {
            counterpart = transferCounterpart
        }
        let other = counterpart?.accountChoice
        return income ? (other, accountChoice) : (accountChoice, other)
    }
}

/// Every transfer leg in the view context, by transfer, for drawing transfer titles without a fetch per row.
/// Thrown away whenever the context's objects change, and built again on the next read. Only the view context
/// on the main thread uses it; saving, deleting and editing a transfer still fetch the other leg directly.
final class TransferLegIndex {
    private static let userInfoKey = "dime.transferLegIndex"

    private var legs: [UUID: [NSManagedObjectID]]?
    private var observer: NSObjectProtocol?

    private init(context: NSManagedObjectContext) {
        observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: context, queue: nil
        ) { [weak self] _ in
            self?.legs = nil
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// `.some(leg)` with the other leg, or `.some(nil)` when it hasn't synced yet, for a transfer in a main-queue
    /// context on the main thread. Plain nil everywhere else, where the caller fetches the leg itself.
    static func counterpart(of transaction: Transaction) -> Transaction?? {
        guard Thread.isMainThread, let transferID = transaction.transferID, let context = transaction.managedObjectContext,
              context.concurrencyType == .mainQueueConcurrencyType else {
            return nil
        }

        let index: TransferLegIndex
        if let existing = context.userInfo[userInfoKey] as? TransferLegIndex {
            index = existing
        } else {
            index = TransferLegIndex(context: context)
            context.userInfo[userInfoKey] = index
        }

        let legs = index.legs ?? index.build(in: context)
        guard let otherID = legs[transferID]?.first(where: { $0 != transaction.objectID }),
              let other = try? context.existingObject(with: otherID) as? Transaction, !other.isGone else {
            return .some(nil)
        }
        return .some(other)
    }

    private func build(in context: NSManagedObjectContext) -> [UUID: [NSManagedObjectID]] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K != nil", #keyPath(Transaction.transferID))

        var built: [UUID: [NSManagedObjectID]] = [:]
        for leg in context.fetchReportingFailure(request) {
            guard let transferID = leg.transferID else { continue }
            built[transferID, default: []].append(leg.objectID)
        }

        legs = built
        return built
    }
}

// MARK: - Balance adjustments

/// A balance adjustment brings an account in Dime back in line with the real one: the difference between the balance
/// someone typed and the one Dime had, logged on a date like any transaction.
///
/// It's one transaction whose `transferID` is its own `id`. Having a `transferID` leaves it out of spending, income,
/// budgets and insights everywhere transfers are left out (`TransferPredicate`, `isTransfer`), while balances and the
/// net worth count it like any other money in or out of the account. No other transaction can match it: a transfer's
/// two legs share an ID that's neither of theirs. Devices on versions before 3.2.5 see it as a transfer whose other leg
/// hasn't synced, so it still only moves the balance there, and the store needs no new attribute.
enum BalanceAdjustmentPredicate {
    static var only: NSPredicate {
        NSPredicate(format: "%K != nil AND %K == %K", #keyPath(Transaction.transferID), #keyPath(Transaction.transferID), "id")
    }

    /// Everything but balance adjustments, for the lists that show only spending, income and transfers.
    static var excluded: NSPredicate {
        NSCompoundPredicate(notPredicateWithSubpredicate: only)
    }

    /// Adds `excluded` to a predicate.
    static func excluding(_ predicate: NSPredicate?) -> NSPredicate {
        guard let predicate else {
            return excluded
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, excluded])
    }
}

extension AccountChoice {
    /// Main and everyday accounts can have their balance adjusted. Goals and debts keep their own starting amounts.
    var adjustsBalance: Bool {
        (account?.accountKind ?? .everyday) == .everyday
    }
}

extension Transaction {
    /// See `BalanceAdjustmentPredicate`. `isTransfer` is true for it too, so it's never counted as spending or income.
    var isBalanceAdjustment: Bool {
        guard let transferID else {
            return false
        }
        return transferID == id
    }

    /// Money moved between two accounts: a transfer that isn't a balance adjustment.
    var isTransferBetweenAccounts: Bool {
        isTransfer && !isBalanceAdjustment
    }

    /// The adjustment with its sign: positive when it raised the balance.
    var signedAdjustment: Double {
        income ? amount : -amount
    }
}

extension TemplateTransaction {
    var accountChoice: AccountChoice {
        AccountChoice(account)
    }
}

// MARK: - Last used account

/// New transactions go into the account the last one went into, so logging a run of card purchases
/// doesn't mean picking the card each time.
enum AccountPreferences {
    static let lastUsedKey = "lastUsedAccount"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")
    }

    static func record(_ choice: AccountChoice) {
        defaults?.set(choice.key, forKey: lastUsedKey)
    }

    /// The last used account if it still exists, otherwise Main.
    static func lastUsed(among accounts: [Account]) -> AccountChoice {
        guard let key = defaults?.string(forKey: lastUsedKey), key != MainAccount.key else {
            return .main
        }

        return accounts.first { $0.key == key }.map(AccountChoice.account) ?? .main
    }
}

// MARK: - Budgets

extension RolloverBudget {
    var countedAccounts: AccountScope {
        get { AccountScope(storage: accountScope) }
        set { accountScope = newValue.storage }
    }

    /// Matches the transactions the budget counts: those in its accounts, and never spending from a goal.
    var accountPredicate: NSPredicate {
        guard let context = managedObjectContext, let accounts = countedAccounts.predicate(in: context) else {
            return GoalPredicate.notFromGoals
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [accounts, GoalPredicate.notFromGoals])
    }
}

// MARK: - Searching for transfers

/// Whether the search text names transfers, as "transfer", "transfers" or the start of either. A transfer has no
/// category, and "Transfer", which stands in for one, isn't stored, so matching stored text alone never finds it.
enum TransactionTransferSearch {
    /// In the app's language, and in English, as CSV files and many banks write it.
    static var words: [String] {
        [String(localized: "Transfer"), String(localized: "Transfers"), "Transfer", "Transfers"]
    }

    static func matches(_ query: String, words: [String] = words) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .anchored]

        return words.contains { word in
            guard let found = word.range(of: text, options: options) else { return false }
            // As with the filters search suggests, a word's start needs three letters. A whole word, like 转账, doesn't.
            return text.count > 2 || found.upperBound == word.endIndex
        }
    }
}
