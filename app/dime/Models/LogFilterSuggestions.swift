//
//  LogFilterSuggestions.swift
//  dime
//
//  Filters that what's typed in the Log's search could mean: "food" the category, "over 50" the amount, "#japan"
//  the tag. Picking one takes the words out of the search and narrows the Log instead.
//

import CoreData
import Foundation

struct LogFilterSuggestion: Identifiable {
    enum Icon: Equatable {
        case emoji(String)
        case symbol(String)
        case account(String)
        case none
    }

    let id: String
    let title: String
    let icon: Icon
    /// The log's filters with this one on.
    let filters: LogFilters
    /// What was typed can only mean this, as "over 50" can, so it's shown before it's picked.
    var isCertain = false
}

enum LogFilterSuggestions {
    /// Room for a glance, not a list to read.
    static let limit = 10

    static func find(_ text: String, adding filters: LogFilters, in context: NSManagedObjectContext, accounts: [AccountChoice], tags: [NoteTag], tracksIncome: Bool, currency: String) -> [LogFilterSuggestion] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        var found: [LogFilterSuggestion] = []
        func add(_ id: String, _ title: String, _ icon: LogFilterSuggestion.Icon, isCertain: Bool = false, _ change: (inout LogFilters) -> Void) {
            var changed = filters
            change(&changed)
            // It's on already.
            guard changed != filters else { return }
            found.append(LogFilterSuggestion(id: id, title: title, icon: icon, filters: changed, isCertain: isCertain))
        }

        if NoteTags.startsTag(text) {
            let key = NoteTag(String(text.dropFirst())).key
            for tag in tags where tag.key.hasPrefix(key) {
                add("tag-\(tag.key)", tag.label, .none) { $0.base.tags.insert(tag.key) }
            }
            return Array(found.prefix(limit))
        }

        if let range = Self.amounts(in: text) {
            add("amount", LogFilters.title(ofAmounts: range, currency: currency), .none, isCertain: true) {
                $0.base.minimum = range.from
                $0.base.maximum = range.to
            }
        }

        for income in tracksIncome ? [false, true] : [false] {
            let resolved = CategoryGroups.resolve(in: context, income: income)
            for group in resolved.groups where matches(group.wrappedName, text) {
                add("group-\(group.objectID)", group.wrappedName, .symbol("folder.fill")) {
                    let members = resolved.members(of: group).map(\.objectID)
                    $0.base.categories.subtract(members.map { .category($0) })
                    $0.base.categories.insert(.group(group.objectID))
                }
            }
            for category in resolved.flattenedCategories where matches(category.wrappedName, text) {
                let group = resolved.group(of: category)?.objectID
                guard !filters.base.isOn(category: category.objectID, in: group) else { continue }
                add("category-\(category.objectID)", category.wrappedName, .emoji(category.wrappedEmoji)) {
                    $0.base.categories.insert(.category(category.objectID))
                }
            }
        }

        // With only Main there's nothing to tell apart.
        if accounts.count > 1 {
            for account in accounts where matches(account.name, text) {
                add("account-\(account.key)", account.name, .account(account.symbol)) { $0.base.accounts.insert(account.key) }
            }
        }

        for tag in tags where matches(tag.name, text) {
            add("tag-\(tag.key)", tag.label, .none) { $0.base.tags.insert(tag.key) }
        }

        if let range = TransactionSearchQuery.parse(text).range, let picked = Self.dates(from: range) {
            add("dates", picked.title, .symbol("calendar")) { $0.show(picked) }
        }

        let calendar = TransactionSearchQuery.appCalendar()
        let weekend = LogFilters.weekend(in: calendar)
        for days in [weekend, Set(1 ... 7).subtracting(weekend)] {
            let title = LogFilters.title(ofWeekdays: days, calendar: calendar)
            guard names(title, text) else { continue }
            add("days-\(title)", title, .symbol("calendar")) { $0.base.weekdays = days }
        }

        for kind in EntryKind.allCases where (tracksIncome || kind != .income) && names(kind.name, text) {
            add("kind-\(kind.name)", kind.name, .none) { $0.kinds.insert(kind) }
        }
        let recurring = String(localized: "Recurring")
        if names(recurring, text) { add("recurring", recurring, .none) { $0.isRecurring = true } }
        let upcoming = String(localized: "Upcoming")
        if names(upcoming, text), !filters.isUpcoming { add("upcoming", upcoming, .none) { $0.toggleUpcoming() } }

        return Array(found.prefix(limit))
    }

    /// Whether what's typed is enough to mean one of the filters everyone has. Two letters could be anything, but
    /// two characters are a whole word in Japanese, Korean and Chinese, and so is a short name typed in full.
    static func names(_ name: String, _ text: String) -> Bool {
        guard matches(name, text) else { return false }
        if text.count > 2 || text.count == name.count { return true }
        return text.count == 2 && text.unicodeScalars.allSatisfy { (0x3040 ... 0xD7AF).contains($0.value) || (0xF900 ... 0xFAFF).contains($0.value) }
    }

    /// Whether a word in `name` starts with what's typed, whatever its capitals and accents.
    static func matches(_ name: String, _ text: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var start = name.startIndex
        while start < name.endIndex, let found = name.range(of: text, options: options, range: start ..< name.endIndex) {
            if found.lowerBound == name.startIndex { return true }
            let before = name[name.index(before: found.lowerBound)]
            // Chinese, Japanese and Thai names run on without spaces, so there any place will do.
            if !before.isLetter && !before.isNumber || !name[found.lowerBound].isASCII && !name.contains(" ") { return true }
            start = name.index(after: found.lowerBound)
        }
        return false
    }

    /// The days typed so far, up to today. A week, month or year on its own stays one that can be stepped through.
    static func dates(from range: TransactionSearchQuery.Range, now: Date = .now) -> LogDateFilter? {
        guard range.start <= now else { return nil }
        let monthStart = monthStartDaySetting()
        for type in [0, 1, 2, 3] {
            let period = InsightsPeriod(type: type, start: InsightsPeriod.start(containing: range.start, type: type, firstDayOfMonth: monthStart))
            if period.start == range.start, period.end == range.end { return LogDateFilter(period) }
        }
        let last = Calendar.current.date(byAdding: .day, value: -1, to: range.end) ?? range.start
        return .custom(range.start ... max(range.start, min(last, Calendar.current.startOfDay(for: now))))
    }

    /// "over 50", "> $50", "under 20" and "20-50". The words are English; the signs work in any language.
    static func amounts(in text: String, currencyCode: String? = TransactionAmountSearch.appCurrencyCode(), locale: Locale = .current) -> (from: Double?, to: Double?)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func value(_ words: Substring) -> Double? {
            TransactionAmountSearch.value(in: String(words), currencyCode: currencyCode, locale: locale)
        }

        let least = ["more than ", "at least ", "over ", "above ", ">=", "≥", ">"]
        let most = ["less than ", "at most ", "under ", "below ", "<=", "≤", "<"]
        for start in least where text.hasPrefix(start) {
            return value(text.dropFirst(start.count)).map { ($0, nil) }
        }
        for start in most where text.hasPrefix(start) {
            return value(text.dropFirst(start.count)).map { (nil, $0) }
        }

        for separator in ["-", "–", " to "] {
            let ends = text.components(separatedBy: separator)
            if ends.count == 2, let from = value(ends[0][...]), let to = value(ends[1][...]), from <= to { return (from, to) }
        }
        return nil
    }
}
