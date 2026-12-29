//
//  BudgetDraft.swift
//  dime
//
//  A budget as typed in an editor, and saving it with the iPhone editor's rules: one overall budget, one budget per
//  category, the start day each period resets on, and what an edit does to rollover. The Mac's budget sheet saves
//  through this. Saving or deleting a budget only ever touches that budget: transactions, accounts and balances
//  are never changed.
//

import CoreData
import Foundation

struct BudgetDraft: Equatable {
    enum Target: Hashable {
        /// The overall budget, counting every category.
        case overall
        case category(NSManagedObjectID)
        /// A category group, counting all its categories.
        case group(NSManagedObjectID)
    }

    var target: Target?
    var amount: Double
    /// 1 day, 2 week, 3 month, 4 year, as stored on `Budget.type`.
    var type: Int16
    /// The weekday a weekly budget resets on, 1 (Sunday) to 7.
    var weekday: Int
    /// The day a monthly budget resets on: 1 to 28, or `lastDayOfMonthStartDay`.
    var monthDay: Int
    /// The day a yearly budget's year starts, within the last year.
    var yearStart: Date
    var rollover: Bool
    /// The accounts whose spending counts.
    var accounts: AccountScope = .all

    /// A new monthly budget that resets on the start of week and start of month chosen in Settings.
    static func new(target: Target? = nil, firstWeekday: Int, monthStartDay: Int = monthStartDaySetting()) -> BudgetDraft {
        BudgetDraft(
            target: target,
            amount: 0,
            type: 3,
            weekday: (1 ... 7).contains(firstWeekday) ? firstWeekday : 1,
            monthDay: monthStartDay == lastDayOfMonthStartDay ? lastDayOfMonthStartDay : min(max(monthStartDay, 1), 28),
            yearStart: Date.now,
            rollover: false
        )
    }

    /// What an existing budget holds, as the iPhone's editor reads it.
    init(editing budget: RolloverBudget, firstWeekday: Int, monthStartDay: Int = monthStartDaySetting(), calendar: Calendar = .current) {
        self = .new(firstWeekday: firstWeekday, monthStartDay: monthStartDay)
        if let budget = budget as? Budget {
            target = budget.category.map { Target.category($0.objectID) }
        } else if let budget = budget as? GroupBudget {
            target = budget.group.map { Target.group($0.objectID) }
        } else {
            target = .overall
        }
        amount = budget.amount
        type = (1 ... 4).contains(budget.type) ? budget.type : 3
        rollover = budget.rolloverEnabled
        accounts = DataController.resolvedAccounts(of: budget)
        guard let start = budget.startDate else { return }
        switch type {
        case 2:
            weekday = calendar.component(.weekday, from: start)
        case 3:
            monthDay = monthlyBudgetStartsOnLastDay(start, calendar: calendar) ? lastDayOfMonthStartDay : min(calendar.component(.day, from: start), 28)
        case 4:
            yearStart = start
        default:
            break
        }
    }

    init(target: Target?, amount: Double, type: Int16, weekday: Int, monthDay: Int, yearStart: Date, rollover: Bool, accounts: AccountScope = .all) {
        self.target = target
        self.amount = amount
        self.type = type
        self.weekday = weekday
        self.monthDay = monthDay
        self.yearStart = yearStart
        self.rollover = rollover
        self.accounts = accounts
    }

    /// The first day of the period holding `today`, as the iPhone's editor works it out.
    func startDate(today now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch type {
        case 1:
            return today
        case 2:
            let daysSinceStart = (calendar.component(.weekday, from: today) - weekday + 7) % 7
            return calendar.date(byAdding: .day, value: -daysSinceStart, to: today) ?? today
        case 4:
            return calendar.startOfDay(for: min(yearStart, now))
        default:
            return calculateStartOfMonthPeriod(earliestDate: today, startOfMonthDay: monthDay, calendar: calendar)
        }
    }

    /// The start of the period after the one starting at `start`, as `Budget.endDate` steps it.
    static func nextStart(type: Int16, after start: Date, calendar: Calendar = .current) -> Date {
        switch type {
        case 1: return calendar.date(byAdding: .day, value: 1, to: start) ?? start
        case 2: return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case 4: return calendar.date(byAdding: .year, value: 1, to: start) ?? start
        default: return monthlyBudgetStart(after: start, calendar: calendar)
        }
    }

    /// The period holding `now` for a budget starting at `start`, rolled forward like `updateBudgetDates()`.
    static func currentStart(type: Int16, start: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        var current = start
        var next = nextStart(type: type, after: current, calendar: calendar)
        while next <= now, next > current {
            current = next
            next = nextStart(type: type, after: current, calendar: calendar)
        }
        return current
    }

    /// The first day of the current period with these settings.
    func currentStart(now: Date = .now, calendar: Calendar = .current) -> Date {
        Self.currentStart(type: type, start: startDate(today: now, calendar: calendar), now: now, calendar: calendar)
    }
}

enum BudgetSaveProblem: Error, Equatable {
    case missingAmount
    case missingTarget
    /// There's already an overall budget, perhaps made on another device meanwhile.
    case overallExists
    /// The category already has a budget, or was deleted meanwhile.
    case categoryUnavailable
    /// The group already has a budget, or is gone.
    case groupUnavailable
    /// The budget being edited was deleted meanwhile, say on the iPhone.
    case deletedMeanwhile
}

extension DataController {
    var overallBudget: MainBudget? {
        results(for: fetchRequestForMainBudget()).first { !$0.isDeleted }
    }

