//
//  AgentPlans.swift
//  DimeMac
//
//  Works out what an AI agent's request would do before anything is changed: every value checked, a line for each thing
//  it touches, and the change itself. The same lines are what the person is asked about (see AgentQuestion.swift), so
//  what they allow is what happens. Everything is saved through DataController with the rules of Dime's own editors.
//

import CoreData
import CryptoKit
import Foundation

/// What's shown beside a change: its picture, date and amount.
struct AgentLook: Codable, Equatable {
    var emoji: String?
    var colour: String?
    var symbol: String?
    var date: Date?
    /// Below zero for money spent. Nil when there's none to show.
    var amount: Double?
    var currency: String?
    /// Between the person's own accounts, so it isn't part of a total.
    var isTransfer = false
}

/// One thing a request would change, as the person sees it.
struct AgentChangeRow: Equatable {
    let title: String
    let detail: String
    let look: AgentLook
    /// What else it does, such as clearing what a budget carried over.
    var note: String?
}

struct AgentPlan {
    let rows: [AgentChangeRow]
    var needsAnswer = true
    /// See `AgentHistoryEntry.movedTo`.
    var movedTo: String?
    /// Changes it all and saves, or throws with nothing changed.
    let apply: @MainActor () throws -> [AgentHistoryEntry.Item]
}

/// An object a request touched, with what Undo needs.
struct KeptObject: Codable {
    /// Nil once deleted.
    let uri: URL?
    /// How it was left. Undo is off once it's anything else.
    let left: String?
    /// How it was. Nil for one that was added.
    let before: SavedObject?
}

/// An `ObjectSnapshot` that can be written to a file.
struct SavedObject: Codable {
    let entity: String
    let values: Data
    let relations: [String: URL]

    init(_ object: NSManagedObject) throws {
        let snapshot = ObjectSnapshot(object)
        entity = snapshot.entity.name ?? ""
        values = try NSKeyedArchiver.archivedData(withRootObject: snapshot.values as NSDictionary, requiringSecureCoding: true)
        relations = snapshot.relations.mapValues { $0.uriRepresentation() }
    }

    var attributes: [String: Any]? {
        (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSString.self, NSNumber.self, NSDate.self, NSUUID.self], from: values)) as? [String: Any]
    }

    func snapshot(in context: NSManagedObjectContext) -> ObjectSnapshot? {
        guard let attributes, let coordinator = context.persistentStoreCoordinator, let entity = NSEntityDescription.entity(forEntityName: entity, in: context) else { return nil }
        return ObjectSnapshot(entity: entity, values: attributes, relations: relations.compactMapValues(coordinator.managedObjectID(forURIRepresentation:)))
    }
}

extension ObjectSnapshot {
    init(entity: NSEntityDescription, values: [String: Any], relations: [String: NSManagedObjectID]) {
        self.entity = entity
        self.values = values
        self.relations = relations
    }
}

extension AgentChanges {
    private static let notSaved = "Dime couldn't save this. Nothing was changed."

    func plan(_ request: AgentRequest) throws -> AgentPlan {
        switch request.action {
        case .add: return try adding(request.changes, made: request.made)
        case .edit: return try editing(request.changes, made: request.made)
        case .delete: return try deleting(request.changes)
        case .stop: return try stopping(request.changes)
        case .setBudget: return try settingBudget(try only(request.changes))
        case .deleteBudget: return try deletingBudget(try only(request.changes))
        case .setGoal: return try settingGoal(try only(request.changes))
        case .setDebt: return try settingDebt(try only(request.changes))
        }
    }

    private func only(_ changes: [AgentChange]) throws -> AgentChange {
        guard changes.count == 1 else { throw AgentToolError("One at a time.") }
        return changes[0]
    }

    // MARK: Transactions

