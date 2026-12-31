//
//  Filters.swift
//  DimeMac
//
//  What the Log or Insights is narrowed to: any number of accounts, categories and tags, an amount range and days
//  of the week. A transaction has to pass every kind that's set, and any one choice within a kind. The period isn't one of
//  them. Kept free of SwiftUI and the model, so the tests can check it.
//

import CoreData

/// One category choice.
enum CategoryFilter: Hashable {
    case category(NSManagedObjectID)
    case uncategorised
    /// Only the spending, or only the income, that has no category.
    case uncategorisedOnly(income: Bool)
    /// Every category in a group.
    case group(NSManagedObjectID)
}

struct Filters: Equatable {
    enum Kind: CaseIterable { case accounts, categories, tags, amount, weekdays }

    /// AccountChoice keys.
    var accounts: Set<String> = []
    var categories: Set<CategoryFilter> = []
    /// NoteTag keys: "japan" for #Japan.
    var tags: Set<String> = []
    /// In the main currency, whichever way the money went.
    var minimum: Double?
    var maximum: Double?
    /// As Calendar numbers them: 1 is Sunday.
    var weekdays: Set<Int> = []

    var isEmpty: Bool { Kind.allCases.allSatisfy { !isSet($0) } }

    func isSet(_ kind: Kind) -> Bool {
        switch kind {
        case .accounts: return !accounts.isEmpty
        case .categories: return !categories.isEmpty
        case .tags: return !tags.isEmpty
        case .amount: return minimum != nil || maximum != nil
        case .weekdays: return !weekdays.isEmpty
        }
    }

    mutating func clear(_ kind: Kind) {
        switch kind {
        case .accounts: accounts = []
        case .categories: categories = []
        case .tags: tags = []
        case .amount: (minimum, maximum) = (nil, nil)
        case .weekdays: weekdays = []
        }
    }

    func clearing(_ kind: Kind) -> Filters {
        var copy = self
        copy.clear(kind)
        return copy
    }

    /// The two ends in order, however they were typed.
    var amounts: (from: Double?, to: Double?) {
        guard let minimum, let maximum, minimum > maximum else { return (minimum, maximum) }
        return (maximum, minimum)
    }

    /// To the cent, so an amount converted from another currency isn't left out by what rounding hides.
    func includes(amount: Double) -> Bool {
        let (from, to) = amounts
        let cents = (amount * 100).rounded()
        return cents >= ((from ?? 0) * 100).rounded() && to.map { cents <= ($0 * 100).rounded() } ?? true
    }

    func includes(weekday: Int) -> Bool { weekdays.isEmpty || weekdays.contains(weekday) }

    // MARK: Ticking

    mutating func toggle(account key: String) {
        if accounts.remove(key) == nil { accounts.insert(key) }
    }

    mutating func toggle(tag key: String) {
        if tags.remove(key) == nil { tags.insert(key) }
    }

    mutating func toggle(weekday: Int) {
        if weekdays.remove(weekday) == nil { weekdays.insert(weekday) }
        // Every day is the same as none.
        if weekdays.count == 7 { weekdays = [] }
    }

    mutating func toggleUncategorised() {
        let isOn = isUncategorisedOn
        categories.subtract([.uncategorised, .uncategorisedOnly(income: true), .uncategorisedOnly(income: false)])
        if !isOn { categories.insert(.uncategorised) }
    }

    var isUncategorisedOn: Bool {
        categories.contains(.uncategorised) || categories.contains(.uncategorisedOnly(income: true)) || categories.contains(.uncategorisedOnly(income: false))
    }

    func isOn(category: NSManagedObjectID, in group: NSManagedObjectID?) -> Bool {
        categories.contains(.category(category)) || group.map { categories.contains(.group($0)) } ?? false
    }

    /// A category in a group that's on turns off alone, leaving the rest of the group. The last one of a group turns
    /// the whole group on.
    mutating func toggle(category: NSManagedObjectID, in group: NSManagedObjectID?, members: [NSManagedObjectID]) {
        if let group, categories.remove(.group(group)) != nil {
            categories.formUnion(members.filter { $0 != category }.map { .category($0) })
        } else if categories.remove(.category(category)) == nil {
            categories.insert(.category(category))
            if let group, members.count > 1, members.allSatisfy({ categories.contains(.category($0)) }) {
                categories.subtract(members.map { .category($0) })
                categories.insert(.group(group))
            }
        }
    }

    mutating func toggle(group: NSManagedObjectID, members: [NSManagedObjectID]) {
        let wasOn = categories.contains(.group(group))
        categories.subtract(members.map { .category($0) })
        if wasOn { categories.remove(.group(group)) } else { categories.insert(.group(group)) }
    }

    /// These filters with only `filter` for categories: what opening one category or group from here means. A group
    /// that only some of was shown stays at those.
    func narrowed(to filter: CategoryFilter, members: [NSManagedObjectID] = []) -> Filters {
        var copy = self
        let shown = categories.intersection(members.map { .category($0) })
        copy.categories = shown.isEmpty || categories.contains(filter) ? [filter] : shown
        return copy
    }
}
