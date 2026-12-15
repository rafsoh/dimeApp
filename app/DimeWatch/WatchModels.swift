import Foundation

// Only the phone reads the store. No Core Data objects or transaction history cross the link.
enum WatchRequest: Codable, Equatable {
    case refresh
    case save(WatchExpense)
    case undo(WatchExpense)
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

    struct Segment: Codable, Equatable {
        let hex: String
        let amount: Double
    }

    struct Budget: Codable, Equatable {
        let period: Int
        let remaining: Double
        let spentShare: Double
    }

    let currency: String
    let digits: Int
    let spent: Double
    let count: Int
    let segments: [Segment]
    let budget: Budget?
    let categories: [Category]
    let suggestedID: UUID?
    let approximate: Bool
    let missingRates: Bool
}

struct WatchExpense: Codable, Equatable {
    static let undoInterval: TimeInterval = 5 * 60

    let id: UUID
    let amount: WatchAmount
    let currency: String
    let categoryID: UUID?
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