    private func adding(_ changes: [AgentChange], made: Date) throws -> AgentPlan {
        var rows: [AgentChangeRow] = []
        let inserts = try changes.map { change -> () -> Transaction in
            guard let raw = change.amount else { throw AgentToolError("Each transaction needs an amount.") }
            let amount = try checked(amount: raw)
            let name = try checked(name: change.name ?? "")
            let date = try change.date.map { try checked(date: $0, now: made) } ?? made
            let account = try change.account.map(self.account(named:)) ?? .main
            let currency = try change.currency.map(checked(currency:)) ?? data.currencyForNewTransaction(in: account)
            let (repeatType, every, ends) = try checkedRepeat(change, from: date)
            let controller = data

            @MainActor func addRow(_ title: String, _ parts: [String], _ look: AgentLook) {
                var parts = parts
                var look = look
                look.date = date
                look.currency = currency
                if repeatType > 0 {
                    parts.append(Recurrence.cadence(type: repeatType, every: every))
                    if let ends { parts.append("\(String(localized: "Ends")): \(day(ends))") }
                }
                rows.append(AgentChangeRow(title: title, detail: joined(parts), look: look))
            }

            switch change.type ?? "expense" {
            case "transfer":
                guard let other = change.to_account else { throw AgentToolError("A transfer needs to_account.") }
                let destination = try self.account(named: other)
                guard destination.key != account.key else { throw AgentToolError("A transfer needs two different accounts.") }
                guard change.category == nil else { throw AgentToolError("A transfer has no category.") }
                addRow(name.isEmpty ? String(localized: "Transfer") : name, [arrow(account.name, destination.name)],
                       AgentLook(symbol: "arrow.left.arrow.right", amount: amount, isTransfer: true))
                return {
                    controller.stageTransfer(from: account, to: destination, amount: amount, currencyCode: currency, date: date, note: name,
                                       repeatType: repeatType, repeatCoefficient: every, repeatEnd: ends).outgoing
                }
            case "expense", "income":
                guard change.to_account == nil else { throw AgentToolError("Only a transfer has to_account.") }
                let income = change.type == "income"
                let category = try change.category.flatMap { try self.category(named: $0, income: income) }
                let categoryName = category?.wrappedName ?? Uncategorised.name
                addRow(name.isEmpty ? categoryName : name, [categoryName, account.name],
                       AgentLook(emoji: category?.wrappedEmoji, colour: category?.wrappedColour, symbol: Uncategorised.symbol(income: income), amount: income ? amount : -amount))
                return {
                    controller.insertTransaction(note: name, category: category, income: income, amount: amount, currencyCode: currency, account: account.account, date: date,
                                           repeatType: repeatType, repeatCoefficient: every, repeatEnd: ends)
                }
            default:
                throw AgentToolError("type must be one of: expense, income, transfer.")
            }
        }

        // One that repeats goes on by itself, so the person is asked.
        return AgentPlan(rows: rows, needsAnswer: changes.contains { $0.repeats != nil }) { [self] in
            let existing = context.insertedObjects
            let added = inserts.map { $0() }
            guard data.saveChanges() else {
                // Interest logged with a payment included.
                for object in context.insertedObjects.subtracting(existing) { context.delete(object) }
                throw AgentToolError("Dime couldn't save this. Nothing was added.")
            }
            return zip(added, rows).map { AgentHistoryEntry.Item(transaction: $0.id ?? UUID(), title: $1.title, detail: $1.detail, look: $1.look, before: nil, version: $0.agentVersion) }
        }
    }

    /// How often it repeats, 0 for never, and until when.
    private func checkedRepeat(_ change: AgentChange, from date: Date) throws -> (type: Int, every: Int, ends: Date?) {
        guard let repeats = change.repeats else {
            guard change.repeat_every == nil, change.repeat_ends == nil else { throw AgentToolError("repeat_every and repeat_ends need repeats.") }
            return (0, 1, nil)
        }
        let types = ["day": 1, "week": 2, "month": 3]
        guard let type = types[repeats] else { throw AgentToolError("repeats must be one of: day, week, month. For every year, use month with repeat_every 12.") }
        let every = change.repeat_every ?? 1
        guard (1 ... 365).contains(every) else { throw AgentToolError("repeat_every must be from 1 to 365.") }
        // An earlier one would log every payment since, all at once.
        let start = Calendar.current.startOfDay(for: date)
        guard start >= Calendar.current.startOfDay(for: .now) else {
            throw AgentToolError("One that repeats must start today or later. Add earlier payments on their own, without repeats.")
        }
        guard let text = change.repeat_ends else { return (type, every, nil) }
        let ends = Recurrence.end(on: try checked(date: text))
        guard let next = Recurrence.date(after: start, type: type, every: every, monthDay: Calendar.current.component(.day, from: start)), next <= ends else {
            throw AgentToolError("repeat_ends is before the second payment.")
        }
        return (type, every, ends)
    }

