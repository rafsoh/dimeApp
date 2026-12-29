//
//  CategoryGroups.swift
//  dime
//
//  A group is a folder of categories. It only adds its categories up: transactions stay on categories, and nothing
//  about a transaction, account, balance, budget or category (other than `Category.order`) changes when groups do.
//  The rules are in docs/category-groups.md.
//

import CoreData
import Foundation

enum CategoryGroups {
    // MARK: - Resolving (pure)

    struct CategoryKey: Equatable {
        var id: UUID?
        var order: Int64
        var dateCreated: Date?
        var income: Bool
    }

    struct GroupKey: Equatable {
        var id: UUID?
        var income: Bool
    }

    /// One `GroupMembership`: a category put in a group. Each is its own record, so two devices adding different
    /// categories to a group at the same time both keep theirs.
    struct Claim<Group> {
        var group: Group
        var categoryID: UUID
        var dateAdded: Date?
        var id: UUID?
    }

    /// One row of a top-level list. Indices point into the arrays given to `layout`.
    enum Row: Equatable {
        case group(Int, members: [Int])
        case category(Int)
    }

    struct Layout: Equatable {
        /// Groups and ungrouped categories in list order. A group sits where its first member sits.
        var rows: [Row]
        /// For each category index that is in a group, that group's index. A category is in at most one group.
        var groupOf: [Int: Int]
        /// Groups with no live member: hidden everywhere, never deleted by reading.
        var hidden: Set<Int>
    }

    /// The order categories are listed in everywhere: `order`, then `dateCreated`, then id. The same on every device.
    static func categoryPrecedes(_ a: CategoryKey, _ b: CategoryKey) -> Bool {
        if a.order != b.order { return a.order < b.order }
        let da = a.dateCreated ?? .distantPast, db = b.dateCreated ?? .distantPast
        if da != db { return da < db }
        return (a.id?.uuidString.lowercased() ?? "") < (b.id?.uuidString.lowercased() ?? "")
    }

    /// The group each category is in. When two devices put one category in different groups before syncing, the
    /// latest move wins, then the smaller id, so every device agrees. One with no date loses to one with a date.
    static func owners<Group>(_ claims: [Claim<Group>]) -> [UUID: Group] {
        func beats(_ a: Claim<Group>, _ b: Claim<Group>) -> Bool {
            let da = a.dateAdded ?? .distantPast, db = b.dateAdded ?? .distantPast
            if da != db { return da > db }
            return (a.id?.uuidString ?? "~") < (b.id?.uuidString ?? "~")
        }
        var winners: [UUID: Claim<Group>] = [:]
        for claim in claims {
            if let current = winners[claim.categoryID], !beats(claim, current) { continue }
            winners[claim.categoryID] = claim
        }
        return winners.mapValues(\.group)
    }

    /// Resolves groups against the categories this device has. Reading never writes anything.
    /// A claim's `group` is an index into `groups`.
    static func layout(groups: [GroupKey], categories: [CategoryKey], claims: [Claim<Int>]) -> Layout {
        var categoryIndex: [UUID: Int] = [:]
        for (index, category) in categories.enumerated() {
            guard let id = category.id else { continue }
            // Two categories with one id (a sync duplicate): the first in list order answers for the id.
            if let existing = categoryIndex[id], categoryPrecedes(categories[existing], category) { continue }
            categoryIndex[id] = index
        }

        // Only a claim on a category that's here and of the group's own type counts, so one that can't be shown
        // never takes a category from one that can.
        let winners = owners(claims.filter { claim in
            categoryIndex[claim.categoryID].map { categories[$0].income == groups[claim.group].income } ?? false
        })
        var groupOf: [Int: Int] = [:]
        for (id, group) in winners {
            if let index = categoryIndex[id] { groupOf[index] = group }
        }

        let sortedCategories = categories.indices.sorted { categoryPrecedes(categories[$0], categories[$1]) }
        var members: [Int: [Int]] = [:]
        for index in sortedCategories {
            if let group = groupOf[index] { members[group, default: []].append(index) }
        }

        var rows: [Row] = []
        var placed = Set<Int>()
        for index in sortedCategories {
            if let group = groupOf[index] {
                if placed.insert(group).inserted { rows.append(.group(group, members: members[group] ?? [])) }
            } else {
                rows.append(.category(index))
            }
        }

        let hidden = Set(groups.indices.filter { members[$0] == nil })
        return Layout(rows: rows, groupOf: groupOf, hidden: hidden)
    }

    // MARK: - Moving in an unfolded list (pure)

    /// A line of a list that shows each group with its categories under it.
    enum ListRow<ID: Hashable>: Equatable {
        case category(ID)
        case group(ID)
        case member(ID, of: ID)

