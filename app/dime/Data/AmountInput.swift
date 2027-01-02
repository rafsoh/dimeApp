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
        // Points outside the number belong to a symbol such as "kr." or "د.إ.". Kept, they made 12.50 read as 1250.
        let characters = Array(text)
        var number = characters.indices
        if characters.contains(where: \.isLetter), let first = characters.firstIndex(where: \.isNumber), let last = characters.lastIndex(where: \.isNumber) {
            // "Rs.500": a point right after a letter is the symbol's too.
            let startsWithPoint = first > 0 && ".,\u{066B}".contains(characters[first - 1]) && !(first > 1 && characters[first - 2].isLetter)
            let start = startsWithPoint ? first - 1 : first
            let end = last + 1 < characters.count && ".,\u{066B}".contains(characters[last + 1]) ? last + 2 : last + 1
            number = start ..< end
        }
        for (index, character) in characters.enumerated() {
            if let digit = character.wholeNumberValue, character.isNumber, (0...9).contains(digit) {
                result.append(Character(String(digit)))
            } else if character == "." || character == "," {
                guard number.contains(index) else { continue }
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
    /// (enough to keep what was stored, not rounded to two places). It's written as `sanitized` keeps it, so `parse`
    /// reads it back in regions with digits of their own, and an amount field leaves it as it is.
    static func text(for amount: Double, maximumFractionDigits: Int = 6, locale: Locale = .current) -> String {
        sanitized(amount.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...maximumFractionDigits))), allowsNegative: true)
    }

    /// The same, with an amount that has cents written the way its currency writes them: "93.70", not "93.7".
    static func text(for amount: Double, currencyCode: String, locale: Locale = .current) -> String {
        let digits = amount == amount.rounded() ? 0 : CurrencyDigits.fractionDigits(for: currencyCode)
        return sanitized(amount.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(digits...max(digits, 6)))), allowsNegative: true)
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

/// A sum typed into an amount field, such as 86.40/3 or 12+4.50, worked out as the iPhone's calculator does. A keyboard
/// has the operators on it already, so there's no operator row to turn on.
enum AmountSum {
    static func calculatorOperator(_ character: Character) -> CalculatorExpression.Operator? {
        switch character {
        case "+": return .add
        case "-", "−": return .subtract
        case "*", "×": return .multiply
        case "/", "÷": return .divide
        default: return nil
        }
    }

    static func hasOperator(_ text: String) -> Bool { text.contains { calculatorOperator($0) != nil } }

    /// What an amount field keeps of what was typed or pasted: amounts with one operator between them. An operator
    /// typed after another replaces it, and one with nothing before it is dropped. "=" puts the total in place of
    /// the sum. `stored` is the text of an amount already saved, which keeps every decimal it has.
    static func sanitized(_ text: String, currencyCode: String, stored: String = "", locale: Locale = .current) -> String {
        guard text != stored else { return text }
        guard hasOperator(text) else {
            let clean = AmountInput.sanitized(text)
            return clean == stored ? clean : TransactionEditRules.trimmingDecimals(clean, currencyCode: currencyCode, locale: locale)
        }

        var result = ""
        var number = ""
        var before: CalculatorExpression.Operator?
        func endNumber() {
            let clean = AmountInput.sanitized(number)
            result += before?.takesFactor == true
                ? trimmingFactor(clean, locale: locale)
                : TransactionEditRules.trimmingDecimals(clean, currencyCode: currencyCode, locale: locale)
            number = ""
        }
        for character in text {
            guard let op = calculatorOperator(character) else {
                number.append(character)
                continue
            }
            endNumber()
            guard let last = result.last else { continue }
            if calculatorOperator(last) != nil { result.removeLast() }
            result.append(character)
            before = op
        }
        endNumber()

        if text.contains("="), case .success(let total)? = Self.total(result, currencyCode: currencyCode, locale: locale), total > 0 {
            return AmountInput.sanitized(AmountInput.text(for: total, currencyCode: currencyCode, locale: locale))
        }
        return result
    }

    /// The sum worked out, rounded once to the currency's decimals. Nil when it can't be read.
    static func total(_ text: String, currencyCode: String, locale: Locale = .current) -> Result<Double, CalculatorExpression.Failure>? {
        let digits = CurrencyDigits.fractionDigits(for: currencyCode)
        var sum = CalculatorExpression()
        var number = ""

        /// False when the number doesn't fit in the calculator.
        func endNumber() -> Bool {
            defer { number = "" }
            guard !number.isEmpty else { return true }
            guard let value = AmountInput.parse(number, locale: locale), value < 1e12 else { return false }
            let plain = AmountInput.text(for: value, maximumFractionDigits: CalculatorExpression.maximumFactorDigits, locale: Locale(identifier: "en_US_POSIX"))
            return plain.allSatisfy { character in
                character == "."
                    ? sum.appendDecimalPoint(fractionDigits: digits)
                    : sum.append(digit: character.wholeNumberValue ?? -1, fractionDigits: digits)
            }
        }

        for character in text {
            guard let op = calculatorOperator(character) else {
                number.append(character)
                continue
            }
            guard endNumber() else { return .failure(.tooLarge) }
            guard sum.apply(op) else { return nil }
        }
        guard endNumber() else { return .failure(.tooLarge) }
        return sum.isEmpty ? nil : sum.total(fractionDigits: digits)
    }

    /// The amount typed, whether it's a number or a sum. Nil when it's neither, or the sum can't be an amount.
    static func value(_ text: String, currencyCode: String, locale: Locale = .current) -> Double? {
        guard hasOperator(text) else { return AmountInput.parse(text, locale: locale) }
        guard case .success(let total)? = Self.total(text, currencyCode: currencyCode, locale: locale) else { return nil }
        return total
    }

    /// A factor, such as a 1.0825 tax rate, has more decimals than an amount, up to what the calculator takes.
    private static func trimmingFactor(_ text: String, locale: Locale) -> String {
        let parts = text.components(separatedBy: AmountInput.decimalSeparator(of: locale))
        guard parts.count == 2, parts[1].count > CalculatorExpression.maximumFactorDigits else { return text }
        return String(text.dropLast(parts[1].count - CalculatorExpression.maximumFactorDigits))
    }
}