    private func editing(_ changes: [AgentChange], made: Date) throws -> AgentPlan {
        guard Set(changes.map(\.id)).count == changes.count else { throw AgentToolError("Each transaction can be in a request once.") }
        var rows: [AgentChangeRow] = []
        var moves = Set<String?>()
        let edits = try changes.map { change -> (transaction: Transaction, apply: () -> Void) in
            let transaction = try self.transaction(change)
            guard transaction.isEditableByAgents else { throw AgentToolError("Transfers, balance adjustments and repeating transactions can only be edited in Dime itself.") }
            guard change.type == nil, change.to_account == nil, change.repeats == nil else { throw AgentToolError("An edit can't change the type.") }
            let name = try change.name.map(checked(name:))
            let amount = try change.amount.map(checked(amount:))
            let currency = try change.currency.map(checked(currency:))
            let date = try change.date.map { try checked(date: $0, now: made) }
            let account = try change.account.map(self.account(named:))
            let category = try change.category.map { try self.category(named: $0, income: transaction.income) }

            let categoryName = category.map { $0?.wrappedName ?? Uncategorised.name } ?? transaction.wrappedCategoryName
            let before = facts(transaction)
            let after = [name.map { $0.isEmpty ? categoryName : $0 } ?? before[0],
                         money(amount ?? transaction.wrappedAmount, currency ?? transaction.currencyCode ?? data.mainCurrency),
                         date?.formatted(date: .abbreviated, time: .shortened) ?? before[2], categoryName, account?.name ?? before[4]]
            rows.append(AgentChangeRow(title: transaction.displayTitle, detail: changed(before, after), look: look(transaction)))
            if let category, name == nil, amount == nil, currency == nil, date == nil, account == nil { moves.insert(category?.wrappedName ?? Uncategorised.name) } else { moves.insert(nil) }

            let controller = data
            return (transaction, {
                if let name { transaction.note = name }
                if let amount { transaction.amount = amount }
                if let currency { transaction.currencyCode = currency }
                if let date { controller.setDate(date, on: transaction) }
                if let account { transaction.account = account.account }
                if let category { transaction.category = category }
            })
        }

        return AgentPlan(rows: rows, needsAnswer: false, movedTo: moves.count == 1 ? moves.first ?? nil : nil) { [self] in
            let before = edits.map { (values: values($0.transaction), text: facts($0.transaction), snapshot: ObjectSnapshot($0.transaction)) }
            edits.forEach { $0.apply() }
            guard data.saveChanges() else {
                for (edit, before) in zip(edits, before) { before.snapshot.apply(to: edit.transaction, in: context) }
                throw AgentToolError(Self.notSaved)
            }
            return zip(edits, before).map { edit, before -> AgentHistoryEntry.Item in
                AgentHistoryEntry.Item(transaction: edit.transaction.id ?? UUID(), title: edit.transaction.displayTitle, detail: changed(before.text, facts(edit.transaction)), look: look(edit.transaction),
                                       before: before.values, version: edit.transaction.agentVersion)
            }
        }
    }

    /// The transaction a change names, still as the agent read it.
    private func transaction(_ change: AgentChange) throws -> Transaction {
        guard let id = change.id, let version = change.version else { throw AgentToolError("Each one needs the id and version Dime gave for it.") }
        guard let transaction = try self.transaction(id) else { throw AgentToolError("There is no transaction with the id \(id.uuidString). It may have been deleted.") }
        guard transaction.agentVersion == version else {
            throw AgentToolError("\"\(transaction.displayTitle)\" changed since it was read. Look it up again first. Nothing was changed.")
        }
        return transaction
    }

