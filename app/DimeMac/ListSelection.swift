//
//  ListSelection.swift
//  DimeMac
//
//  A list's selection as Finder and Things handle it: click, ⌘-click, Shift-click, the arrow keys with and without
//  Shift, Select All, and which row to select after the selected ones are deleted. Kept free of SwiftUI and Core
//  Data, so the tests can check it on any platform.
//

import Foundation

struct ListSelection<ID: Hashable> {
    /// The selected rows.
    var selected: Set<ID> = []
    /// Where Shift-click and Shift-arrow extend from: the last row clicked or moved to without Shift.
    var anchor: ID?
    /// The row the arrow keys move from: the last one clicked or moved to, with or without Shift.
    var cursor: ID?

    enum Move: Equatable {
        case up, down, first, last
        /// Page Up and Page Down, by this many rows.
        case pageUp(Int), pageDown(Int)
    }

    /// Selects just this one, or nothing.
    mutating func select(_ id: ID?) {
        selected = id.map { [$0] } ?? []
        anchor = id
        cursor = id
    }

    /// A click on `id`: ⌘ adds or removes it, Shift selects the run from the anchor to it, and a plain click
    /// selects just it.
    mutating func click(_ id: ID, in order: [ID], command: Bool = false, shift: Bool = false) {
        if command {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            anchor = id
            cursor = id
        } else if shift, let run = run(from: anchor, to: id, in: order) {
            selected = run
            cursor = id
        } else {
            select(id)
        }
    }

    /// An arrow key, Home, End, Page Up or Page Down: the row it lands on, selected alone, or with Shift added to
    /// the run from the anchor. With nothing selected, Down starts at the top and Up at the bottom. Returns the row
    /// it landed on, to scroll to, or nil when the list is empty.
    @discardableResult
    mutating func move(_ move: Move, in order: [ID], extend: Bool = false) -> ID? {
        guard !order.isEmpty else { return nil }
        let current = cursor.flatMap { order.firstIndex(of: $0) }
        var index: Int
        switch move {
        case .first: index = 0
        case .last: index = order.count - 1
        case .up: index = current.map { $0 - 1 } ?? order.count - 1
        case .down: index = current.map { $0 + 1 } ?? 0
        case .pageUp(let rows): index = (current ?? 0) - rows
        case .pageDown(let rows): index = (current ?? -1) + rows
        }
        index = min(max(index, 0), order.count - 1)
        let id = order[index]
        if extend, let run = run(from: anchor, to: id, in: order) {
            selected = run
            cursor = id
        } else {
            select(id)
        }
        return id
    }

    /// A day's heading: takes all of its rows, or lets them go when they're all taken. The rest stay as they are.
    mutating func toggle(all ids: [ID]) {
        if selected.isSuperset(of: ids) { selected.subtract(ids) } else { selected.formUnion(ids) }
        anchor = ids.first
        cursor = ids.last
    }

    /// A press on `start` dragged to `end`: the run between them, on top of `kept`, what was selected before when ⌘ or
    /// Shift is held. Going back towards `start` lets go of rows again.
    mutating func drag(from start: ID, to end: ID, in order: [ID], keeping kept: Set<ID> = []) {
        guard let run = run(from: start, to: end, in: order) else { return }
        selected = kept.union(run)
        anchor = start
        cursor = end
    }

    mutating func selectAll(_ order: [ID]) {
        selected = Set(order)
        if anchor == nil || !selected.contains(anchor!) { anchor = order.first }
        if cursor == nil || !selected.contains(cursor!) { cursor = order.first }
    }

    /// The row to select once the selected ones are deleted: the first unselected row below the last selected one,
    /// or failing that, the nearest unselected row above, so pressing Delete again carries on down the list.
    func survivor(in order: [ID]) -> ID? {
        let indices = order.indices.filter { selected.contains(order[$0]) }
        guard let first = indices.first, let last = indices.last else { return nil }
        return order[(last + 1)...].first { !selected.contains($0) } ?? order[..<first].last { !selected.contains($0) }
    }

    /// Drops rows that are no longer shown, such as ones filtered or searched away, so nothing unseen is acted on.
    /// Returns whether anything changed.
    @discardableResult
    mutating func keep(only visible: [ID]) -> Bool {
        let kept = selected.intersection(visible)
        guard kept != selected else { return false }
        selected = kept
        if let anchor, !kept.contains(anchor) { self.anchor = nil }
        if let cursor, !kept.contains(cursor) { self.cursor = nil }
        return true
    }

    private func run(from anchor: ID?, to id: ID, in order: [ID]) -> Set<ID>? {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else { return nil }
        return Set(order[min(from, to)...max(from, to)])
    }
}
