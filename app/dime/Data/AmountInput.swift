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
        let decimalSeparator = decimalSeparator(of: locale)
        let separatorsBefore = trimmed[..<last].filter { $0 == "." || $0 == "," }
        // The same separator more than once ("1,234,567") is always grouping.
        let isRepeated = separatorsBefore.contains(separator)
        let isDecimal = !isRepeated && (String(separator) == decimalSeparator || after.count != 3)

        if isDecimal {
            return Double("\(before.isEmpty ? "0" : before).\(after.isEmpty ? "0" : after)")
        }
        return Double(before + after)
    }

    /// The region's decimal separator as `sanitized` writes it: Arabic and Persian's ٫ is kept as a point.
    static func decimalSeparator(of locale: Locale) -> String {
        let separator = locale.decimalSeparator ?? "."
        return separator == "\u{066B}" ? "." : separator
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

    /// The same, with an amount that has cents written the way its currency writes them: "93.70", not "93.7".
    static func text(for amount: Double, currencyCode: String, locale: Locale = .current) -> String {
        let digits = amount == amount.rounded() ? 0 : CurrencyDigits.fractionDigits(for: currencyCode)
        return amount.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(digits...max(digits, 6))))
    }
}

/// What entering or editing a transaction stores, following the iPhone's entry screen.
enum TransactionEditRules {
    /// The currency to store after an edit. A transaction keeps the currency it was logged in, say 20 EUR on a USD
    /// account, even when it moves to another account: relabelling it would change what it was worth. Only picking
    /// another currency changes it. A missing currency means the main one, and picking that leaves it missing.
    static func currency(stored: String?, chosen: String?, mainCurrency: String) -> String? {
        guard let chosen, !CurrencyPreferences.isSameCurrency(stored, as: chosen, mainCurrency: mainCurrency) else {
            return stored
        }
        return chosen.uppercased()
    }

    /// The amount to store. An edit that changed neither the amount nor the currency keeps exactly what was stored,
    /// however many decimals that has; anything typed is cut to what the currency has, so ¥12.5 is ¥12.
    static func amount(typed: Double, stored: Double? = nil, isUnchanged: Bool = false, currencyCode: String) -> Double {
        if let stored, isUnchanged { return stored }
        // Nothing real is this large, and past it a Double can't hold the decimals. Zero can't be saved.
        guard typed < 1e12 else { return 0 }
        return AmountEntry.truncated(typed, fractionDigits: CurrencyDigits.fractionDigits(for: currencyCode))
    }

    /// Typed text without decimals its currency doesn't have: "12.505" in dollars is "12.50", "12.5" in yen is "12".
    /// Thousands separators are left alone.
    static func trimmingDecimals(_ text: String, currencyCode: String, locale: Locale = .current) -> String {
        let parts = text.components(separatedBy: AmountInput.decimalSeparator(of: locale))
        guard parts.count == 2 else { return text }
        let digits = CurrencyDigits.fractionDigits(for: currencyCode)
        guard digits > 0 else { return parts[0] }
        guard parts[1].count > digits else { return text }
        return String(text.dropLast(parts[1].count - digits))
    }

    /// Whether a new transaction's currency becomes the last used one. Not when it only came from an account with a
    /// currency of its own: the next one in Main shouldn't start in a travel card's currency.
    static func recordsAsLastUsed(_ code: String, wasChosen: Bool, accountCurrency: String, mainCurrency: String) -> Bool {
        let account = accountCurrency.uppercased()
        return wasChosen || account == mainCurrency.uppercased() || code.uppercased() != account
    }
}