    private func deleting(_ changes: [AgentChange]) throws -> AgentPlan {
        guard Set(changes.map(\.id)).count == changes.count else { throw AgentToolError("Each transaction can be in a request once.") }
        let found = try changes.map { change -> Transaction in
            let transaction = try self.transaction(change)
            guard transaction.recurringType == 0 else {
                throw AgentToolError("\"\(transaction.displayTitle)\" repeats. Stop it with stop_recurring first, then look it up again to delete it.")
            }
            guard transaction.isDeletableByAgents else { throw AgentToolError("Balance adjustments can only be deleted in Dime itself.") }
            return transaction
        }
        guard Set(found.map { $0.transferID ?? $0.id }).count == found.count else { throw AgentToolError("Two of these are the same transfer.") }

        let rows = found.map { AgentChangeRow(title: $0.displayTitle, detail: $0.transferTitle ?? joined([$0.wrappedCategoryName, $0.accountName]), look: look($0)) }
        return AgentPlan(rows: rows) { [self] in
            // As when they're deleted in Dime: a transfer with its other side and the interest logged with it.
            let groups = found.map(parts(of:))
            let items = try zip(groups, rows).map { group, row in
                AgentHistoryEntry.Item(transaction: group[0].id ?? UUID(), title: row.title, detail: row.detail, look: row.look, before: nil, version: "",
                                       kept: try group.map { KeptObject(uri: nil, left: nil, before: try SavedObject($0)) })
            }
            for transaction in groups.joined() { context.delete(transaction) }
            guard data.saveChanges() else { throw takenBack() }
            return items
        }
    }

    private func stopping(_ changes: [AgentChange]) throws -> AgentPlan {
        guard Set(changes.map(\.id)).count == changes.count else { throw AgentToolError("Each transaction can be in a request once.") }
        let found = try changes.map { change -> Transaction in
            let transaction = try self.transaction(change)
            guard transaction.recurringType > 0 else { throw AgentToolError("\"\(transaction.displayTitle)\" doesn't repeat.") }
            return transaction
        }
        let rows = found.map { AgentChangeRow(title: $0.displayTitle, detail: joined([Recurrence.cadence(type: Int($0.recurringType), every: Int($0.recurringCoefficient)), $0.transferTitle ?? $0.accountName]), look: look($0)) }
        return AgentPlan(rows: rows) { [self] in
            let groups = found.map { [$0, $0.transferCounterpart].compactMap { $0 }.filter { !$0.isGone } }
            let before = try groups.map { group in try group.map { try SavedObject($0) } }
            groups.joined().forEach { $0.clearRecurrence() }
            guard data.saveChanges() else { throw takenBack() }
            return zip(zip(groups, before), rows).map { pair, row in
                AgentHistoryEntry.Item(transaction: pair.0[0].id ?? UUID(), title: row.title, detail: row.detail, look: row.look, before: nil, version: "",
                                       kept: zip(pair.0, pair.1).map { self.kept($0, $1) })
            }
        }
    }

    // MARK: Budgets

    private struct BudgetPlace {
        let target: BudgetDraft.Target
        let name: String
        let look: AgentLook
        let budget: RolloverBudget?
    }

