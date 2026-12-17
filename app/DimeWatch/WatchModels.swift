import Foundation

// Only the phone reads the store. No Core Data objects or transaction history cross the link.
enum WatchRequest: Codable, Equatable {
    case refresh
    case save(WatchEntry)
    case undo(WatchEntry)
}

enum WatchReply: Codable, Equatable {
    case summary(WatchSummary)
    case saved(undoUntil: Date)
    case undone
    case locked
    case unavailable
    case changed
    case failed
}

struct WatchSummary: Codable, Equatable {
    struct Category: Codable, Identifiable, Equatable {
        let id: UUID
        let name: String
        let emoji: String
    }

    /// Main or one of the user's accounts, by the key budgets and preferences save it under.
    struct Account: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let symbol: String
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
    }

    let currency: String
    let digits: Int
    /// The latest transactions, newest first.
    let recent: [Item]
    let categories: [Category]
    let incomeCategories: [Category]
    /// Main first, then the user's accounts in their order.
    let accounts: [Account]
    let suggestedID: UUID?
    let suggestedIncomeID: UUID?
    let suggestedAccount: String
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
