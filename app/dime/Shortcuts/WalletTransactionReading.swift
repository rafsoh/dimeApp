//
//  WalletTransactionReading.swift
//  dime
//
//  Reads what a Wallet transaction automation hands a shortcut: its Amount as text, such as "S$12.50",
//  "4,50 €" or "-$5.00", its Merchant and its Card or Pass.
//

import Foundation

/// A Wallet transaction's Amount, read into what Dime logs.
struct WalletTransactionReading: Equatable {
    /// Always positive.
    var amount: Double
    /// A negative amount: money back from the merchant, logged as income.
    var isRefund: Bool
    /// The currency the amount names, or nil when it names none or one shared by several currencies, such as $.
    var currencyCode: String?

    /// Shortcuts' largest amount for a new transaction, as in New Transaction.
    static let largestAmount: Double = 100_000_000

    init(amount: Double, isRefund: Bool = false, currencyCode: String? = nil) {
        self.amount = amount
        self.isRefund = isRefund
        self.currencyCode = currencyCode
    }

    /// Nil when the text holds no amount above zero.
    init?(text: String) {
        let currencyCode = Self.currencyCode(in: text)

        guard let number = Self.number(in: text, fractionDigits: currencyCode.map { CurrencyDigits.fractionDigits(for: $0) }),
              number.value > 0, number.value <= Self.largestAmount
        else {
            return nil
        }

        self.init(amount: number.value, isRefund: number.negative, currencyCode: currencyCode)
    }

    /// Whether Wallet handed over no amount at all: blank text, or a zero such as "$0.00". Text with no digits
    /// in it, such as "Amount", is a setup mistake instead.
    static func isMissingAmount(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return true
        }

        return number(in: trimmed, fractionDigits: nil)?.value == 0
    }

    // MARK: Currency

    /// Symbols that name a single currency. "$", "¥", "kr" and "R" are left out: several currencies use them.
    private static let symbols: [String: String] = [
        "US$": "USD", "CA$": "CAD", "C$": "CAD", "A$": "AUD", "AU$": "AUD", "NZ$": "NZD", "HK$": "HKD",
        "S$": "SGD", "SG$": "SGD", "NT$": "TWD", "MX$": "MXN", "R$": "BRL", "CN¥": "CNY", "JP¥": "JPY",
        "RMB": "CNY", "元": "CNY", "円": "JPY", "€": "EUR", "£": "GBP", "₹": "INR", "₩": "KRW", "₱": "PHP",
        "₫": "VND", "₺": "TRY", "₪": "ILS", "฿": "THB", "₦": "NGN", "₴": "UAH", "₽": "RUB", "₸": "KZT",
        "₡": "CRC", "₲": "PYG", "₵": "GHS", "৳": "BDT", "₭": "LAK", "₮": "MNT", "₼": "AZN", "₾": "GEL",
        "zł": "PLN", "Kč": "CZK", "Ft": "HUF", "lei": "RON", "RM": "MYR", "Rp": "IDR",
    ]

    /// Characters an amount is written with, besides its currency.
    private static let numberCharacters = CharacterSet(charactersIn: "0123456789.,'’+-−–()").union(.whitespaces).union(CharacterSet(charactersIn: "\u{00A0}\u{202F}"))

    /// The currency the text names, by ISO code or a symbol that belongs to one currency only.
    static func currencyCode(in text: String) -> String? {
        let tokens = text.unicodeScalars
            .map { numberCharacters.contains($0) ? " " : String($0) }
            .joined()
            .split(separator: " ")
            .map(String.init)

        for token in tokens {
            if token.count == 3, token.allSatisfy(\.isLetter), let code = Currency.knownCode(token) {
                return code
            }

            if let code = symbols[token] {
                return code
            }

            // A symbol run together with other marks, such as "€*". Words only match whole, so a merchant's name
            // in the text can't pass for a currency.
            guard !token.allSatisfy(\.isLetter) else {
                continue
            }

            if let symbol = symbols.keys.filter({ token.contains($0) }).max(by: { $0.count < $1.count }) {
                return symbols[symbol]
            }
        }

        return nil
    }

    // MARK: Number

    /// The first number in the text, with "." or "," read as the decimal separator wherever the text puts it.
    static func number(in text: String, fractionDigits: Int?) -> (value: Double, negative: Bool)? {
        guard let first = text.firstIndex(where: { $0.isASCII && $0.isNumber }) else {
            return nil
        }

        let before = text[..<first]
        let negative = before.contains { "-−–".contains($0) } || (before.contains("(") && text.contains(")"))

        // The number runs on through digits, separators and group spaces.
        let allowed = Set("0123456789.,'’ \u{00A0}\u{202F}")
        var token = String(text[first...].prefix { allowed.contains($0) })
        while let last = token.last, !(last.isASCII && last.isNumber) {
            token.removeLast()
        }

        // Spaces and apostrophes only group digits.
        token.removeAll { " \u{00A0}\u{202F}'’".contains($0) }

        let dots = token.filter { $0 == "." }.count
        let commas = token.filter { $0 == "," }.count
        var normalised = token

        if dots > 0 && commas > 0 {
            // "1.234,56" or "1,234.56": whichever comes last is the decimal separator.
            let decimal: Character = token.lastIndex(of: ".")! > token.lastIndex(of: ",")! ? "." : ","
            let group: Character = decimal == "." ? "," : "."
            normalised.removeAll { $0 == group }
            normalised = normalised.replacingOccurrences(of: String(decimal), with: ".")
        } else if dots + commas > 0 {
            let separator: Character = dots > 0 ? "." : ","
            let digitsAfter = token.split(separator: separator, omittingEmptySubsequences: false).last?.count ?? 0

            // "1,234,567" groups. So does one separator before exactly three digits, as in "¥1,200", unless the
            // currency has three minor units. Wallet writes cents in full, so "4,5" or "4.50" is a decimal.
            if dots + commas > 1 || (digitsAfter == 3 && fractionDigits != 3) {
                normalised.removeAll { $0 == separator }
            } else {
                normalised = normalised.replacingOccurrences(of: String(separator), with: ".")
            }
        }

        guard let value = Double(normalised) else {
            return nil
        }

        return (value, negative)
    }

    // MARK: Merchant and card

    /// The merchant's name, tidied into a note: one line, single spaces, at most 60 characters.
    static func note(fromMerchant merchant: String?) -> String {
        let words = (merchant ?? "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return String(words.prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    /// Which of the account names the card belongs to: the one it matches exactly, else the longest one the card's
    /// name contains, or that contains the card's name. Case and accents are ignored. Nil when none match.
    static func accountIndex(forCard card: String?, among names: [String]) -> Int? {
        let fold: (String) -> String = {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let card = fold(card ?? "")
        guard !card.isEmpty else {
            return nil
        }

        let folded = names.map(fold)

        if let exact = folded.firstIndex(of: card) {
            return exact
        }

        // Short names such as "A" would match nearly any card.
        let candidates = folded.indices.filter { index in
            let name = folded[index]
            return name.count >= 3 && (card.contains(name) || name.contains(card))
        }

        return candidates.max { folded[$0].count < folded[$1].count }
    }
}
