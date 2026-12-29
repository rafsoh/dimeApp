import Foundation

/// What the watch face shows: spending today, this week and this month, and the overall budget.
/// The phone works these out and sends them. The Watch keeps only the latest set, so the complications can draw
/// it. These are totals only: no transactions, notes, categories or accounts.
struct WatchGlance: Codable, Equatable {
    static let key = "glance"

    struct Total: Codable, Equatable {
        var spent: Double
        /// When the period ends and the next one starts from nothing.
        var until: Date
        /// Converted from another currency, or missing an amount without a rate: shown with "≈".
        var approximate = false
    }

    struct Budget: Codable, Equatable {
        /// What can be spent this period, with anything rolled over.
        var amount: Double
        var spent: Double
        var until: Date
        var approximate = false

        var left: Double { amount - spent }
        var isOver: Bool { spent > amount }

        /// How much of the budget is gone, from 0 to 1, as the phone's budget gauges show it.
        var share: Double {
            amount > 0 ? min(max(spent / amount, 0), 1) : (spent > 0 || amount < 0 ? 1 : 0)
        }
    }

    var currency: String
    var digits: Int
    var today: Total
    var week: Total
    var month: Total
    /// Nil when there's no overall budget.
    var budget: Budget?
    /// The phone's "hide amounts when locked" setting for its widgets, so the watch face follows it too.
    var hidesAmounts = true
    var made: Date

    /// The same figures, whenever they were worked out.
    func hasSameFigures(as other: WatchGlance?) -> Bool {
        guard var other else { return false }
        other.made = made
        return other == self
    }

    /// What was spent in `total`'s period at `date`. A period that has ended since starts again from nothing.
    func spent(_ total: Total, at date: Date) -> Double {
        date < total.until ? total.spent : 0
    }

    enum BudgetState: Equatable {
        case noBudget
        case current(Budget)
        /// The period ended after the phone last sent it. Only the phone knows what rolls over.
        case ended
    }

    func budget(at date: Date) -> BudgetState {
        guard let budget else { return .noBudget }
        return date < budget.until ? .current(budget) : .ended
    }

    /// Every moment after `date` when a figure changes by itself, for the complications' timeline.
    func changes(after date: Date) -> [Date] {
        Array(Set([today.until, week.until, month.until, budget?.until].compactMap { $0 }.filter { $0 > date })).sorted()
    }

    /// "$4.50", or "$312" from 100 up, where the cents don't fit on the watch face.
    func money(_ value: Double, approximate: Bool = false) -> String {
        let whole = abs(value) >= 100 || value.rounded() == value
        let text = value.formatted(.currency(code: currency).precision(.fractionLength(whole ? 0 : digits)))
        return approximate ? "≈" + text : text
    }
}

#if os(watchOS)
/// The latest glance, in the app group the Watch app shares with its complications. Excluded from backup.
enum WatchGlanceStore {
    static let group = "group.com.rafaelsoh.dime"

    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("WatchGlance.json")
    }

    static func load() -> WatchGlance? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WatchGlance.self, from: data)
    }

    /// Writes `glance` unless it's older than the one kept. True when the figures changed.
    @discardableResult
    static func save(_ glance: WatchGlance) -> Bool {
        let current = load()
        if let current, current.made > glance.made { return false }
        guard let file, let data = try? JSONEncoder().encode(glance) else { return false }
        do {
            // The complications read it in the background, before the wearer unlocks again.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            return false
        }
        return !glance.hasSameFigures(as: current)
    }
}
#endif