    /// What a budget can count: Main, everyday accounts and debts, but not goals.
    var budgetAccountChoices: [AccountChoice] {
        [.main] + accounts().filter { Account.budgetablePredicate.evaluate(with: $0) }.map(AccountChoice.account)
    }

    /// The accounts a budget counts now, without any deleted since.
    static func resolvedAccounts(of budget: RolloverBudget) -> AccountScope {
        guard let context = budget.managedObjectContext else { return budget.countedAccounts }
        return budget.countedAccounts.resolved(existingAccountKeys: AccountScope.accountKeys(in: context))
    }

    /// The accounts as picked, except that every one picked is saved as all of them, so accounts added later count too.
    func savedAccounts(of draft: BudgetDraft) -> AccountScope {
        guard let keys = draft.accounts.keys else { return .all }
        return Set(budgetAccountChoices.map(\.key)).isSubset(of: keys) ? .all : draft.accounts
    }

    /// The first day of the period `budget` is in now, before any edit.
    func currentStart(of budget: RolloverBudget, now: Date = .now) -> Date {
        BudgetDraft.currentStart(type: budget.type, start: budget.startDate ?? now, now: now)
    }

    /// What has rolled into `budget`'s current period so far, under its saved settings.
    func currentCarry(of budget: RolloverBudget) -> Double {
        if let budget = budget as? GroupBudget {
            let members = budget.group?.members(in: container.viewContext) ?? []
            return rolloverCarryIn(for: budget, scope: .members(members), at: currentStart(of: budget)) ?? 0
        }
        return rolloverCarryIn(for: budget, category: (budget as? Budget)?.category, at: currentStart(of: budget)) ?? 0
    }

    /// What saving `draft` over `budget` (or as a new one, when nil) does to rollover.
    func rolloverChange(saving draft: BudgetDraft, over budget: RolloverBudget?) -> RolloverChange {
        guard let budget else { return draft.rollover ? .start : .unchanged }
        let categoryChanged: Bool
        if let budget = budget as? Budget {
            categoryChanged = draft.target != budget.category.map { BudgetDraft.Target.category($0.objectID) }
        } else if let budget = budget as? GroupBudget {
            categoryChanged = draft.target != budget.group.map { BudgetDraft.Target.group($0.objectID) }
        } else {
            categoryChanged = false
        }
        return RolloverChange.make(
            wasEnabled: budget.rolloverEnabled,
            isEnabled: draft.rollover,
            isNew: false,
            typeChanged: budget.type != draft.type,
            // Counting other accounts changes what was spent before, like another category would.
            categoryChanged: categoryChanged || Self.resolvedAccounts(of: budget) != savedAccounts(of: draft),
            amountChanged: budget.amount != draft.amount,
            startChanged: currentStart(of: budget) != draft.currentStart()
        )
    }

    /// Saves `draft` as a new budget, or over `budget`. Only the budget itself changes.
    @discardableResult
    func saveBudget(_ draft: BudgetDraft, editing budget: RolloverBudget?) -> Result<RolloverBudget, BudgetSaveProblem> {
        let context = container.viewContext
        if let budget, budget.managedObjectContext == nil || budget.isDeleted {
            return .failure(.deletedMeanwhile)
        }
        guard draft.amount > 0 else { return .failure(.missingAmount) }
        guard let target = draft.target else { return .failure(.missingTarget) }

        // Worked out under the saved settings, before they change.
        let change = rolloverChange(saving: draft, over: budget)
        let carry = change == .lockIn ? budget.map(currentCarry(of:)) ?? 0 : 0
        let startDate = draft.startDate()
        let currentStart = draft.currentStart()

        let saved: RolloverBudget
        switch target {
        case .overall:
            if let budget {
                // The overall budget stays the overall budget.
                guard budget is MainBudget else { return .failure(.missingTarget) }
                saved = budget
            } else {
                guard overallBudget == nil else { return .failure(.overallExists) }
                saved = MainBudget(context: context)
            }
        case let .category(id):
            guard let category = try? context.existingObject(with: id) as? Category, !category.isDeleted, !category.income else {
                return .failure(.categoryUnavailable)
            }
            if let budget = budget as? Budget {
                guard category.budget == nil || category.budget == budget else { return .failure(.categoryUnavailable) }
                budget.category = category
                saved = budget
            } else if budget == nil {
                guard category.budget == nil else { return .failure(.categoryUnavailable) }
                let created = Budget(context: context)
                created.category = category
                created.dateCreated = Date.now
                created.id = UUID()
                saved = created
            } else {
                return .failure(.missingTarget)
            }
        case let .group(id):
            guard let group = try? context.existingObject(with: id) as? CategoryGroup, !group.isDeleted, !group.income,
                  CategoryGroups.resolve(in: context, income: false).isVisible(group) else {
                return .failure(.groupUnavailable)
            }
            if let budget = budget as? GroupBudget {
                guard group.budget == nil || group.budget == budget else { return .failure(.groupUnavailable) }
                budget.group = group
                saved = budget
            } else if budget == nil {
                guard group.budget == nil else { return .failure(.groupUnavailable) }
                let created = GroupBudget(context: context)
                created.group = group
                created.dateCreated = Date.now
                created.id = UUID()
                saved = created
            } else {
                return .failure(.missingTarget)
            }
        }

        saved.startDate = startDate
        saved.amount = draft.amount
        saved.type = draft.type
        saved.countedAccounts = savedAccounts(of: draft)
        change.apply(to: saved, currentStart: currentStart, carry: budget == nil ? 0 : carry)
        save()
        return .success(saved)
    }
}
