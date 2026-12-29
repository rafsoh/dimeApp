//
//  AmountInput.swift
//  dime
//
//  Typed amounts and the currency an edited transaction keeps, shared by the Mac's forms and tested in dimeTests.
//

import Foundation

/// Reads an amount someone typed, in whatever way their region writes numbers.
enum AmountInput {
    /// "12.50", "12,50", "1,234.56", "1.234,56", "1 234,5" and "1250" all read as you'd expect. A lone separator
    /// with three digits after it ("1,250", "1.250") is a thousands separator unless it's the region's decimal
    /// separator. Nil for text that isn't a number, and for nothing at all.
    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let spaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "'", "’"]
        let trimmed = String(text.filter { !spaces.contains($0) })
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else {
            return nil
        }
        guard let last = trimmed.lastIndex(where: { $0 == "." || $0 == "," }) else {
            return Double(trimmed)
        }

        let separator = trimmed[last]
        let before = trimmed[..<last].filter(\.isNumber)
        let after = String(trimmed[trimmed.index(after: last)...])
        let decimalSeparator = locale.decimalSeparator ?? "."
        let separatorsBefore = trimmed[..<last].filter { $0 == "." || $0 == "," }
        // The same separator more than once ("1,234,567") is always grouping.
        let isRepeated = separatorsBefore.contains(separator)
        let isDecimal = !isRepeated && (String(separator) == decimalSeparator || after.count != 3)

        if isDecimal {
            return Double("\(before.isEmpty ? "0" : before).\(after.isEmpty ? "0" : after)")
        }
        return Double(before + after)
    }

    /// Like `parse`, but a leading minus (or −) makes it negative, for balances that can be below zero.
    static func parseSigned(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first == "-" || first == "−" {
            return parse(String(trimmed.dropFirst()), locale: locale).map { -$0 }
        }
        return parse(trimmed, locale: locale)
    }

    /// What an amount field keeps of what was typed or pasted: digits (any script's, written as 0-9), the
    /// separators `parse` understands, and with `allowsNegative` one minus at the start. Letters, currency symbols
    /// and spaces are dropped, so "$1,234.50" pasted reads 1,234.50 and "asdf" leaves nothing.
    static func sanitized(_ text: String, allowsNegative: Bool = false) -> String {
        var result = ""
        for character in text {
            if let digit = character.wholeNumberValue, character.isNumber, (0...9).contains(digit) {
                result.append(Character(String(digit)))
            } else if character == "." || character == "," {
                result.append(character)
            } else if character == "\u{066B}" {
                result.append(".")  // Arabic decimal separator
            } else if character == "\u{066C}" {
                result.append(",")  // Arabic thousands separator
            } else if allowsNegative, result.isEmpty, character == "-" || character == "−" {
                result.append("-")
            }
        }
        return result
    }

    /// An amount as editable text in the person's region, with no grouping and up to `maximumFractionDigits`
    /// (enough to keep what was stored, not rounded to two places).
    static func text(for amount: Double, maximumFractionDigits: Int = 6, locale: Locale = .current) -> String {
        amount.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...maximumFractionDigits)))
    }
}

/// What an edit keeps of the transaction it changes.
enum TransactionEditRules {
    /// The currency to store after an edit. A transaction keeps the currency it was logged in, say 20 EUR on a
    /// USD account, unless it moves to another account, when it takes that account's currency, as on the iPhone.
    static func currency(stored: String?, accountChanged: Bool, newAccountCurrency: String) -> String? {
        accountChanged ? newAccountCurrency : stored
    }
}
