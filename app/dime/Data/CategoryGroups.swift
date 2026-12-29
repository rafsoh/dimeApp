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
    // MARK: - Membership list

    /// Reads `CategoryGroup.memberIDs`: UUIDs separated by commas, in any case, first occurrence kept. Anything that
    /// isn't a UUID is skipped.
    static func parse(_ memberIDs: String?) -> [UUID] {
        guard let memberIDs, !memberIDs.isEmpty else { return [] }
        var seen = Set<UUID>()
        var ids: [UUID] = []
        for part in memberIDs.split(separator: ",") {
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = UUID(uuidString: text), seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ids
    }

    /// Writes a membership list: lowercased, comma separated, duplicates dropped.
    static func format(_ ids: [UUID]) -> String {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }.map { $0.uuidString.lowercased() }.joined(separator: ",")
    }

    // MARK: - Resolving (pure)

    struct CategoryKey: Equatable {
        var id: UUID?
        var order: Int64
        var dateCreated: Date?
        var income: Bool
    }

    struct GroupKey: Equatable {
        var id: UUID?
        var memberIDs: [UUID]
        var dateCreated: Date?
        var income: Bool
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

    /// Which group keeps a category two groups list: the earliest made, then the smaller id. A group with no date
    /// loses to one with a date.
    static func groupWins(_ a: GroupKey, _ b: GroupKey) -> Bool {
        let da = a.dateCreated ?? .distantFuture, db = b.dateCreated ?? .distantFuture
        if da != db { return da < db }
        return (a.id?.uuidString.lowercased() ?? "~") < (b.id?.uuidString.lowercased() ?? "~")
    }

    /// Resolves groups against the categories this device has. Reading never writes anything.
    static func layout(groups: [GroupKey], categories: [CategoryKey]) -> Layout {
        var categoryIndex: [UUID: Int] = [:]
        for (index, category) in categories.enumerated() {
            guard let id = category.id else { continue }
            // Two categories with one id (a sync duplicate): the first in list order answers for the id.
            if let existing = categoryIndex[id], categoryPrecedes(categories[existing], category) { continue }
            categoryIndex[id] = index
        }

        var groupOf: [Int: Int] = [:]
        let byPrecedence = groups.indices.sorted { groupWins(groups[$0], groups[$1]) }
        for groupIndex in byPrecedence {
            let group = groups[groupIndex]
            for id in group.memberIDs {
                guard let categoryIndex = categoryIndex[id], groupOf[categoryIndex] == nil,
                      categories[categoryIndex].income == group.income else { continue }
                groupOf[categoryIndex] = groupIndex
            }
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

    // MARK: - Resolving managed objects

    static func key(_ category: Category) -> CategoryKey {
        CategoryKey(id: category.id, order: category.order, dateCreated: category.dateCreated, income: category.income)
    }

    static func key(_ group: CategoryGroup) -> GroupKey {
        GroupKey(id: group.id, memberIDs: parse(group.memberIDs), dateCreated: group.dateCreated, income: group.income)
    }

    /// Resolves the store's groups for one type. Pass every category of that type (or all of them).
    static func resolve(groups: [CategoryGroup], categories: [Category], income: Bool? = nil) -> Resolved {
        let groups = groups.filter { !$0.isDeleted && (income == nil || $0.income == income) }
        let categories = categories.filter { !$0.isDeleted && (income == nil || $0.income == income) }
        let layout = layout(groups: groups.map(key), categories: categories.map(key))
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
        return resolve(groups: groups, categories: categories, income: income)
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

    /// Every category id any group lists, live or not. Deletes the app makes by itself skip these.
    static func listedCategoryIDs(in context: NSManagedObjectContext) -> Set<UUID> {
        let groups = (try? context.fetch(NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup"))) ?? []
        return Set(groups.flatMap { parse($0.memberIDs) })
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