        /// The group a category line is under.
        var parent: ID? {
            if case let .member(_, group) = self { return group }
            return nil
        }

        var category: ID? {
            switch self {
            case let .category(id), let .member(id, _): return id
            case .group: return nil
            }
        }
    }

    /// The list after a line is dropped at `destination` (counted as `onMove` does, before the line is taken out).
    /// A group brings its categories and never lands inside another. A category dropped between a group's lines
    /// joins it; dropped after a group's last line it stays out, unless it was already in that group.
    static func moving<ID: Hashable>(_ rows: [ListRow<ID>], from source: Int, to destination: Int) -> [ListRow<ID>] {
        guard rows.indices.contains(source), (0 ... rows.count).contains(destination) else { return rows }
        var rest = rows

        if case let .group(id) = rows[source] {
            let count = 1 + rows[(source + 1)...].prefix { $0.parent == id }.count
            guard destination < source || destination > source + count else { return rows }
            let block = rows[source ..< source + count]
            rest.removeSubrange(source ..< source + count)
            var index = destination > source ? destination - count : destination
            while index < rest.count, rest[index].parent != nil { index += 1 }
            rest.insert(contentsOf: block, at: index)
            return rest
        }

        guard destination != source, destination != source + 1, let id = rows[source].category else { return rows }
        rest.remove(at: source)
        let index = destination > source ? destination - 1 : destination
        var group: ID?
        if index < rest.count, let below = rest[index].parent {
            group = below
        } else if index > 0 {
            switch rest[index - 1] {
            case let .member(_, above) where above == rows[source].parent: group = above
            case let .group(above): group = above
            default: break
            }
        }
        rest.insert(group.map { .member(id, of: $0) } ?? .category(id), at: index)
        return rest
    }

    /// Where the line that shows a drop goes: above `rows[gap]`, or below them all. Nil when dropping there changes
    /// nothing. `moving` decides, so the line never promises something else.
    static func dropLine<ID: Hashable>(_ rows: [ListRow<ID>], from source: Int, to destination: Int) -> (gap: Int, isInGroup: Bool)? {
        let result = moving(rows, from: source, to: destination)
        guard result != rows else { return nil }
        let count: Int
        let landed: Int?
        if case let .group(id) = rows[source] {
            count = 1 + rows.filter { $0.parent == id }.count
            landed = result.firstIndex(of: rows[source])
        } else {
            count = 1
            landed = result.firstIndex { $0.category == rows[source].category && $0.category != nil }
        }
        guard let landed else { return nil }
        return (landed <= source ? landed : landed + count, result[landed].parent != nil)
    }

    /// The list with a line moved one place up (-1) or down (1), for menus and VoiceOver: a category in a group
    /// moves inside it, and anything else steps over whole groups. Nil when it's already at the end.
    static func stepping<ID: Hashable>(_ rows: [ListRow<ID>], at index: Int, by step: Int) -> [ListRow<ID>]? {
        guard rows.indices.contains(index) else { return nil }
        if let parent = rows[index].parent {
            guard rows.indices.contains(index + step), rows[index + step].parent == parent else { return nil }
            var result = rows
            result.swapAt(index, index + step)
            return result
        }
        var blocks: [[ListRow<ID>]] = []
        var current = 0
        for (position, row) in rows.enumerated() {
            if row.parent == nil || blocks.isEmpty { blocks.append([row]) } else { blocks[blocks.count - 1].append(row) }
            if position == index { current = blocks.count - 1 }
        }
        guard blocks.indices.contains(current + step) else { return nil }
        blocks.swapAt(current, current + step)
        return blocks.flatMap { $0 }
    }

    // MARK: - Resolving managed objects

    static func key(_ category: Category) -> CategoryKey {
        CategoryKey(id: category.id, order: category.order, dateCreated: category.dateCreated, income: category.income)
    }

    static func key(_ group: CategoryGroup) -> GroupKey {
        GroupKey(id: group.id, income: group.income)
    }

    /// Resolves the store's groups for one type. Pass every category of that type (or all of them), and every
    /// membership. They're passed in rather than read from `CategoryGroup.memberships`, which an import from another
    /// device may not have refreshed, and so that a screen fetching them redraws when one changes.
    static func resolve(groups: [CategoryGroup], categories: [Category], memberships: [GroupMembership], income: Bool? = nil) -> Resolved {
        let groups = groups.filter { !$0.isDeleted && (income == nil || $0.income == income) }
        let categories = categories.filter { !$0.isDeleted && (income == nil || $0.income == income) }
        let position = Dictionary(uniqueKeysWithValues: groups.enumerated().map { ($1.objectID, $0) })
        let claims = memberships.compactMap { membership -> Claim<Int>? in
            guard !membership.isDeleted, let id = membership.categoryID, let group = membership.group.flatMap({ position[$0.objectID] }) else { return nil }
            return Claim(group: group, categoryID: id, dateAdded: membership.dateAdded, id: membership.id)
        }
        let layout = layout(groups: groups.map(key), categories: categories.map(key), claims: claims)
        return Resolved(groups: groups, categories: categories, layout: layout)
    }

