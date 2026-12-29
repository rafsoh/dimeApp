//
//  CategoryGroupEditor.swift
//  dime
//
//  Every change to groups goes through here. Each one is made by the person: nothing calls these on launch, on
//  import, or while reading. They write `CategoryGroup`, `GroupMembership` and `GroupBudget` objects and `Category.order`, and nothing
//  else (tested by `CategoryGroupsOnlyAddTests`). They don't save: the caller saves once, so one action is one save.
//

import CoreData
import Foundation

struct CategoryGroupEditor {
    let context: NSManagedObjectContext

    enum EditError: Error, Equatable {
        /// A group needs at least one category.
        case noCategories
        /// The last category can't be taken out; ungroup instead.
        case lastCategory
        /// Expense and income categories can't share a group.
        case mixedTypes
        case missingName
    }

    /// What a change did beyond what was asked, for the toast that says so.
    struct Outcome: Equatable {
        /// Groups removed because the change took away their last category.
        var removedGroupNames: [String] = []
    }

    // MARK: - Make

    /// Makes a group from ticked categories. A ticked category in another group moves; a group left with no
    /// categories by that is removed. The group sits where its first ticked category sat, members together.
    func makeGroup(name: String, colour: String?, categories: [Category]) throws -> (group: CategoryGroup, outcome: Outcome) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw EditError.missingName }
        let categories = live(categories)
        guard let first = categories.first else { throw EditError.noCategories }
        guard categories.allSatisfy({ $0.income == first.income }) else { throw EditError.mixedTypes }

        let before = CategoryGroups.resolve(in: context, income: first.income)
        let outcome = takeFromOtherGroups(categories, joining: nil, resolved: before)

        let group = CategoryGroup(context: context)
        group.id = UUID()
        group.name = name
        group.colour = colour ?? first.colour
        group.income = first.income
        group.dateCreated = Date()
        join(categories.compactMap(\.id), group)

        renumber(income: first.income)
        return (group, outcome)
    }

    // MARK: - Membership

    /// Sets which categories a group holds, from the group sheet or Add Categories. Categories ticked here are added
    /// (moving from another group if they were in one); live members unticked here are taken out. Ids that name no
    /// category on this device are kept: the category may still be on its way from iCloud.
    func setMembers(_ categories: [Category], of group: CategoryGroup) throws -> Outcome {
        let categories = live(categories)
        guard !categories.isEmpty else { throw EditError.lastCategory }
        guard categories.allSatisfy({ $0.income == group.income }) else { throw EditError.mixedTypes }

        let before = CategoryGroups.resolve(in: context, income: group.income)
        let liveIDs = Set(before.members(of: group).compactMap(\.id))
        let tickedIDs = categories.compactMap(\.id)
        let removedIDs = liveIDs.subtracting(tickedIDs)

        if !removedIDs.isEmpty || tickedIDs.contains(where: { !liveIDs.contains($0) }) {
            lockRollover(of: group)
        }
        let outcome = takeFromOtherGroups(categories, joining: group, resolved: before)
        letGo(of: removedIDs, except: group, resolved: before)

        leave(removedIDs, group)
        join(tickedIDs, group, moving: Set(tickedIDs).subtracting(liveIDs))

        renumber(income: group.income)
        return outcome
    }

    func add(_ categories: [Category], to group: CategoryGroup) throws -> Outcome {
        let resolved = CategoryGroups.resolve(in: context, income: group.income)
        return try setMembers(resolved.members(of: group) + live(categories), of: group)
    }

    /// Takes one category out. Refused for the last one: the person ungroups instead.
    func remove(_ category: Category, from group: CategoryGroup) throws {
        let resolved = CategoryGroups.resolve(in: context, income: group.income)
        let members = resolved.members(of: group)
        guard members.contains(category) else { return }
        guard members.count > 1 else { throw EditError.lastCategory }
        _ = try setMembers(members.filter { $0 != category }, of: group)
    }

    /// Moves one category into a group. Its old group goes if this was its last category.
    func move(_ category: Category, to group: CategoryGroup) throws -> Outcome {
        try add([category], to: group)
    }

    /// The group a move or a delete would leave with no categories, for the warning shown before it.
    func groupEmptied(byTaking category: Category) -> CategoryGroup? {
        let resolved = CategoryGroups.resolve(in: context, income: category.income)
        guard let group = resolved.group(of: category), resolved.members(of: group) == [category] else { return nil }
        return group
    }

    // MARK: - Name and colour

    func rename(_ group: CategoryGroup, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw EditError.missingName }
        if group.name != name { group.name = name }
    }

    func recolour(_ group: CategoryGroup, to colour: String) {
        if group.colour != colour { group.colour = colour }
    }

    // MARK: - Ungroup and delete

    /// Removes the group and its own budget. Its categories, their transactions and budgets stay as they are.
    /// A hidden group that also lists them (one made on another device at the same time, that lost them in sync)
    /// lets them go too, so it doesn't come back holding them.
    func ungroup(_ group: CategoryGroup) {
        guard !group.isDeleted, group.managedObjectContext != nil else { return }
        let resolved = CategoryGroups.resolve(in: context, income: group.income)
        let leaving = Set(resolved.members(of: group).compactMap(\.id))
        // They stay where the group was, even if an older version had put them in other places.
        write(order: resolved.flattenedCategories)
        letGo(of: leaving, except: group, resolved: resolved)
        delete(group)
    }

    /// Deletes a group with its memberships as fetched now: the relationship the cascade follows may not have
    /// caught up with an import.
    private func delete(_ group: CategoryGroup) {
        memberships(of: group).forEach(context.delete)
        context.delete(group)
    }

    /// Takes categories leaving `group` off every other list that names them: two devices can put one category in
    /// two groups at once, and it would otherwise turn up in the other instead of in none. Their budgets don't
    /// change, since the category never counted there.
    private func letGo(of leaving: Set<UUID>, except group: CategoryGroup, resolved: CategoryGroups.Resolved) {
        guard !leaving.isEmpty else { return }
        for other in allGroups() where other != group && !other.isDeleted && other.income == group.income {
            let ids = listed(in: other)
            guard !ids.isDisjoint(with: leaving) else { continue }
            if ids.isSubset(of: leaving), !resolved.isVisible(other) {
                delete(other)
            } else {
                leave(leaving, other)
            }
        }
    }

    /// The groups that moving `categories` into `target` (or a new group, if nil) would leave empty, and so remove,
    /// with their budgets. Ask before going ahead when one has a budget.
    func groupsEmptied(byMoving categories: [Category], into target: CategoryGroup?) -> [CategoryGroup] {
        guard let income = categories.first?.income else { return [] }
        let resolved = CategoryGroups.resolve(in: context, income: income)
        let moving = Set(categories.map(\.objectID))
        return resolved.groups.filter { group in
            group != target && resolved.isVisible(group) && resolved.members(of: group).allSatisfy { moving.contains($0.objectID) }
        }
    }

    /// Called by the person's own delete of a category, before it's deleted. Takes the category out of its group and
    /// removes the group if it was the last one. Deletes the app makes by itself never call this.
    func categoryWillBeDeleted(_ category: Category) -> Outcome {
        guard let id = category.id else { return Outcome() }
        var outcome = Outcome()
        let emptied = groupEmptied(byTaking: category)
        let listing = allGroups().filter { !$0.isDeleted && listed(in: $0).contains(id) }
        // Its spending stops counting towards its group's budget, so what earlier periods left is settled first. For
        // every group before any changes: taking it out of one can show it in another that lists it too.
        listing.forEach { lockRollover(of: $0) }
        if let emptied {
            outcome.removedGroupNames.append(emptied.wrappedName)
            delete(emptied)
        }
        for group in listing where group != emptied {
            leave([id], group)
        }
        return outcome
    }

    // MARK: - Reorder

    /// Writes a new top-level order from Reorder, where each group is one row that carries its members.
    func reorder(_ rows: [CategoryGroups.Resolved.Row]) {
        let ordered = rows.flatMap { row -> [Category] in
            switch row {
            case let .group(_, members): return members
            case let .category(category): return [category]
            }
        }
        write(order: ordered)
    }

    // MARK: - Budgets

    func makeBudget(for group: CategoryGroup, amount: Double, type: Int16, startDate: Date, accountScope: String?) -> GroupBudget {
        if let existing = group.budget, !existing.isDeleted { return existing }
        let budget = GroupBudget(context: context)
        budget.id = UUID()
        budget.dateCreated = Date()
        budget.amount = amount
        budget.type = type
        budget.startDate = startDate
        budget.accountScope = accountScope
        budget.group = group
        return budget
    }

    // MARK: - Helpers

    private func live(_ categories: [Category]) -> [Category] {
        var seen = Set<NSManagedObjectID>()
        return categories.filter { !$0.isDeleted && $0.managedObjectContext != nil && seen.insert($0.objectID).inserted }
    }

    private func allGroups() -> [CategoryGroup] {
        (try? context.fetch(NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup"))) ?? []
    }

    private func memberships(of group: CategoryGroup) -> [GroupMembership] {
        CategoryGroups.memberships(in: context).filter { !$0.isDeleted && $0.group == group }
    }

    /// Every category id the group lists, here or not.
    private func listed(in group: CategoryGroup) -> Set<UUID> {
        Set(memberships(of: group).compactMap(\.categoryID))
    }

    /// Adds one record for each category that isn't listed yet, and leaves the others' records alone. One that's
    /// listed but was in another group until now (`moving`) is dated now, so this counts as the latest move.
    private func join(_ ids: [UUID], _ group: CategoryGroup, moving: Set<UUID> = []) {
        let existing = memberships(of: group)
        var known = Set(existing.compactMap(\.categoryID))
        let now = Date()
        for membership in existing where membership.categoryID.map(moving.contains) ?? false {
            membership.dateAdded = now
        }
        for id in ids where known.insert(id).inserted {
            let membership = GroupMembership(context: context)
            membership.id = UUID()
            membership.categoryID = id
            membership.dateAdded = now
            membership.group = group
        }
    }

    private func leave(_ ids: Set<UUID>, _ group: CategoryGroup) {
        guard !ids.isEmpty else { return }
        for membership in memberships(of: group) where membership.categoryID.map(ids.contains) ?? false {
            context.delete(membership)
        }
    }

    /// Takes categories out of every other group that lists them. A group whose last live category leaves is
    /// removed, as the person was told before confirming.
    private func takeFromOtherGroups(_ categories: [Category], joining target: CategoryGroup?, resolved: CategoryGroups.Resolved) -> Outcome {
        var outcome = Outcome()
        let movingIDs = Set(categories.compactMap(\.id))
        let moving = Set(categories.map(\.objectID))
        let listing = allGroups().filter { $0 != target && !$0.isDeleted && !listed(in: $0).isDisjoint(with: movingIDs) }
        // All before any changes: taking a category out of one group can show it in another that lists it too.
        listing.forEach { lockRollover(of: $0) }
        for group in listing {
            let liveMembers = resolved.members(of: group)
            if resolved.isVisible(group), liveMembers.allSatisfy({ moving.contains($0.objectID) }) {
                outcome.removedGroupNames.append(group.wrappedName)
                delete(group)
            } else {
                leave(movingIDs, group)
            }
        }
        return outcome
    }

    /// Keeps `Category.order` in list order (each group's members together, where the group sits), so older
    /// versions show the same list. Only categories whose number changes are written.
    private func renumber(income: Bool) {
        let resolved = CategoryGroups.resolve(in: context, income: income)
        write(order: resolved.flattenedCategories)
    }

    private func write(order categories: [Category]) {
        for (index, category) in categories.enumerated() where category.order != Int64(index) {
            category.order = Int64(index)
        }
    }
}
