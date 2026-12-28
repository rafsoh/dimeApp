//
//  Currency.swift
//  dime
//
//  Created by Rafael Soh on 5/9/22.
//

import Foundation

struct Currency: Hashable {
    let name: String
    let code: String
    let symbol: String
}

extension Locale {
    func localizedCurrencySymbol(forCurrencyCode currencyCode: String) -> String? {
        guard let languageCode = languageCode, let regionCode = regionCode else { return nil }

        let components: [String: String] = [
            NSLocale.Key.languageCode.rawValue: languageCode,
            NSLocale.Key.countryCode.rawValue: regionCode,
            NSLocale.Key.currencyCode.rawValue: currencyCode
        ]

        let identifier = Locale.identifier(fromComponents: components)

        return Locale(identifier: identifier).currencySymbol
    }
}

extension Currency {
    static let currencyCodes: [String] = ["AED", "AFN", "ALL", "AMD", "ANG", "AOA", "ARS", "AUD", "AWG", "AZN", "BAM", "BBD", "BDT", "BGN", "BHD", "BIF", "BMD", "BND", "BOB", "BOV", "BRL", "BSD", "BTN", "BWP", "BYN", "BZD", "CAD", "CDF", "CHE", "CHF", "CHW", "CLF", "CLP", "CNY", "COP", "COU", "CRC", "CUC", "CUP", "CVE", "CZK", "DJF", "DKK", "DOP", "DZD", "EGP", "ERN", "ETB", "EUR", "FJD", "FKP", "GBP", "GEL", "GHS", "GIP", "GMD", "GNF", "GTQ", "GYD", "HKD", "HNL", "HRK", "HTG", "HUF", "IDR", "ILS", "INR", "IQD", "IRR", "ISK", "JMD", "JOD", "JPY", "KES", "KGS", "KHR", "KMF", "KPW", "KRW", "KWD", "KYD", "KZT", "LAK", "LBP", "LKR", "LRD", "LSL", "LTL", "LVL", "LYD", "MAD", "MDL", "MGA", "MKD", "MMK", "MNT", "MOP", "MRU", "MUR", "MVR", "MWK", "MXN", "MXV", "MYR", "MZN", "NAD", "NGN", "NIO", "NOK", "NPR", "NZD", "OMR", "PAB", "PEN", "PGK", "PHP", "PKR", "PLN", "PYG", "QAR", "RON", "RSD", "RUB", "RWF", "SAR", "SBD", "SCR", "SDG", "SEK", "SGD", "SHP", "SLL", "SOS", "SRD", "SSP", "STD", "SYP", "SZL", "THB", "TJS", "TMT", "TND", "TOP", "TRY", "TTD", "TWD", "TZS", "UAH", "UGX", "USD", "UYU", "UZS", "VES", "VND", "VUV", "WST", "XAF", "XAG", "XAU", "XBA", "XBB", "XCD", "XDR", "XFU", "XOF", "XPD", "XPF", "XPT", "YER", "ZAR", "ZMW"]

    // The list above predates some current codes (STN, SLE...), which a locale's currency can be.
    private static let knownCodes = Set(currencyCodes).union(NSLocale.commonISOCurrencyCodes.map { $0.uppercased() })

    /// An ISO 4217 code Dime knows, uppercased, or nil for anything else.
    static func knownCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespaces).uppercased()
        return knownCodes.contains(code) ? code : nil
    }

    /// Every currency above, named and with its symbol in the current locale. Each symbol makes a locale of its
    /// own, which took seconds on the main thread (DIME-IOS-57), and the views that hold this list are made again
    /// whenever their parent redraws (Settings makes the currency screen for its link), so it's built once per
    /// locale.
    static var allCurrencies: [Currency] {
        let locale = Locale.current
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cachedCurrencies, cached.locale == locale.identifier {
            return cached.list
        }

        let currencies: [Currency] = currencyCodes.map {
            let name = locale.localizedString(forCurrencyCode: $0) ?? ""
            let symbol = locale.localizedCurrencySymbol(forCurrencyCode: $0) ?? ""
            return Currency(name: name, code: $0, symbol: symbol)
        }
        cachedCurrencies = (locale.identifier, currencies)
        return currencies
    }

    private static let cacheLock = NSLock()
    private static var cachedCurrencies: (locale: String, list: [Currency])?
}
