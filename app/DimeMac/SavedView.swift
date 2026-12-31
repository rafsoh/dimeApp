//
//  SavedView.swift
//  DimeMac
//
//  A view someone saved in the sidebar: a name, an emoji, filters and dates. What's stored refers to accounts and
//  categories by the ids every device shares, so a view means the same on another Mac. Kept free of SwiftUI and the
//  model, so the tests can check it.
//

import Foundation

struct SavedView: Codable, Equatable, Identifiable {
    enum Page: String, Codable { case log, insights }

    var id = UUID()
    var name: String
    var emoji: String
    /// The page it opens on: the one it was last saved from.
    var page: Page
    /// AccountChoice keys.
    var accounts: [String] = []
    var categories: [CategoryReference] = []
    /// NoteTag keys. Nil for none, as in a view saved before there were tags.
    var tags: [String]?
    var minimum: Double?
    var maximum: Double?
    var weekdays: [Int] = []
    /// Span's raw value.
    var span: Int
    /// The first day of the one period it always shows, or of the dates picked. Nil follows the current period.
    var firstDay: String?
    /// The last of the dates picked.
    var lastDay: String?
    /// Where it is in the list. Views moved on two devices at once can share one, and then go by id.
    var position: Double = 0
    /// When it last changed, in seconds since 1970: the latest version of a view wins.
    var changedAt: Double = 0
    /// Kept for a while after it's deleted, so another device deletes it too rather than sending it back.
    var isDeleted = false

    /// A category or group by its own id, written as "category:…" so newer kinds don't stop older versions reading a view.
    enum CategoryReference: Codable, Hashable {
        case category(UUID)
        case group(UUID)
        case uncategorised
        case uncategorisedExpenses
        case uncategorisedIncome
        case unknown(String)

        private static let categoryPrefix = "category:"
        private static let groupPrefix = "group:"

        init(text: String) {
            switch text {
            case "none": self = .uncategorised
            case "none-expenses": self = .uncategorisedExpenses
            case "none-income": self = .uncategorisedIncome
            default:
                if text.hasPrefix(Self.categoryPrefix), let id = UUID(uuidString: String(text.dropFirst(Self.categoryPrefix.count))) {
                    self = .category(id)
                } else if text.hasPrefix(Self.groupPrefix), let id = UUID(uuidString: String(text.dropFirst(Self.groupPrefix.count))) {
                    self = .group(id)
                } else {
                    self = .unknown(text)
                }
            }
        }

        var text: String {
            switch self {
            case let .category(id): return Self.categoryPrefix + id.uuidString
            case let .group(id): return Self.groupPrefix + id.uuidString
            case .uncategorised: return "none"
            case .uncategorisedExpenses: return "none-expenses"
            case .uncategorisedIncome: return "none-income"
            case let .unknown(text): return text
            }
        }

        init(from decoder: Decoder) throws { self.init(text: try decoder.singleValueContainer().decode(String.self)) }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(text)
        }
    }
}

// MARK: - Days

extension SavedView {
    /// A day as "2026-12-30": the same day in every time zone and calendar.
    static func text(for day: Date, calendar: Calendar) -> String {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func day(from text: String?, calendar: Calendar) -> Date? {
        guard let parts = text?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return gregorian(calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

// MARK: - The list

extension SavedView {
    /// How long a deleted one is kept for other devices to hear about it.
    static let keepsDeletedFor: Double = 180 * 86_400

    /// The views to show, in order.
    static func shown(_ all: [SavedView]) -> [SavedView] {
        all.filter { !$0.isDeleted }.sorted { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }
    }

    /// This Mac's views with iCloud's: the latest version of each. A view missing from one side is only new to it,
    /// because a deleted one leaves a note. With the same date on both, iCloud's stays, so two Macs can't keep swapping.
    /// `toSend` are the ones iCloud doesn't have as they are here.
    static func merged(here: [SavedView], iCloud: [SavedView]) -> (all: [SavedView], toSend: [SavedView]) {
        let there = Dictionary(iCloud.map { ($0.id, $0) }, uniquingKeysWith: { $0.changedAt >= $1.changedAt ? $0 : $1 })
        var all: [SavedView] = []
        var toSend: [SavedView] = []
        var seen = Set<UUID>()
        for view in here where seen.insert(view.id).inserted {
            if let other = there[view.id], other.changedAt >= view.changedAt {
                all.append(other)
            } else {
                all.append(view)
                toSend.append(view)
            }
        }
        all += there.values.filter { !seen.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        return (all, toSend)
    }

    /// The position for a row moved to `index` in a list it's no longer in: between its new neighbours, so only its own
    /// view changes.
    static func position(at index: Int, in others: [SavedView]) -> Double {
        let before = index > 0 && index <= others.count ? others[index - 1].position : nil
        let after = others.indices.contains(index) ? others[index].position : nil
        switch (before, after) {
        case let (before?, after?): return (before + after) / 2
        case let (before?, nil): return before + 1
        case let (nil, after?): return after - 1
        case (nil, nil): return 0
        }
    }

    /// Dated after its last version even if this Mac's clock is behind.
    func changed(now: Date = .now) -> SavedView {
        var copy = self
        copy.changedAt = max(now.timeIntervalSince1970, changedAt + 1)
        return copy
    }
}
