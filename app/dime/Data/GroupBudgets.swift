//
//  GroupBudgets.swift
//  dime
//
//  A group's own budget: its categories' spending, with the same periods and rollover as a category budget. It is
//  its own entity (not a `Budget` without a category) because released versions unwrap `Budget.category`.
//

import CoreData
import Foundation

public extension GroupBudget {
    var wrappedDate: Date {
        startDate ?? Date.now
    }

    var endDate: Date {
        end(ofPeriodFrom: wrappedDate)
    }
}

extension GroupBudget {
    fileprivate func end(ofPeriodFrom start: Date) -> Date {
        switch type {
        case 1: return Calendar.current.date(byAdding: .day, value: 1, to: start)!
        case 2: return Calendar.current.date(byAdding: .day, value: 7, to: start)!
        case 3: return monthlyBudgetStart(after: start)
        case 4: return Calendar.current.date(byAdding: .year, value: 1, to: start)!
        default: return start
        }
    }

    /// The start of the period holding `now`. The stored start only moves on when Budgets is opened.
    func currentStart(now: Date) -> Date {
        var start = wrappedDate
        var end = self.end(ofPeriodFrom: start)
        while end <= now, end > start {
            start = end
            end = self.end(ofPeriodFrom: start)
        }
        return start
    }
}

extension DataController {
    /// Group budgets whose group can be seen: a hidden group's budget shows nowhere.
    func visibleGroupBudgets(in context: NSManagedObjectContext? = nil) -> [(budget: GroupBudget, group: CategoryGroup, members: [Category])] {
        let context = context ?? container.viewContext
        let budgets = (try? context.fetch(NSFetchRequest<GroupBudget>(entityName: "GroupBudget"))) ?? []
        guard !budgets.isEmpty else { return [] }
        let resolved = CategoryGroups.resolve(in: context, income: false)
        // Oldest first, as category budgets are, so every device lists them alike.
        let ordered = budgets.sorted { ($0.dateCreated ?? .distantPast, $0.id?.uuidString ?? "") < ($1.dateCreated ?? .distantPast, $1.id?.uuidString ?? "") }
        return ordered.compactMap { budget in
            guard !budget.isGone, let group = budget.group, !group.isGone, resolved.isVisible(group) else { return nil }
            return (budget, group, resolved.members(of: group))
        }
    }

    /// Spending against a group budget in its current period, in the main currency.
    func fetchRequestForGroupBudgetTransactions(budget: GroupBudget, members: [Category]) -> NSFetchRequest<Transaction> {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), budget.wrappedDate as CVarArg),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg),
            BudgetScope.members(members).predicate ?? NSPredicate(value: false),
            NSPredicate(format: "income = %d", false),
            TransferPredicate.excluded,
            budget.accountPredicate
        ])
        return request
    }

    /// What's left of a group budget this period, rollover included.
    func groupBudgetLeftover(_ budget: GroupBudget, members: [Category]) -> MoneyTotal {
        var leftover = results(for: fetchRequestForGroupBudgetTransactions(budget: budget, members: members)).total(using: currencyConverter)
        leftover.value = budget.amount - leftover.value
        if let carry = rolloverCarryIn(for: budget, scope: .members(members), at: budget.wrappedDate) {
            leftover.value += carry
        }
        return leftover
    }
}

extension CategoryGroupEditor {
    /// Changing which categories a group holds changes what its budget counted since rollover began, so the carry
    /// so far is locked in first, as editing a budget's shape does.
    /// Read through the editor's own context, so it counts the store being edited.
    func lockRollover(of group: CategoryGroup, converter: CurrencyConverter = DataController.shared.currencyConverter) {
        guard let budget = group.budget, !budget.isGone, budget.rolloverEnabled,
              let rollover = BudgetRollover(budget) else { return }
        let start = budget.currentStart(now: now ?? .now)
        let members = group.members(in: context)
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = BudgetRollover.spendingPredicate(rollover, before: start, scope: .members(members), accounts: budget.accountPredicate)
        let spent = ((try? context.fetch(request)) ?? []).total(using: converter).value
        guard let carry = rollover.carryIn(at: start, spentSinceAnchor: spent) else { return }
        budget.rolloverBalance = carry
        budget.rolloverAnchor = start
    }
}