    /// Fetches and resolves in one go, for code that has no fetch requests of its own.
    static func resolve(in context: NSManagedObjectContext, income: Bool? = nil) -> Resolved {
        let groupRequest = NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup")
        let categoryRequest = NSFetchRequest<Category>(entityName: "Category")
        // Both are filtered by type in memory below. One stored without its type counts as an expense, which a
        // predicate of "income == NO" wouldn't match: a group would then look empty while its categories are here.
        let groups = (try? context.fetch(groupRequest)) ?? []
        let categories = (try? context.fetch(categoryRequest)) ?? []
        return resolve(groups: groups, categories: categories, memberships: groups.isEmpty ? [] : memberships(in: context), income: income)
    }

    static func memberships(in context: NSManagedObjectContext) -> [GroupMembership] {
        (try? context.fetch(NSFetchRequest<GroupMembership>(entityName: "GroupMembership"))) ?? []
    }

    struct Resolved {
        enum Row: Identifiable {
            case group(CategoryGroup, members: [Category])
            case category(Category)

            var id: NSManagedObjectID {
                switch self {
                case let .group(group, _): return group.objectID
                case let .category(category): return category.objectID
                }
            }
        }

        /// Visible groups in list order.
        let groups: [CategoryGroup]
        /// Groups and ungrouped categories in list order.
        let rows: [Row]
        private let membersByGroup: [NSManagedObjectID: [Category]]
        private let groupByCategory: [NSManagedObjectID: CategoryGroup]

        static let empty = Resolved(groups: [], categories: [], layout: Layout(rows: [], groupOf: [:], hidden: []))

        init(groups allGroups: [CategoryGroup], categories: [Category], layout: Layout) {
            var rows: [Row] = []
            var visible: [CategoryGroup] = []
            var members: [NSManagedObjectID: [Category]] = [:]
            var groupOf: [NSManagedObjectID: CategoryGroup] = [:]
            for row in layout.rows {
                switch row {
                case let .group(groupIndex, memberIndices):
                    let group = allGroups[groupIndex]
                    let list = memberIndices.map { categories[$0] }
                    rows.append(.group(group, members: list))
                    visible.append(group)
                    members[group.objectID] = list
                    for category in list { groupOf[category.objectID] = group }
                case let .category(index):
                    rows.append(.category(categories[index]))
                }
            }
            self.rows = rows
            groups = visible
            membersByGroup = members
            groupByCategory = groupOf
        }

        var hasGroups: Bool { !groups.isEmpty }

        /// A group's live members in list order. Empty for a hidden or unknown group.
        func members(of group: CategoryGroup) -> [Category] {
            membersByGroup[group.objectID] ?? []
        }

        func group(of category: Category) -> CategoryGroup? {
            groupByCategory[category.objectID]
        }

        func isVisible(_ group: CategoryGroup) -> Bool {
            membersByGroup[group.objectID] != nil
        }

        /// Every category in list order, members inside their group: the order pickers and old versions show.
        var flattenedCategories: [Category] {
            rows.flatMap { row -> [Category] in
                switch row {
                case let .group(_, members): return members
                case let .category(category): return [category]
                }
            }
        }
    }

    /// Every category id put in any group, whether the group or category is here yet or not. Deletes the app makes
    /// by itself skip these.
    static func listedCategoryIDs(in context: NSManagedObjectContext) -> Set<UUID> {
        Set(memberships(in: context).compactMap(\.categoryID))
    }

    // MARK: - Predicates

    /// Transactions in any of a group's live members. Never "all transactions": with no members it matches nothing.
    static func transactionPredicate(members: [Category]) -> NSPredicate {
        guard !members.isEmpty else { return NSPredicate(value: false) }
        return NSPredicate(format: "%K IN %@", #keyPath(Transaction.category), members)
    }
}

// MARK: - Display

extension CategoryGroup {
    var wrappedName: String { name ?? "" }

    /// The group's live categories in list order, fetched now. A screen that has its own fetch requests should
    /// resolve those instead.
    func members(in context: NSManagedObjectContext) -> [Category] {
        CategoryGroups.resolve(in: context, income: income).members(of: self)
    }

    /// The group's colour, falling back to its first member's.
    func wrappedColour(members: [Category]) -> String {
        if let colour, !colour.isEmpty { return colour }
        return members.first?.colour ?? "#F0973C"
    }
}
