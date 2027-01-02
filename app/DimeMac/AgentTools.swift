//
//  AgentTools.swift
//  DimeMac
//
//  What an AI agent can ask Dime for (see AgentConnector.swift). Every figure comes from the rules the rest of the app
//  uses: what counts as spending, conversion at each day's rate, budget rollover, and the person's own months and weeks.
//

import CoreData
import Foundation

/// Said to the agent, in English, as everything the connector sends is.
struct AgentToolError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

@MainActor
final class AgentTools {
    private let container: NSPersistentContainer
    private var context: NSManagedObjectContext { container.viewContext }
    private let storeURL: URL?

    init() throws {
        if MacDemo.isRequested {
            let data = DataController.shared
            MacDemo.seed(data)
            container = data.container
            storeURL = nil
            return
        }
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CurrencyConverter.appGroup) else {
            throw AgentToolError("Dime couldn't find its data on this Mac.")
        }
        let url = folder.appendingPathComponent("Main.sqlite")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AgentToolError("There is no Dime data on this Mac yet. Ask the user to open Dime once, then try again.")
        }
        container = NSPersistentContainer(name: "MainModel")
        storeURL = url
        try Self.checkVersion(of: url, model: container.managedObjectModel)

        let description = NSPersistentStoreDescription(url: url)
        description.isReadOnly = true
        description.shouldMigrateStoreAutomatically = false
        description.shouldInferMappingModelAutomatically = false
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        // The app writes to the same file: always read what's there now.
        container.viewContext.stalenessInterval = 0
    }

    /// The app updates the store to its own version. Before that, or once a newer Dime has, this copy can't read it.
    private static func checkVersion(of url: URL, model: NSManagedObjectModel) throws {
        if StoreSnapshot.needsMigration(storeAt: url, to: model) {
            throw AgentToolError("Dime was updated. Ask the user to open Dime once, then restart this agent session.")
        }
    }

    // MARK: Definitions

    static let names = Set((definitions + writing).compactMap { $0["name"] as? String })

    /// For agents the person lets make changes.
    static let writing: [[String: Any]] = {
        let date: [String: Any] = ["type": "string", "description": "YYYY-MM-DD, or YYYY-MM-DD HH:MM, in the user's time zone."]
        let amount: [String: Any] = ["type": "number", "exclusiveMinimum": 0]
        let name: [String: Any] = ["type": "string", "maxLength": 200, "description": "What the user would call it, such as the shop."]
        let currency: [String: Any] = ["type": "string", "description": "A code such as USD."]
        let category: [String: Any] = ["type": "string", "description": "An existing category's name, of the same type. \"No Category\" for none."]
        let account: [String: Any] = ["type": "string", "description": "An existing account's name."]
        let id: [String: Any] = ["type": "string", "description": "From search_transactions."]
        let version: [String: Any] = ["type": "string", "description": "From the same search. It guards against changing something the user has edited since."]
        let asks = " Dime asks the user first, unless they gave this agent full access."
        func annotations(_ title: String, destructive: Bool, readOnly: Bool = false) -> [String: Any] {
            ["title": title, "readOnlyHint": readOnly, "destructiveHint": destructive, "idempotentHint": false, "openWorldHint": false]
        }
        func tool(_ name: String, _ title: String, _ description: String, list: String, _ properties: [String: [String: Any]], required: [String], destructive: Bool) -> [String: Any] {
            let item: [String: Any] = ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
            let items: [String: Any] = ["type": "array", "items": item, "minItems": 1, "maxItems": AgentChanges.mostInRequest]
            return ["name": name, "title": title, "description": description,
                    "inputSchema": ["type": "object", "properties": [list: items], "required": [list], "additionalProperties": false] as [String: Any],
                    "annotations": annotations(title, destructive: destructive)]
        }
        func single(_ name: String, _ title: String, _ description: String, _ properties: [String: [String: Any]], required: [String], destructive: Bool = true, readOnly: Bool = false) -> [String: Any] {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any],
             "annotations": annotations(title, destructive: destructive, readOnly: readOnly)]
        }
        return [
            tool("add_transactions", "Add transactions",
                 "Adds expenses, income or transfers between the user's accounts. All are added, or none. Check with search_transactions that they aren't there already. Dime asks the user first about more than \(AgentChanges.mostAtOnce) at once, or any that repeat.",
                 list: "transactions",
                 ["name": name, "amount": amount, "type": ["type": "string", "enum": ["expense", "income", "transfer"], "default": "expense"],
                  "date": date.merging(["description": "YYYY-MM-DD, or YYYY-MM-DD HH:MM, in the user's time zone. Leave out for now."]) { $1 },
                  "currency": currency.merging(["description": "A code such as USD. Leave out for the account's own."]) { $1 }, "category": category,
                  "account": account.merging(["description": "An existing account's name. For a transfer, where it comes from. Leave out for the main one."]) { $1 },
                  "to_account": ["type": "string", "description": "For a transfer only: where it goes."],
                  "repeats": ["type": "string", "enum": ["day", "week", "month"], "description": "For one that repeats from its date on, which must be today or later. Leave out for once."],
                  "repeat_every": ["type": "integer", "minimum": 1, "maximum": 365, "default": 1, "description": "Every how many. 12 with month is every year."],
                  "repeat_ends": ["type": "string", "description": "Last day it can repeat, YYYY-MM-DD. Leave out for no end."]],
                 required: ["amount"], destructive: false),
            tool("edit_transactions", "Edit transactions",
                 "Changes transactions. Give only what changes. All are changed, or none. Not transfers or repeating ones. Dime asks the user first about more than \(AgentChanges.mostAtOnce) at once.",
                 list: "changes",
                 ["id": id, "version": version,
                  "name": name, "amount": amount, "date": date, "currency": currency, "category": category, "account": account],
                 required: ["id", "version"], destructive: true),
            tool("delete_transactions", "Delete transactions",
                 "Deletes transactions. A transfer goes with both its sides. All are deleted, or none." + asks,
                 list: "transactions", ["id": id, "version": version], required: ["id", "version"], destructive: true),
            tool("stop_recurring", "Stop recurring transactions",
                 "Stops transactions repeating. What's logged already stays." + asks,
                 list: "transactions", ["id": ["type": "string", "description": "From get_recurring."], "version": ["type": "string", "description": "From the same answer."]],
                 required: ["id", "version"], destructive: true),
            single("set_budget", "Add or change a budget",
                   "Sets the one budget for everything, or for a category or group. Give only what changes. Amounts are in the primary currency." + asks,
                   ["for": ["type": "string", "description": "\"Overall\", or the name of an expense category or group."], "amount": amount,
                    "period": ["type": "string", "enum": ["day", "week", "month", "year"], "description": "How often it starts again. A new budget is monthly."],
                    "rollover": ["type": "boolean", "description": "Whether what's left carries into the next period."]], required: ["for"]),
            single("delete_budget", "Delete a budget", "Deletes a budget. Its category and transactions stay." + asks,
                   ["for": ["type": "string", "description": "\"Overall\", or the name of a category or group, from get_budgets."]], required: ["for"]),
            single("set_goal", "Add or change a goal",
                   "Changes the saving goal with this name, or adds one. Give only what changes. To put money in or take it out, use add_transactions with a transfer." + asks,
                   ["name": name, "new_name": ["type": "string", "maxLength": 200, "description": "To rename it."], "target": amount,
                    "monthly": ["type": "boolean", "description": "Whether the target is for each month."],
                    "deadline": ["type": "string", "description": "YYYY-MM-DD, or \"none\"."],
                    "saved": ["type": "number", "minimum": 0, "description": "For a new one: what's in it already."],
                    "currency": ["type": "string", "description": "For a new one: a code such as USD. Leave out for the primary one."]], required: ["name"]),
            single("set_debt", "Add or change a debt",
                   "Changes the debt with this name, or adds one. Give only what changes. To pay some of it, use add_transactions with a transfer to it." + asks,
                   ["name": name, "new_name": ["type": "string", "maxLength": 200, "description": "To rename it."],
                    "owed": ["type": "number", "exclusiveMinimum": 0, "description": "For a new one: what's owed today."],
                    "interest_rate": ["type": "number", "minimum": 0, "description": "Percent a year, such as 4.5."],
                    "monthly_payment": ["type": "number", "minimum": 0],
                    "currency": ["type": "string", "description": "For a new one: a code such as USD. Leave out for the primary one."]], required: ["name"]),
            single(checking, "Check on a question to the user",
                   "Waits for the user's answer to a change that Dime is asking them about. Only for a request_id that another tool gave.",
                   ["request_id": ["type": "string"]], required: ["request_id"], destructive: false, readOnly: true),
        ]
    }()

    static let definitions: [[String: Any]] = {
        let from: [String: Any] = ["type": "string", "description": "First day, YYYY-MM-DD, in the user's time zone. Leave out for no limit."]
        let to: [String: Any] = ["type": "string", "description": "Last day, included, YYYY-MM-DD. Leave out for up to now."]
        let categories: [String: Any] = ["type": "array", "items": ["type": "string"],
                                         "description": "Only these categories, by name. A group's name means all its categories. \"No Category\" means uncategorised."]
        let accounts: [String: Any] = ["type": "array", "items": ["type": "string"], "description": "Only these accounts, by name."]
        func tool(_ name: String, _ title: String, _ description: String, _ properties: [String: [String: Any]] = [:]) -> [String: Any] {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "additionalProperties": false] as [String: Any],
             "annotations": ["title": title, "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false] as [String: Any]]
        }
        return [
            tool("get_overview", "Overview",
                 "The user's primary currency, accounts with balances, net worth, category names, how far back the data goes, and spending and income so far this month. Call this first."),
            tool("search_transactions", "Search transactions",
                 "Lists transactions, newest first, with the count and totals of everything that matched, not only the rows returned. A transfer is one row.",
                 ["from": from, "to": ["type": "string", "description": "Last day, included, YYYY-MM-DD. Leave out for up to now. A later day includes upcoming transactions, which are marked and never counted in totals."],
                  "text": ["type": "string", "description": "Words in the transaction's name, category or account."],
                  "type": ["type": "string", "enum": Kind.allCases.map(\.rawValue)],
                  "categories": categories, "accounts": accounts,
                  "min_amount": ["type": "number", "description": "In the primary currency."],
                  "max_amount": ["type": "number", "description": "In the primary currency."],
                  "sort": ["type": "string", "enum": ["newest", "largest"], "default": "newest"],
                  "limit": ["type": "integer", "minimum": 1, "maximum": 200, "default": 50],
                  "offset": ["type": "integer", "minimum": 0, "default": 0, "description": "Rows to skip: next_offset from the last page."]]),
            tool("summarize_transactions", "Summarize transactions",
                 "Adds up spending or income over any dates, grouped by category, category group, account, transaction name, or period. Weeks and months follow the user's own start days. Best for totals, comparisons and trends.",
                 ["from": from, "to": to,
                  "type": ["type": "string", "enum": ["expense", "income"], "default": "expense"],
                  "group_by": ["type": "string", "enum": Grouping.allCases.map(\.rawValue), "default": "category"],
                  "categories": categories, "accounts": accounts,
                  "text": ["type": "string", "description": "Words in the transaction's name, category or account."],
                  "limit": ["type": "integer", "minimum": 1, "maximum": 400, "default": 100, "description": "Most groups to return: the largest, or the latest periods."]]),
            tool("get_budgets", "Budgets",
                 "Every budget in its current period: the amount, what carried over, what's spent and what's left."),
            tool("get_goals_and_debts", "Goals and debts",
                 "Saving goals with their progress and deadline, and debts with what's owed, interest rate and expected payoff."),
            tool("get_recurring", "Recurring transactions",
                 "Repeating expenses, income and transfers: how often, when next, and what each averages a month."),
        ]
    }()

    func call(_ name: String, _ arguments: [String: Any], from agent: ConnectedAgent) throws -> [String: Any] {
        if Self.changing.contains(name) {
            // Only the demo gets here: with real data the connector passes these to the app.
            let request = try Self.request(name, arguments, from: agent)
            return try Self.result(of: request, .answered(AgentChanges.shared.answerInDemo(request, from: agent)))
        }
        #if DEBUG
        if Self.isUndoCheck(name), let text = arguments["text"] as? String {
            // How connecting edits an agent's settings file.
            return ["text": (try? arguments["toml"] as? Bool == true ? AgentSetupFile.toml(text, key: "k") : AgentSetupFile.json(text, key: "k")) ?? "refused"]
        }
        if Self.isUndoCheck(name), let entry = AgentChanges.shared.history.first(where: { !$0.isUndone }) {
            AgentChanges.shared.undo(entry)
            return ["undone": AgentChanges.shared.history.first { $0.id == entry.id }?.isUndone == true]
        }
        #endif
        if let storeURL { try Self.checkVersion(of: storeURL, model: container.managedObjectModel) }
        // Nothing is kept between calls, and nothing is ever saved. The demo's store is in memory, and saved already.
        context.reset()
        let query = Query(arguments)
        switch name {
        case "get_overview": return try overview()
        case "search_transactions": return try search(query, for: agent)
        case "summarize_transactions": return try summary(query)
        case "get_budgets": return try budgets()
        case "get_goals_and_debts": return try goalsAndDebts()
        case "get_recurring": return try recurring(for: agent)
        case Self.checking: throw AgentToolError("There is no such request.")
        default: throw AgentToolError("Unknown tool.")
        }
    }

    // MARK: Writing

    static let checking = "check_request"

    /// For the check of Undo, which otherwise needs a click in Settings. Not listed, only over made-up data, and never in a release.
    static func isUndoCheck(_ name: String) -> Bool {
        #if DEBUG
        return ["undo_newest", "edit_setup"].contains(name) && MacDemo.isRequested
        #else
        return false
        #endif
    }

    static let changing = Set(changes.keys)

    /// Each tool that changes something: what it asks for, the list its rows are in, if any, and what can be in one.
    private static let changes: [String: (action: AgentRequest.Action, list: String?, known: Set<String>)] = [
        "add_transactions": (.add, "transactions", ["name", "amount", "currency", "date", "type", "category", "account", "to_account", "repeats", "repeat_every", "repeat_ends"]),
        "edit_transactions": (.edit, "changes", ["id", "version", "name", "amount", "currency", "date", "category", "account"]),
        "delete_transactions": (.delete, "transactions", ["id", "version"]),
        "stop_recurring": (.stop, "transactions", ["id", "version"]),
        "set_budget": (.setBudget, nil, ["for", "amount", "period", "rollover"]),
        "delete_budget": (.deleteBudget, nil, ["for"]),
        "set_goal": (.setGoal, nil, ["name", "new_name", "target", "monthly", "deadline", "saved", "currency"]),
        "set_debt": (.setDebt, nil, ["name", "new_name", "owed", "interest_rate", "monthly_payment", "currency"]),
    ]

    /// What the app is asked to do. It checks the values itself.
    static func request(_ name: String, _ arguments: [String: Any], from agent: ConnectedAgent) throws -> AgentRequest {
        guard let (action, list, known) = changes[name] else { throw AgentToolError("Unknown tool.") }
        guard agent.canWrite == true else {
            throw AgentToolError("The user lets this agent read Dime, not change it. They can change that in Dime, in Settings, under Agents.")
        }
        var rows = [arguments]
        if let list {
            guard let listed = arguments[list] as? [[String: Any]] else { throw AgentToolError("\(list) must be a list.") }
            rows = listed
        }
        if let unknown = rows.flatMap(\.keys).first(where: { !known.contains($0) }) {
            throw AgentToolError("\(unknown) can't be set. There are: \(known.sorted().joined(separator: ", ")).")
        }
        do {
            let changes = try JSONDecoder().decode([AgentChange].self, from: JSONSerialization.data(withJSONObject: rows))
            return AgentRequest(id: UUID(), made: .now, action: action, changes: changes)
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.dataCorrupted(context) {
            throw AgentToolError("\(context.codingPath.last?.stringValue ?? list ?? "This") isn't the right kind of value.")
        }
    }

    static func result(of request: AgentRequest, _ outcome: AgentMailbox.Outcome) throws -> [String: Any] {
        guard case .answered(let answer) = outcome else {
            return ["status": "waiting_for_user", "request_id": request.id.uuidString,
                    "next": "Dime is asking the user in a window on this Mac. Nothing has changed yet. Tell them, then call \(checking) with this request_id."]
        }
        guard answer.succeeded else { throw AgentToolError(answer.message) }
        switch request.action {
        case .add: return ["added": answer.ids.map(\.uuidString)]
        case .edit: return ["edited": answer.ids.map(\.uuidString)]
        case .delete: return ["deleted": answer.ids.count]
        case .stop: return ["stopped": answer.ids.count]
        case .deleteBudget: return ["deleted": 1]
        case .setBudget, .setGoal, .setDebt: return ["saved": true]
        }
    }

    /// A day or a time as an agent writes it. A day alone is now for today, and noon for any other.
    static func moment(_ text: String, now: Date = .now) -> Date? {
        let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "T", with: " ")
        if text.count == 16 { return timeFormatter.date(from: text) }
        guard text.count == 10, let day = dayFormatter.date(from: text) else { return nil }
        return Calendar.current.isDate(day, inSameDayAs: now) ? now : Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day)
    }

    // MARK: Reading

    private enum Kind: String, CaseIterable {
        case expense, income, transfer, adjustment

        init(_ transaction: Transaction) {
            if transaction.isBalanceAdjustment { self = .adjustment }
            else if transaction.isTransfer { self = .transfer }
            else { self = transaction.income ? .income : .expense }
        }
    }

    private enum Grouping: String, CaseIterable {
        case category, group, account, name, day, week, month, year

        var isPeriod: Bool { [.day, .week, .month, .year].contains(self) }
    }

    /// The tool's arguments, checked as they're read.
    @MainActor
    private struct Query {
        let arguments: [String: Any]
        init(_ arguments: [String: Any]) { self.arguments = arguments }

        private func value<T>(_ key: String, _ kind: String) throws -> T? {
            guard let raw = arguments[key], !(raw is NSNull) else { return nil }
            guard let value = raw as? T else { throw AgentToolError("\(key) must be \(kind).") }
            return value
        }

        func text(_ key: String) throws -> String? {
            let text: String? = try value(key, "text")
            return text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        func number(_ key: String) throws -> Double? { try value(key, "a number") }

        func names(_ key: String) throws -> [String]? {
            if let one = arguments[key] as? String { return [one] }
            let names: [String]? = try value(key, "a list of names")
            return names.flatMap { $0.isEmpty ? nil : $0 }
        }

        func whole(_ key: String, _ range: ClosedRange<Int>, default standard: Int) throws -> Int {
            guard let number = try number(key) else { return standard }
            guard number.isFinite, number == number.rounded(), abs(number) < 1e9 else { throw AgentToolError("\(key) must be a whole number.") }
            return min(max(Int(number), range.lowerBound), range.upperBound)
        }

        func choice<Choice: RawRepresentable & CaseIterable>(_ key: String, default standard: Choice?) throws -> Choice? where Choice.RawValue == String {
            guard let raw = try text(key) else { return standard }
            guard let choice = Choice(rawValue: raw) else {
                throw AgentToolError("\(key) must be one of: \(Choice.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return choice
        }

        func day(_ key: String) throws -> Date? {
            guard let raw = try text(key) else { return nil }
            guard raw.count == 10, let date = AgentTools.dayFormatter.date(from: raw) else { throw AgentToolError("\(key) must be a date such as 2026-03-31.") }
            return date
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private func day(_ date: Date) -> String { Self.dayFormatter.string(from: date) }

    private var calendar: Calendar {
        var calendar = Calendar.current
        let firstWeekday = dimeDefaults?.integer(forKey: "firstWeekday") ?? 0
        if (1 ... 7).contains(firstWeekday) { calendar.firstWeekday = firstWeekday }
        return calendar
    }

    /// Rounded to the currency's own digits, and exact in JSON: a Double prints as 33.350000000000001.
    private func money(_ amount: Double, _ currency: String) -> NSDecimalNumber {
        guard amount.isFinite else { return .zero }
        let number = NSDecimalNumber(string: CSVExport.amount(amount, currencyCode: currency), locale: Locale(identifier: "en_US_POSIX"))
        return number == .notANumber ? .zero : number
    }

    private func percent(_ share: Double, digits: Int = 1) -> NSDecimalNumber {
        let posix = Locale(identifier: "en_US_POSIX")
        return NSDecimalNumber(string: String(format: "%.\(digits)f", locale: posix, share.isFinite ? share * 100 : 0), locale: posix)
    }

    private func orNull(_ value: Any?) -> Any { value ?? NSNull() }

    private func fetch<Object: NSManagedObject>(_ entity: String, _ predicate: NSPredicate? = nil) throws -> [Object] {
        let request = NSFetchRequest<Object>(entityName: entity)
        request.predicate = predicate
        return try context.fetch(request).filter { !$0.isGone }
    }

    private func transactions(_ predicates: [NSPredicate] = []) throws -> [Transaction] {
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Transaction.date), ascending: false)]
        request.relationshipKeyPathsForPrefetching = ["category", "account"]
        return try context.fetch(request).filter { !$0.isGone }
    }

    private func upToNow(_ now: Date) -> NSPredicate { NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as NSDate) }

    /// Amounts left out of a total because Dime has no exchange rate for them. Said whenever there are any.
    private func addExcluded(_ report: ConversionReport, to result: inout [String: Any]) {
        guard !report.isComplete else { return }
        result["left_out_no_exchange_rate"] = ["count": report.excludedCount, "currencies": report.excludedCurrencies.sorted()] as [String: Any]
    }

    // MARK: Filtering

    /// The transactions a query asks for, newest first: dates, text, categories and accounts. A transfer is one of them.
    private func matching(_ query: Query, now: Date, includingUpcoming: Bool) throws -> [Transaction] {
        var predicates: [NSPredicate] = []
        let from = try query.day("from")
        if let from { predicates.append(NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), from as NSDate)) }
        if let to = try query.day("to") {
            if let from, to < from { throw AgentToolError("to is before from.") }
            let end = Calendar.current.date(byAdding: .day, value: 1, to: to) ?? to
            predicates.append(NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as NSDate))
            if !includingUpcoming { predicates.append(upToNow(now)) }
        } else {
            predicates.append(upToNow(now))
        }

        let resolved = CategoryGroups.resolve(in: context)
        if let names = try query.names("categories") {
            var ids = Set<NSManagedObjectID>()
            var includesNone = false
            for name in names {
                let categories = resolved.flattenedCategories.filter { Self.same($0.wrappedName, name) }
                    + resolved.groups.filter { Self.same($0.wrappedName, name) }.flatMap { resolved.members(of: $0) }
                let isNone = Self.same(name, Uncategorised.name) || Self.same(name, "No Category")
                guard !categories.isEmpty || isNone else {
                    throw AgentToolError("There is no category or group called \"\(name)\". There are: \((resolved.flattenedCategories.map(\.wrappedName) + resolved.groups.map(\.wrappedName)).joined(separator: ", ")).")
                }
                includesNone = includesNone || isNone
                ids.formUnion(categories.map(\.objectID))
            }
            var either = [NSPredicate(format: "%K IN %@", #keyPath(Transaction.category), ids)]
            if includesNone {
                either.append(NSCompoundPredicate(andPredicateWithSubpredicates: [NSPredicate(format: "%K == nil", #keyPath(Transaction.category)), TransferPredicate.excluded]))
            }
            predicates.append(NSCompoundPredicate(orPredicateWithSubpredicates: either))
        }
        if let names = try query.names("accounts") {
            let choices = try accountChoices()
            let picked = try names.flatMap { name -> [AccountChoice] in
                let found = choices.filter { Self.same($0.name, name) }
                guard !found.isEmpty else {
                    throw AgentToolError("There is no account called \"\(name)\". There are: \(choices.map(\.name).joined(separator: ", ")).")
                }
                return found
            }
            predicates.append(NSCompoundPredicate(orPredicateWithSubpredicates: picked.map(\.predicate)))
        }

        var found = try transactions(predicates).oneLegPerTransfer()
        if let text = try query.text("text") {
            found = found.filter { transaction in
                let accounts = transaction.transferTitle ?? transaction.accountName
                let group = transaction.category.flatMap { resolved.group(of: $0) }?.wrappedName
                return [transaction.displayTitle, transaction.category?.wrappedName, group, accounts].compactMap { $0 }
                    .contains { $0.localizedStandardContains(text) }
            }
        }
        return found
    }

    nonisolated static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).compare(b.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private func accountChoices() throws -> [AccountChoice] {
        let accounts: [Account] = try fetch("Account")
        return [.main] + Account.sortedForDisplay(accounts).map(AccountChoice.account)
    }

    // MARK: Tools

    private func overview() throws -> [String: Any] {
        let now = Date.now
        let converter = CurrencyConverter.current()
        let primary = converter.mainCurrency
        let everything = try transactions([upToNow(now)])
        let currencies = AccountCurrencies.load(in: context, mainCurrency: primary)

        // Each account in its own currency, then all of them at today's rates.
        let choices = try accountChoices()
        var balances = DataController.balancesByAccount(everything, using: converter, currencies: currencies)
        var netWorth = everything.heldTotal(using: converter, currencies: currencies, now: now)
        for case let .account(account) in choices where abs(account.startingBalance) >= 0.005 {
            balances[account.key, default: MoneyTotal()].value += account.startingBalance
            netWorth.value += converter.heldValue(account.startingBalance, inAccountCurrency: currencies.foreignCurrency(of: account.key) ?? primary,
                                                  now: now, report: &netWorth.report)
        }

        let monthStart = calculateStartOfMonthPeriod(earliestDate: now, startOfMonthDay: monthStartDaySetting(), calendar: calendar)
        let month = everything.filter { $0.wrappedDate >= monthStart && !$0.isTransfer }
        let spent = month.filter { !$0.income }.total(using: converter)
        let earned = month.filter(\.income).total(using: converter)
        var monthReport = spent.report
        monthReport.merge(earned.report)
        var thisMonth: [String: Any] = ["from": day(monthStart), "spent": money(spent.value, primary), "income": money(earned.value, primary)]
        addExcluded(monthReport, to: &thisMonth)

        let resolved = CategoryGroups.resolve(in: context)
        var result: [String: Any] = [
            "primary_currency": primary,
            "today": day(now),
            "time_zone": TimeZone.current.identifier,
            "week_starts_on": Calendar(identifier: .gregorian).weekdaySymbols(in: "en_US")[calendar.firstWeekday - 1],
            "month_starts_on_day": monthStartDaySetting(),
            "transaction_count": everything.oneLegPerTransfer().count,
            "this_month": thisMonth,
            "net_worth": money(netWorth.value, primary),
            "accounts": choices.map { choice -> [String: Any] in
                let currency = choice.currency(mainCurrency: primary)
                let balance = balances[choice.key] ?? MoneyTotal()
                var row: [String: Any] = ["name": choice.name, "kind": Self.name(choice.account?.accountKind ?? .everyday),
                                          "currency": currency, "balance": money(balance.value, currency)]
                if choice.account?.closedAt != nil { row["closed"] = true }
                addExcluded(balance.report, to: &row)
                return row
            },
            "categories": resolved.flattenedCategories.map { category -> [String: Any] in
                var row: [String: Any] = ["name": category.wrappedName, "type": category.income ? "income" : "expense"]
                if let group = resolved.group(of: category) { row["group"] = group.wrappedName }
                return row
            },
        ]
        if let first = everything.last { result["first_transaction"] = day(first.wrappedDate) }
        addExcluded(netWorth.report, to: &result)
        return result
    }

    private static func name(_ kind: AccountKind) -> String {
        switch kind {
        case .everyday: return "everyday"
        case .goal: return "goal"
        case .debt: return "debt"
        }
    }

    private func search(_ query: Query, for agent: ConnectedAgent) throws -> [String: Any] {
        enum Order: String, CaseIterable { case newest, largest }
        let now = Date.now
        let converter = CurrencyConverter.current()
        let primary = converter.mainCurrency
        let kind: Kind? = try query.choice("type", default: nil)
        let order: Order? = try query.choice("sort", default: .newest)
        let (least, most) = (try query.number("min_amount"), try query.number("max_amount"))
        let limit = try query.whole("limit", 1 ... 200, default: 50)
        let offset = try query.whole("offset", 0 ... 1_000_000_000, default: 0)

        func value(_ transaction: Transaction) -> Double? {
            converter.convert(transaction.wrappedAmount, from: transaction.currencyCode, on: transaction.wrappedDate).map(abs)
        }

        var found = try matching(query, now: now, includingUpcoming: true)
        if let kind { found = found.filter { Kind($0) == kind } }
        if least != nil || most != nil {
            // One without a rate can't be compared.
            found = found.filter { transaction in value(transaction).map { $0 >= least ?? 0 && $0 <= most ?? .infinity } ?? false }
        }
        if order == .largest {
            found = found.map { (value($0) ?? 0, $0) }.sorted { $0.0 > $1.0 }.map { $0.1 }
        }

        let counted = found.filter { !$0.isTransfer && $0.wrappedDate <= now }
        let spent = counted.filter { !$0.income }.total(using: converter)
        let earned = counted.filter(\.income).total(using: converter)
        var report = spent.report
        report.merge(earned.report)

        let resolved = CategoryGroups.resolve(in: context)
        let page = found.dropFirst(offset).prefix(limit)
        var result: [String: Any] = [
            "primary_currency": primary,
            "total_count": found.count,
            "total_spent": money(spent.value, primary),
            "total_income": money(earned.value, primary),
            "transactions": page.map { transaction -> [String: Any] in
                let currency = (transaction.currencyCode ?? primary).uppercased()
                var row: [String: Any] = ["date": Self.timeFormatter.string(from: transaction.wrappedDate), "name": transaction.displayTitle,
                                          "type": Kind(transaction).rawValue, "amount": money(transaction.wrappedAmount, currency), "currency": currency]
                // Only what can be edited or deleted has an id.
                if agent.canWrite == true, transaction.isDeletableByAgents, let id = transaction.id {
                    row["id"] = id.uuidString
                    row["version"] = transaction.agentVersion
                }
                if currency != primary { row["amount_in_primary"] = orNull(value(transaction).map { money($0, primary) }) }
                if transaction.isTransferBetweenAccounts, let accounts = transaction.transferAccounts {
                    row["from_account"] = orNull(accounts.from?.name)
                    row["to_account"] = orNull(accounts.to?.name)
                } else {
                    row["account"] = transaction.accountName
                    if transaction.isBalanceAdjustment { row["amount"] = money(transaction.signedAdjustment, currency) }
                }
                if let category = transaction.category {
                    row["category"] = category.wrappedName
                    if let group = resolved.group(of: category) { row["group"] = group.wrappedName }
                }
                if transaction.wrappedDate > now { row["upcoming"] = true }
                return row
            },
        ]
        if offset + page.count < found.count { result["next_offset"] = offset + page.count }
        addExcluded(report, to: &result)
        return result
    }

    private func summary(_ query: Query) throws -> [String: Any] {
        enum Side: String, CaseIterable { case expense, income }
        let now = Date.now
        let converter = CurrencyConverter.current()
        let primary = converter.mainCurrency
        let side: Side? = try query.choice("type", default: .expense)
        let grouping: Grouping = try query.choice("group_by", default: .category) ?? .category
        let limit = try query.whole("limit", 1 ... 400, default: 100)
        let found = try matching(query, now: now, includingUpcoming: false).filter { !$0.isTransfer && $0.income == (side == .income) }

        let calendar = calendar
        let monthDay = monthStartDaySetting()
        let resolved = CategoryGroups.resolve(in: context)
        func key(_ transaction: Transaction) -> String {
            let date = transaction.wrappedDate
            switch grouping {
            case .category: return transaction.wrappedCategoryName
            case .group: return transaction.category.flatMap { resolved.group(of: $0) }?.wrappedName ?? transaction.wrappedCategoryName
            case .account: return transaction.accountName
            case .name: return transaction.displayTitle
            case .day: return day(date)
            case .week: return day(calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date)
            case .month: return day(calculateStartOfMonthPeriod(earliestDate: date, startOfMonthDay: monthDay, calendar: calendar))
            case .year: return day(calendar.dateInterval(of: .year, for: date)?.start ?? date)
            }
        }

        // Names that differ only in capitals are one, called what the newest is.
        var groups: [String: (name: String, transactions: [Transaction])] = [:]
        for transaction in found {
            let name = key(transaction)
            groups[grouping == .name ? name.lowercased() : name, default: (name, [])].transactions.append(transaction)
        }
        let total = found.total(using: converter)
        var rows = groups.values.map { (name: $0.name, total: $0.transactions.total(using: converter), count: $0.transactions.count) }
        if grouping.isPeriod {
            rows.sort { $0.name > $1.name }
            rows = rows.prefix(limit).reversed()
        } else {
            rows.sort { ($0.total.value, $1.name) > ($1.total.value, $0.name) }
            rows = Array(rows.prefix(limit))
        }

        var result: [String: Any] = [
            "currency": primary,
            "type": (side ?? .expense).rawValue,
            "group_by": grouping.rawValue,
            "total": money(total.value, primary),
            "count": found.count,
            "groups": rows.map { row -> [String: Any] in
                var group: [String: Any] = [grouping.isPeriod ? "starts" : "name": row.name, "total": money(row.total.value, primary), "count": row.count]
                if !grouping.isPeriod { group["percent"] = percent(total.value > 0 ? row.total.value / total.value : 0) }
                addExcluded(row.total.report, to: &group)
                return group
            },
        ]
        if let from = try query.day("from") ?? found.last?.wrappedDate { result["from"] = day(from) }
        let to = try query.day("to").map { min($0, now) } ?? now
        result["to"] = day(to)
        if groups.count > rows.count { result["groups_not_shown"] = groups.count - rows.count }
        addExcluded(total.report, to: &result)
        return result
    }

    private func budgets() throws -> [String: Any] {
        let now = Date.now
        let converter = CurrencyConverter.current()
        let primary = converter.mainCurrency

        func figures<B: RolloverBudget>(_ budget: B, name: String, kind: String, scope: BudgetScope, end: (B) -> Date) throws -> [String: Any]? {
            guard var start = budget.startDate else { return nil }
            // The app moves budgets on to the current period when it opens. It may not have been open since: do the same
            // here, without saving.
            while end(budget) <= now, end(budget) > start {
                start = end(budget)
                budget.startDate = start
            }
            // Before this period, from where rollover began.
            var carry = 0.0
            if let rollover = BudgetRollover(budget), rollover.periods(until: start) != nil {
                let before = try transactions([BudgetRollover.spendingPredicate(rollover, before: start, scope: scope, accounts: budget.accountPredicate)])
                carry = rollover.carryIn(at: start, spentSinceAnchor: before.total(using: converter).value) ?? 0
            }
            var predicates = [NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), start as NSDate), upToNow(now),
                              NSPredicate(format: "income = %d", false), TransferPredicate.excluded, budget.accountPredicate]
            if let scoped = scope.predicate { predicates.append(scoped) }
            let spent = try transactions(predicates).total(using: converter)
            let last = Calendar.current.date(byAdding: .second, value: -1, to: end(budget)) ?? end(budget)
            var row: [String: Any] = ["name": name, "kind": kind, "period": ["day", "week", "month", "year"][min(max(Int(budget.type) - 1, 0), 3)],
                                      "starts": day(start), "ends": day(last), "amount": money(budget.amount, primary),
                                      "spent": money(spent.value, primary), "left": money(budget.amount + carry - spent.value, primary)]
            if budget.rolloverEnabled { row["carried_over"] = money(carry, primary) }
            if let keys = AccountScope(storage: budget.accountScope).resolved(existingAccountKeys: AccountScope.accountKeys(in: context)).keys {
                row["only_accounts"] = try accountChoices().filter { keys.contains($0.key) }.map(\.name)
            }
            addExcluded(spent.report, to: &row)
            return row
        }

        var rows: [[String: Any]] = []
        let overall: [MainBudget] = try fetch("MainBudget")
        rows += try overall.prefix(1).compactMap { try figures($0, name: "Overall", kind: "overall", scope: .overall) { $0.endDate } }
        let groups: [GroupBudget] = try fetch("GroupBudget")
        let resolved = CategoryGroups.resolve(in: context, income: false)
        rows += try groups.compactMap { budget in
            guard let group = budget.group, !group.isGone, resolved.isVisible(group) else { return nil }
            return try figures(budget, name: group.wrappedName, kind: "group", scope: .members(resolved.members(of: group))) { $0.endDate }
        }
        let categories: [Budget] = try fetch("Budget")
        rows += try categories.compactMap { budget in
            guard let category = budget.category, !category.isGone else { return nil }
            return try figures(budget, name: category.wrappedName, kind: "category", scope: .category(category)) { $0.endDate }
        }
        return ["currency": primary, "budgets": rows]
    }

    private func goalsAndDebts() throws -> [String: Any] {
        let now = Date.now
        let converter = CurrencyConverter.current()
        let saved: [Account] = try fetch("Account")
        let accounts = Account.sortedForDisplay(saved)

        let goals = accounts.filter(\.isGoal).map { goal -> [String: Any] in
            let currency = goal.currency(mainCurrency: converter.mainCurrency)
            let progress = goal.goalProgress(using: converter, now: now)
            var row: [String: Any] = ["name": goal.wrappedName, "currency": currency, "saved": money(progress.saved, currency)]
            if progress.hasTarget {
                row[progress.repeatsMonthly ? "monthly_target" : "target"] = money(progress.target, currency)
                row["remaining"] = money(progress.remaining, currency)
                row["percent"] = percent(progress.share)
            }
            if progress.repeatsMonthly { row["saved_this_month"] = money(progress.savedThisMonth, currency) }
            if let deadline = progress.deadline { row["deadline"] = day(deadline) }
            if let perMonth = progress.perMonth { row["needed_per_month"] = money(perMonth, currency) }
            if progress.isOverdue { row["overdue"] = true }
            if goal.closedAt != nil { row["closed"] = true }
            return row
        }
        let debts = accounts.filter(\.isDebt).map { debt -> [String: Any] in
            let currency = debt.currency(mainCurrency: converter.mainCurrency)
            let status = debt.debtStatus(using: converter, now: now)
            var row: [String: Any] = ["name": debt.wrappedName, "currency": currency, "owed": money(max(status.owed, 0), currency),
                                      "yearly_interest_percent": percent(status.yearlyRate / 100, digits: 2), "percent_paid": percent(status.paidShare)]
            if status.payment > 0 { row["monthly_payment"] = money(status.payment, currency) }
            if status.isPaidOff {
                row["paid_off"] = true
            } else if let projection = status.projection {
                row["payoff_date"] = day(projection.payoffDate(from: now))
                row["interest_still_to_pay"] = money(projection.interest, currency)
            }
            if debt.closedAt != nil { row["closed"] = true }
            return row
        }
        return ["goals": goals, "debts": debts]
    }

    private func recurring(for agent: ConnectedAgent) throws -> [String: Any] {
        let now = Date.now
        let converter = CurrencyConverter.current()
        let primary = converter.mainCurrency
        var seen = Set<UUID>()
        var perMonth: [Kind: Double] = [:]
        var report = ConversionReport()

        let rows = try transactions([NSPredicate(format: "%K > 0", #keyPath(Transaction.recurringType))]).oneLegPerTransfer()
            .compactMap { transaction -> (next: Date, row: [String: Any])? in
                // Sync can leave copies of one under the same id, as Insights allows for.
                if let id = transaction.id, !seen.insert(id).inserted { return nil }
                let next = transaction.wrappedDate > now ? transaction.wrappedDate : transaction.recurrenceDate(after: transaction.day ?? transaction.wrappedDate)
                guard let next, (1 ... 3).contains(transaction.recurringType) else { return nil }
                let every = max(1, Int(transaction.recurringCoefficient))
                let unit = ["day", "week", "month"][Int(transaction.recurringType) - 1]
                let timesAMonth = [30.4375, 30.4375 / 7, 1][Int(transaction.recurringType) - 1] / Double(every)
                let currency = (transaction.currencyCode ?? primary).uppercased()
                let kind = Kind(transaction)
                var row: [String: Any] = ["name": transaction.displayTitle, "type": kind.rawValue, "amount": money(transaction.wrappedAmount, currency),
                                          "currency": currency, "every": every == 1 ? unit : "\(every) \(unit)s", "next": day(next)]
                if let converted = converter.convert(transaction.wrappedAmount, from: transaction.currencyCode, on: min(next, now)) {
                    row["monthly_average"] = money(converted * timesAMonth, primary)
                    perMonth[kind, default: 0] += converted * timesAMonth
                } else {
                    report.recordExcluded(transaction.money)
                }
                if transaction.isTransferBetweenAccounts, let accounts = transaction.transferAccounts {
                    row["from_account"] = orNull(accounts.from?.name)
                    row["to_account"] = orNull(accounts.to?.name)
                } else {
                    row["account"] = transaction.accountName
                }
                if let category = transaction.category { row["category"] = category.wrappedName }
                if let end = transaction.recurrenceEnd { row["ends"] = day(end) }
                if agent.canWrite == true, let id = transaction.id {
                    row["id"] = id.uuidString
                    row["version"] = transaction.agentVersion
                }
                return (next, row)
            }
            .sorted { $0.next < $1.next }

        var result: [String: Any] = ["primary_currency": primary, "recurring": rows.map { $0.row },
                                     "expenses_per_month": money(perMonth[.expense] ?? 0, primary), "income_per_month": money(perMonth[.income] ?? 0, primary)]
        addExcluded(report, to: &result)
        return result
    }
}

private extension Calendar {
    func weekdaySymbols(in locale: String) -> [String] {
        var calendar = self
        calendar.locale = Locale(identifier: locale)
        return calendar.weekdaySymbols
    }
}
