//
//  LocalOrder.swift
//  dime
//
//  The order budgets, goals and debts were dragged into, on the iPhone and the Mac.
//

import CoreData

/// An order cards were dragged into, kept on this device only, outside the store: it isn't synced or backed up.
/// Cards it doesn't know yet, like new ones, come after those it does, in the order they'd have otherwise.
enum LocalOrder {
    private static let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")

    private static func storageKey(_ list: String) -> String {
        "localOrder.\(list)"
    }

    /// The object's id if it has one, which stays the same if the store is rebuilt from iCloud.
    static func key(for object: NSManagedObject) -> String {
        if object.entity.attributesByName["id"] != nil, let id = object.value(forKey: "id") as? UUID {
            return id.uuidString
        }
        return object.objectID.uriRepresentation().absoluteString
    }

    static func sorted<Item: NSManagedObject>(_ items: [Item], list: String) -> [Item] {
        guard let saved = defaults?.stringArray(forKey: storageKey(list)), !saved.isEmpty else { return items }

        var position: [String: Int] = [:]
        for (index, key) in saved.enumerated() where position[key] == nil {
            position[key] = index
        }

        return items.enumerated()
            .sorted { lhs, rhs in
                (position[key(for: lhs.element)] ?? Int.max, lhs.offset) < (position[key(for: rhs.element)] ?? Int.max, rhs.offset)
            }
            .map(\.element)
    }

    /// Saves `ordered` in that order, ahead of the cards the list already had, which keep theirs.
    static func save(_ ordered: [NSManagedObject], list: String) {
        let keys = ordered.map(key(for:))
        let moved = Set(keys)
        let rest = (defaults?.stringArray(forKey: storageKey(list)) ?? []).filter { !moved.contains($0) }
        defaults?.set(keys + rest, forKey: storageKey(list))
    }
}
