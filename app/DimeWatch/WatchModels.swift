import Foundation

// The phone owns the ledger. The Watch receives a limited log and sends individual requests.
enum WatchRequest: Codable, Equatable {
    case refresh
    case save(WatchEntry)
    case undo(WatchReceipt)
    case check(WatchAttempt)

    var mutation: WatchAttempt? {
        switch self {
        case .save(let entry):
            return WatchAttempt(id: entry.id, transferID: entry.transferID, undo: false)
        case .undo(let receipt):
            return WatchAttempt(id: receipt.id, transferID: receipt.transferID, undo: true)
        case .refresh, .check:
            return nil
        }
    }
}

enum WatchReply: Codable, Equatable {
    case summary(WatchSummary)
    case saved(WatchReceipt)
    case undone
    case present
    case absent
    case locked
    case unavailable
    case changed
    case tooLarge
    case missingRate
    case failed
}

/// Only the original successful commit grants Undo. The phone compares every affected row.
struct WatchReceipt: Codable, Equatable {
    let id: UUID
    let transferID: UUID?
    let undoUntil: Date
    let fingerprint: Data
}

/// Write before sending. After a disconnect or relaunch, only ask the phone to check the IDs.
/// No amounts, accounts, category names or transaction history are written here. Only the complications' totals
/// are kept on the Watch, apart from this, in `WatchGlanceStore`.
struct WatchAttempt: Codable, Equatable {
    let id: UUID
    let transferID: UUID?
    let undo: Bool
}

struct WatchRecovery {
    let file: URL

    static func local() throws -> WatchRecovery {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
        return WatchRecovery(file: directory.appendingPathComponent("PendingWatchChange.json"))
    }