    private func budgetPlace(_ text: String?) throws -> BudgetPlace {
        guard let text else { throw AgentToolError("for is missing: \"Overall\", or the name of an expense category or group.") }
        if AgentTools.same(text, "Overall") { return BudgetPlace(target: .overall, name: String(localized: "Overall Budget"), look: AgentLook(symbol: "clock"), budget: data.overallBudget) }
        let resolved = CategoryGroups.resolve(in: context, income: false)
        let categories = resolved.flattenedCategories.filter { AgentTools.same($0.wrappedName, text) }
        let groups = resolved.groups.filter { AgentTools.same($0.wrappedName, text) && resolved.isVisible($0) }
        guard categories.count + groups.count <= 1 else { throw AgentToolError("More than one category or group is called \"\(text)\". The user can set this budget in Dime.") }
        if let category = categories.first { return BudgetPlace(target: .category(category.objectID), name: category.wrappedName, look: AgentLook(emoji: category.wrappedEmoji, colour: category.wrappedColour), budget: category.budget) }
        if let group = groups.first { return BudgetPlace(target: .group(group.objectID), name: group.wrappedName, look: AgentLook(symbol: "folder"), budget: group.budget) }
        let names = resolved.flattenedCategories.map(\.wrappedName) + resolved.groups.map(\.wrappedName)
        throw AgentToolError("There is no expense category or group called \"\(text)\". There are: \((["Overall"] + names).joined(separator: ", ")).")
    }

    private func settingBudget(_ change: AgentChange) throws -> AgentPlan {
        let place = try budgetPlace(change.for)
        let budget = place.budget
        guard change.amount != nil || change.period != nil || change.rollover != nil else { throw AgentToolError("Give an amount, a period or rollover.") }
        guard budget != nil || change.amount != nil else { throw AgentToolError("There is no budget for \"\(place.name)\" yet, so it needs an amount.") }

        let saved = dimeDefaults?.integer(forKey: "firstWeekday") ?? 0
        let firstWeekday = (1 ... 7).contains(saved) ? saved : Calendar.current.firstWeekday
        var draft = budget.map { BudgetDraft(editing: $0, firstWeekday: firstWeekday) } ?? .new(target: place.target, firstWeekday: firstWeekday)
        let before = budget.map { _ in facts(draft) }
        if let amount = change.amount { draft.amount = try checked(amount: amount) }
        if let period = change.period {
            guard let index = ["day", "week", "month", "year"].firstIndex(of: period) else { throw AgentToolError("period must be one of: day, week, month, year.") }
            draft.type = Int16(index + 1)
            // Its year starts with this one, as in a new budget.
            if draft.type == 4, budget?.type != 4 { draft.yearStart = .now }
        }
        if let rollover = change.rollover { draft.rollover = rollover }
        let after = facts(draft)

        // What Dime's own editor warns about.
        var note: String?
        let rolls = data.rolloverChange(saving: draft, over: budget)
        if let budget, rolls == .reset || rolls == .stop {
            let carry = data.currentCarry(of: budget)
            if abs(carry) >= 0.005 {
                let amount = money(abs(carry), data.mainCurrency)
                let phrase = carry < 0 ? String(localized: "\(amount) overspend") : String(localized: "\(amount) left over")
                note = rolls == .stop
                    ? String(localized: "The \(phrase) from earlier periods will be cleared. Turning rollover back on starts fresh.")
                    : String(localized: "Changing how often this budget repeats clears the \(phrase) from earlier periods. Rollover starts again from this period.")
            }
        }

        let row = AgentChangeRow(title: place.name, detail: before.map { changed($0, after) } ?? joined(after), look: place.look, note: note)
        guard !row.detail.isEmpty else { throw AgentToolError("The budget is like that already.") }
        return AgentPlan(rows: [row]) { [self] in
            let before = try budget.map { try SavedObject($0) }
            switch data.saveBudget(draft, editing: budget) {
            case .success(let saved):
                guard !context.hasChanges else { throw takenBack() }
                return [item(row, kept(saved, before))]
            case .failure:
                throw AgentToolError("This budget can't be saved. It may have changed on another device. Look at get_budgets again.")
            }
        }
    }

    private func deletingBudget(_ change: AgentChange) throws -> AgentPlan {
        let place = try budgetPlace(change.for)
        guard let budget = place.budget else { throw AgentToolError("There is no budget for \"\(place.name)\".") }
        let row = AgentChangeRow(title: place.name, detail: joined(facts(BudgetDraft(editing: budget, firstWeekday: 1))), look: place.look)
        return AgentPlan(rows: [row]) { [self] in
            let before = try SavedObject(budget)
            context.delete(budget)
            guard data.saveChanges() else { throw takenBack() }
            return [item(row, KeptObject(uri: nil, left: nil, before: before))]
        }
    }

    private func facts(_ draft: BudgetDraft) -> [String] {
        let period = switch draft.type {
        case 1: String(localized: "Every day")
        case 2: String(localized: "Every week")
        case 4: String(localized: "Every year")
        default: String(localized: "Every month")
        }
        return [money(draft.amount, data.mainCurrency), period, "\(String(localized: "Rollover")): \(draft.rollover ? String(localized: "On") : String(localized: "Off"))"]
    }

    // MARK: Goals and debts

    /// The open goal or debt with this name, or nil when the name is free for a new one.
    private func savings(_ change: AgentChange, isDebt: Bool) throws -> (account: Account?, newName: String) {
        let name = try checked(name: change.name ?? "")
        guard !name.isEmpty else { throw AgentToolError("name is missing.") }
        let request = NSFetchRequest<Account>(entityName: "Account")
        let found = try context.fetch(request).filter { !$0.isGone && AgentTools.same($0.wrappedName, name) }
        guard found.count <= 1 else { throw AgentToolError("More than one account is called \"\(name)\".") }
        let account = found.first
        if let account {
            guard isDebt ? account.isDebt : account.isGoal else { throw AgentToolError("\"\(name)\" is an account, goal or debt of another kind.") }
            guard account.closedAt == nil else { throw AgentToolError("\"\(name)\" is closed. The user can reopen it in Dime.") }
        }
        let newName = try change.new_name.map(checked(name:)) ?? account?.wrappedName ?? name
        guard account != nil || change.new_name == nil else { throw AgentToolError("There is no \(isDebt ? "debt" : "goal") called \"\(name)\".") }
        guard data.accountNameCheck(newName, editing: account.map(AccountChoice.account)) == .none else { throw AgentToolError("There is already an account, goal or debt called \"\(newName)\".") }
        guard account == nil || change.currency == nil else { throw AgentToolError("The currency can only be changed in Dime itself.") }
        return (account, newName)
    }

    private func settingGoal(_ change: AgentChange) throws -> AgentPlan {
        let (goal, newName) = try savings(change, isDebt: false)
        let currency = try change.currency.map(checked(currency:)) ?? goal?.currency(mainCurrency: data.mainCurrency) ?? data.mainCurrency
        guard goal == nil || change.saved == nil else { throw AgentToolError("saved is only for a new goal. To put money in, add a transfer to it.") }
        guard let target = try change.target.map(checked(amount:)) ?? goal?.targetAmount else { throw AgentToolError("A new goal needs a target.") }
        let saved = try checked(amountOrNone: change.saved, "saved") ?? goal?.startingBalance ?? 0
        let monthly = change.monthly ?? goal?.repeatsMonthly ?? false
        var deadline = goal?.targetDate
        if let text = change.deadline {
            deadline = text == "none" ? nil : try checked(date: text)
            if let deadline, deadline < Calendar.current.startOfDay(for: .now) { throw AgentToolError("deadline must be today or later.") }
            guard !monthly || deadline == nil else { throw AgentToolError("A monthly goal has no deadline.") }
        }
        if monthly { deadline = nil }

        @MainActor func facts(_ name: String, _ target: Double, _ monthly: Bool, _ deadline: Date?, _ saved: Double) -> [String] {
            [name, "\(String(localized: "Target")): \(money(target, currency))", monthly ? String(localized: "Every month") : deadline.map(day) ?? String(localized: "No deadline"),
             "\(String(localized: "Saved")): \(money(saved, currency))"]
        }
        let after = facts(newName, target, monthly, deadline, saved)
        let row = AgentChangeRow(title: goal?.wrappedName ?? newName, detail: goal.map { changed(facts($0.wrappedName, $0.targetAmount, $0.repeatsMonthly, $0.targetDate, $0.startingBalance), after) } ?? joined(Array(after.dropFirst())), look: AgentLook(symbol: "target"))
        guard !row.detail.isEmpty else { throw AgentToolError("The goal is like that already.") }

        return AgentPlan(rows: [row]) { [self] in
            if let goal {
                let before = try SavedObject(goal)
                data.updateGoal(goal, name: newName, symbol: goal.wrappedSymbol, target: target, repeatsMonthly: monthly, deadline: deadline, alreadySaved: saved)
                guard !context.hasChanges else { throw takenBack() }
                return [item(row, kept(goal, before))]
            }
            let added = data.addGoal(named: newName, symbol: symbol(for: newName, otherwise: "target"), target: target, repeatsMonthly: monthly, deadline: deadline, alreadySaved: saved)
            return [item(row, try finish(added, currency))]
        }
    }