    func begin(_ attempt: WatchAttempt) throws {
        let data = try JSONEncoder().encode(attempt)
        #if os(watchOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    func pending() throws -> WatchAttempt? {
        do {
            return try JSONDecoder().decode(WatchAttempt.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func clear() throws {
        try FileManager.default.removeItem(at: file)
    }
}

struct WatchSummary: Codable, Equatable {
    struct Category: Codable, Identifiable, Equatable {
        let id: UUID
        let name: String
        let emoji: String
        /// The name of the group it's in, from a phone with groups. Grouped categories come after the others, each
        /// group's together.
        var group: String? = nil
        /// The group's id, so two groups with one name stay apart.
        var groupID: UUID? = nil
    }

    /// Main or one of the user's accounts, by the key budgets and preferences save it under.
    struct Account: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let symbol: String
        /// The account's own currency and its digits. Nil for one in the main currency, and from a phone before
        /// accounts had currencies.
        var currency: String? = nil
        var digits: Int? = nil
    }

    /// A row of the log, as the phone's Log shows it: one per transfer, in its own currency.
    struct Item: Codable, Identifiable, Equatable {
        let id: UUID
        let title: String
        let emoji: String?
        let amount: Double
        let currency: String
        let income: Bool
        let transfer: Bool
        let date: Date
        var fractionDigits: Int = 2
    }

    let currency: String
    let digits: Int
    /// The latest transactions, newest first.
    var recent: [Item]
    let categories: [Category]
    let incomeCategories: [Category]
    /// Main first, then the user's accounts in their order.
    let accounts: [Account]
    let suggestedID: UUID?
    let suggestedIncomeID: UUID?
    let suggestedAccount: String
    /// The watch face's totals. Nil from a phone before complications showed spending.
    var glance: WatchGlance? = nil

    /// What an entry from `account` is in: the account's own currency, or the main one.
    func currency(of account: String) -> String {
        accounts.first { $0.id == account }?.currency ?? currency
    }

    func digits(of account: String) -> Int {
        guard let own = accounts.first(where: { $0.id == account }), own.currency != nil else { return digits }
        return own.digits ?? digits
    }

    /// Whether an entry saved from its account is still in that account's currency.
    func keepsCurrency(of entry: WatchEntry) -> Bool {
        entry.currency == currency(of: entry.account)
    }

    /// Whether an amount typed for `account` under `previous` means the same here.
    func keepsCurrency(of account: String, since previous: WatchSummary) -> Bool {
        guard previous.currency == currency, previous.digits == digits else { return false }
        // An account that's gone is reported as that.
        guard accounts.contains(where: { $0.id == account }) else { return true }
        return previous.currency(of: account) == currency(of: account) && previous.digits(of: account) == digits(of: account)
    }

    func containsSelection(kind: WatchKind, account: String, destination: String?, category: UUID?) -> Bool {
        guard accounts.contains(where: { $0.id == account }) else { return false }
        if kind == .transfer {
            guard let destination else { return false }
            return destination != account && accounts.contains { $0.id == destination }
        }
        guard let category else { return true }
        return (kind == .income ? incomeCategories : categories).contains { $0.id == category }
    }
}

enum WatchKind: Int, Codable, CaseIterable {
    case expense, income, transfer
}

/// An expense, an income or a transfer. A transfer has no category and moves money from `account` to `toAccount`.
struct WatchEntry: Codable, Equatable {
    static let undoInterval: TimeInterval = 5 * 60

    let id: UUID
    let kind: WatchKind
    let amount: WatchAmount
    let currency: String
    let categoryID: UUID?
    let account: String
    let toAccount: String?
    // Separate from the outgoing transaction ID, as on iPhone. A partial transfer must
    // still be identifiable even if the outgoing row is missing.
    var transferID: UUID?
}

/// Keep the decimal separator and trailing zeros while editing. Locale affects display only.
struct WatchAmount: Codable, Equatable {
    private(set) var text = ""

    mutating func enter(_ key: String, digits: Int) {
        if key == "." {
            guard digits > 0, !text.contains(".") else { return }
            text = text.isEmpty ? "0." : text + "."
        } else if key.count == 1, "0123456789".contains(key) {
            if let point = text.firstIndex(of: ".") {
                guard text[point...].count <= digits else { return }
            } else if text.count >= 9 {
                return
            }
            text = text == "0" ? key : text + key
        }
    }

    mutating func delete() {
        if !text.isEmpty { text.removeLast() }
    }

    func value(digits: Int) -> Double? {
        var validated = WatchAmount()
        for character in text {
            validated.enter(String(character), digits: digits)
        }
        guard validated == self, let number = Double(text), number > 0 else { return nil }
        return number
    }
}

extension WatchRequest {
    /// A timeout or undecodable reply is ambiguous. Never replay a write to find out if it succeeded.
    var afterLostReply: WatchRequest {
        mutation.map(WatchRequest.check) ?? self
    }

    func accepts(_ reply: WatchReply) -> Bool {
        switch (self, reply) {
        case (.save(let entry), .saved(let receipt)):
            return entry.id == receipt.id && entry.transferID == receipt.transferID
        case (.refresh, .summary), (.refresh, .tooLarge), (.save, .present), (.save, .missingRate), (.undo, .undone),
             (.check, .present), (.check, .absent), (_, .unavailable), (_, .locked), (_, .changed), (_, .failed):
            return true
        default:
            return false
        }
    }

    func resolvesAttempt(with reply: WatchReply) -> Bool {
        guard accepts(reply) else { return false }
        if case .check = self {
            return reply == .present || reply == .absent || reply == .changed
        }
        // A specific failure from the phone means the write was refused or rolled back.
        return mutation != nil
    }
}


extension WatchReply {
    /// Keep interactive messages below the WCSession payload limit. Reduce history first,
    /// never the list of accounts or categories the user needs to review a save.
    func messageData(maxBytes: Int = 60 * 1024) throws -> Data {
        let encoder = JSONEncoder()
        var data = try encoder.encode(self)
        guard data.count > maxBytes, case .summary(var summary) = self else { return data }
        while data.count > maxBytes, summary.recent.count > 1 {
            summary.recent.removeLast(summary.recent.count / 2)
            data = try encoder.encode(WatchReply.summary(summary))
        }
        if data.count > maxBytes { return try encoder.encode(WatchReply.tooLarge) }
        return data
    }
}