    private func settingDebt(_ change: AgentChange) throws -> AgentPlan {
        let (debt, newName) = try savings(change, isDebt: true)
        let currency = try change.currency.map(checked(currency:)) ?? debt?.currency(mainCurrency: data.mainCurrency) ?? data.mainCurrency
        guard debt == nil || change.owed == nil else { throw AgentToolError("owed is only for a new debt. For a payment, add a transfer to it. For a charge, add an expense in its account.") }
        let owed = try change.owed.map(checked(amount:))
        guard debt != nil || owed != nil else { throw AgentToolError("A new debt needs owed.") }
        let rate = change.interest_rate ?? debt?.interestRate ?? 0
        guard rate.isFinite, (0 ... 1000).contains(rate) else { throw AgentToolError("interest_rate must be a yearly percentage, such as 4.5.") }
        let payment = try checked(amountOrNone: change.monthly_payment, "monthly_payment") ?? debt?.paymentAmount ?? 0

        @MainActor func facts(_ name: String, _ rate: Double, _ payment: Double) -> [String] {
            [name, "\(String(localized: "Interest")): \((rate / 100).formatted(.percent.precision(.fractionLength(0 ... 3))))", "\(String(localized: "Monthly payment")): \(money(payment, currency))"]
        }
        let after = facts(newName, rate, payment)
        let row = AgentChangeRow(title: debt?.wrappedName ?? newName, detail: debt.map { changed(facts($0.wrappedName, $0.interestRate, $0.paymentAmount), after) }
            ?? joined(["\(String(localized: "Owed")): \(money(owed ?? 0, currency))"] + after.dropFirst()), look: AgentLook(symbol: "creditcard"))
        guard !row.detail.isEmpty else { throw AgentToolError("The debt is like that already.") }

        return AgentPlan(rows: [row]) { [self] in
            if let debt {
                let before = try SavedObject(debt)
                data.updateDebt(debt, name: newName, symbol: debt.wrappedSymbol, owed: nil, yearlyRate: rate, payment: payment)
                guard !context.hasChanges else { throw takenBack() }
                return [item(row, kept(debt, before))]
            }
            let added = data.addDebt(named: newName, symbol: symbol(for: newName, otherwise: "creditcard"), owed: owed ?? 0, yearlyRate: rate, payment: payment)
            return [item(row, try finish(added, currency))]
        }
    }

    /// What Dime's own sheet does after adding one.
    private func finish(_ account: Account, _ currency: String) throws -> KeptObject {
        data.setCurrency(currency, of: .account(account))
        MacCurrency.stamp(account, with: data.mainCurrency)
        data.save()
        guard !context.hasChanges else { throw takenBack() }
        return kept(account, nil)
    }

    private func symbol(for name: String, otherwise standard: String) -> String {
        let guessed = AccountIcons.guess(for: name)
        return guessed == AccountIcons.defaultSymbol ? standard : guessed
    }

    private func checked(amountOrNone amount: Double?, _ key: String) throws -> Double? {
        guard let amount else { return nil }
        guard amount.isFinite, amount >= 0, amount < 1_000_000_000_000 else { throw AgentToolError("\(key) must be 0 or more.") }
        return amount
    }

    private func look(_ transaction: Transaction) -> AgentLook {
        let category = transaction.isTransfer ? nil : transaction.category
        return AgentLook(emoji: category?.wrappedEmoji, colour: category?.wrappedColour,
                         symbol: transaction.isTransfer ? "arrow.left.arrow.right" : Uncategorised.symbol(income: transaction.income), date: transaction.wrappedDate,
                         amount: transaction.income || transaction.isTransfer ? transaction.wrappedAmount : -transaction.wrappedAmount,
                         currency: transaction.currencyCode ?? data.mainCurrency, isTransfer: transaction.isTransfer)
    }

    // MARK: Words

    private func money(_ amount: Double, _ currency: String) -> String { MoneyText.string(amount, currencyCode: currency) }
    private func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }
    private func joined(_ parts: [String]) -> String { parts.map(\.isolated).joined(separator: " · ") }
    private func arrow(_ old: String, _ new: String) -> String { "\(old.isolated) → \(new.isolated)" }

    /// Only what's different, "4.50 → 5.00".
    private func changed(_ before: [String], _ after: [String]) -> String {
        zip(before, after).filter { $0 != $1 }.map(arrow).joined(separator: ", ")
    }

    // MARK: Undo

    private func item(_ row: AgentChangeRow, _ kept: KeptObject) -> AgentHistoryEntry.Item {
        .init(transaction: UUID(), title: row.title, detail: row.detail, look: row.look, before: nil, version: "", kept: [kept])
    }

    private func kept(_ object: NSManagedObject, _ before: SavedObject?) -> KeptObject {
        KeptObject(uri: object.objectID.uriRepresentation(), left: Self.fingerprint(object), before: before)
    }

    /// After a save that failed: nothing of the change is left to be saved later.
    private func takenBack() -> AgentToolError {
        context.rollback()
        return AgentToolError(Self.notSaved)
    }

    /// Everything about an object but what Dime changes by itself, such as the period a budget is in.
    private static func fingerprint(_ object: NSManagedObject) -> String {
        let ignored: Set<String> = object is RolloverBudget ? ["startDate", "green"] : ["order"]
        let snapshot = ObjectSnapshot(object)
        let values = snapshot.values.filter { !ignored.contains($0.key) }.map { key, value -> String in
            // A date's own description leaves out parts of a second.
            "\(key)=\((value as? Date).map { String($0.timeIntervalSinceReferenceDate) } ?? "\(value)")"
        }
        let relations = snapshot.relations.map { "\($0.key)=\($0.value.uriRepresentation().absoluteString)" }
        return SHA256.hash(data: Data((values + relations).sorted().joined(separator: "\u{1F}").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    func canPutBack(_ kept: KeptObject) -> Bool {
        if let uri = kept.uri {
            guard let object: NSManagedObject = object(uri), Self.fingerprint(object) == kept.left else { return false }
            // A goal or debt the person has used since stays.
            if kept.before == nil, let account = object as? Account { return (account.transactions?.count ?? 0) == 0 && (account.templates?.count ?? 0) == 0 }
            return true
        }
        guard let before = kept.before, let attributes = before.attributes else { return false }
        // Back already, by another way or from another device.
        if let id = attributes["id"] as? UUID {
            let request = NSFetchRequest<NSManagedObject>(entityName: before.entity)
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            guard let found = try? context.fetch(request), found.allSatisfy(\.isGone) else { return false }
        }
        guard before.relations.values.allSatisfy({ (object($0) as NSManagedObject?) != nil }) else { return false }
        // Not over a budget made since.
        switch before.entity {
        case "MainBudget": return data.overallBudget == nil
        case "Budget": return (object(before.relations["category"]) as Category?)?.budget == nil
        case "GroupBudget": return (object(before.relations["group"]) as CategoryGroup?)?.budget == nil
        default: return true
        }
    }

    /// Doesn't save.
    func putBack(_ kept: KeptObject) {
        let object: NSManagedObject? = object(kept.uri)
        guard let before = kept.before else {
            if let object { context.delete(object) }
            return
        }
        guard let snapshot = before.snapshot(in: context) else { return }
        if let object { snapshot.apply(to: object, in: context) } else { _ = snapshot.restore(in: context) }
    }
}
