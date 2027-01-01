//
//  CurrencyConverter.swift
//  dime
//

import Foundation

protocol ExchangeRateProviding {
    /// Units of `currencyCode` one US dollar bought on `date`, or nil when that isn't known.
    func unitsPerDollar(of currencyCode: String, on date: Date) -> Double?
}

struct MoneyEntry {
    var id: UUID?
    var amount: Double
    /// nil is a transaction stored before currencies were, which is in the main currency.
    var currencyCode: String?
    var date: Date
    var income: Bool
}

struct ConversionReport: Equatable {
    private(set) var convertedCount = 0
    private(set) var excludedCount = 0
    private(set) var excludedIDs: [UUID] = []
    private(set) var excludedCurrencies: Set<String> = []

    var isApproximate: Bool { convertedCount > 0 }
    var isComplete: Bool { excludedCount == 0 }

    mutating func recordConverted() {
        convertedCount += 1
    }

    mutating func recordExcluded(_ entry: MoneyEntry) {
        excludedCount += 1

        if let id = entry.id {
            excludedIDs.append(id)
        }

        if let code = entry.currencyCode {
            excludedCurrencies.insert(code.uppercased())
        }
    }

    mutating func merge(_ other: ConversionReport) {
        convertedCount += other.convertedCount
        excludedCount += other.excludedCount
        excludedIDs += other.excludedIDs
        excludedCurrencies.formUnion(other.excludedCurrencies)
    }
}

struct MoneyTotal: Equatable {
    var value = 0.0
    var report = ConversionReport()

    /// What takes this balance to `target`. Nil while an amount in it has no exchange rate: it's left out of the
    /// balance, so the difference would be wrong once the rate is in.
    func adjustment(to target: Double) -> Double? {
        report.isComplete ? target - value : nil
    }
}

// Converts to the viewer's main currency when amounts are read. Nothing converted is ever stored, and an
// amount without a known rate is excluded and counted rather than treated as 1:1.
struct CurrencyConverter {
    static let pivotCurrency = "USD"
    static let appGroup = "group.com.rafaelsoh.dime"

    /// The currency amounts are converted into: the main currency, or an account's for `converting(into:)`.
    let mainCurrency: String
    /// What an amount without a currency is in: always the user's main currency, also when converting into an
    /// account's currency.
    let unlabelledCurrency: String
    let rates: ExchangeRateProviding?

    init(mainCurrency: String, rates: ExchangeRateProviding? = nil) {
        self.mainCurrency = mainCurrency.uppercased()
        self.unlabelledCurrency = self.mainCurrency
        self.rates = rates
    }

    private init(target: String, unlabelledCurrency: String, rates: ExchangeRateProviding?) {
        self.mainCurrency = target.uppercased()
        self.unlabelledCurrency = unlabelledCurrency
        self.rates = rates
    }

    /// The same rates, converting into `currencyCode`, such as an account's, instead. Amounts without a currency
    /// are still read as the main currency.
    func converting(into currencyCode: String) -> CurrencyConverter {
        CurrencyConverter(target: currencyCode, unlabelledCurrency: unlabelledCurrency, rates: rates)
    }

    /// One instance for the app group. Making a new one for every read was part of what views did on each body.
    static let appGroupDefaults = UserDefaults(suiteName: appGroup)

    // Matches the default of every @AppStorage("currency").
    static func mainCurrency(in defaults: UserDefaults?) -> String {
        defaults?.string(forKey: "currency") ?? Locale.current.currencyCode ?? pivotCurrency
    }

    /// The main currency alone, without touching the exchange rate file. Choosing a new transaction's currency
    /// only needs this, and doing it through `current()` checked the rate file on every view body (DIME-IOS-14).
    static func currentMainCurrency() -> String {
        mainCurrency(in: appGroupDefaults)
    }

    static func current() -> CurrencyConverter {
        ExchangeRateStore.shared.reloadIfChanged()
        return CurrencyConverter(mainCurrency: currentMainCurrency(), rates: ExchangeRateStore.shared)
    }

    /// Whether an amount in `currencyCode` needs no converting. No currency is the main currency.
    func isMainCurrency(_ currencyCode: String?) -> Bool {
        (currencyCode?.uppercased() ?? unlabelledCurrency) == mainCurrency
    }

    /// Units of `target` one unit of `source` bought on `date`.
    func rate(from source: String, to target: String, on date: Date) -> Double? {
        let source = source.uppercased()
        let target = target.uppercased()

        if source == target {
            return 1
        }

        guard let sourcePerDollar = unitsPerDollar(source, on: date), let targetPerDollar = unitsPerDollar(target, on: date) else {
            return nil
        }

        return targetPerDollar / sourcePerDollar
    }

    private func unitsPerDollar(_ currencyCode: String, on date: Date) -> Double? {
        if currencyCode == Self.pivotCurrency {
            return 1
        }

        guard let value = rates?.unitsPerDollar(of: currencyCode, on: date), value.isFinite, value > 0 else {
            return nil
        }

        return value
    }

    func convert(_ amount: Double, from currencyCode: String?, on date: Date) -> Double? {
        guard !isMainCurrency(currencyCode) else {
            return amount
        }

        return rate(from: currencyCode ?? unlabelledCurrency, to: mainCurrency, on: date).map { amount * $0 }
    }

    /// What an amount held in an account in `accountCurrency` is worth now: the account's balance is in its own
    /// currency, and only the whole balance is worth what today's rate says. An account in the target currency adds
    /// exactly as `amount(of:report:)` does.
    ///
    /// The entry is first in the account's currency at the rate on its own date, which is when the money moved,
    /// then in the target currency at the latest rate. Either rate missing excludes it and the report counts it.
    func heldAmount(of entry: MoneyEntry, inAccountCurrency accountCurrency: String, now: Date = Date(), report: inout ConversionReport) -> Double {
        let accountCurrency = accountCurrency.uppercased()

        guard accountCurrency != mainCurrency else {
            return amount(of: entry, report: &report)
        }

        guard let inAccount = converting(into: accountCurrency).convert(entry.amount, from: entry.currencyCode, on: entry.date),
              let latestRate = self.rate(from: accountCurrency, to: mainCurrency, on: now)
        else {
            report.recordExcluded(entry)
            return 0
        }

        report.recordConverted()
        return inAccount * latestRate
    }

    /// An amount already in an account's currency, such as its starting balance, at the latest rate.
    func heldValue(_ amount: Double, inAccountCurrency accountCurrency: String, now: Date = Date(), report: inout ConversionReport) -> Double {
        heldAmount(of: MoneyEntry(id: nil, amount: amount, currencyCode: accountCurrency, date: now, income: true), inAccountCurrency: accountCurrency, now: now, report: &report)
    }

    /// The entry in the main currency, or 0 when it can't be converted. Either way the report counts it.
    func amount(of entry: MoneyEntry, report: inout ConversionReport) -> Double {
        if isMainCurrency(entry.currencyCode) {
            return entry.amount
        }

        guard let converted = convert(entry.amount, from: entry.currencyCode, on: entry.date) else {
            report.recordExcluded(entry)
            return 0
        }

        report.recordConverted()
        return converted
    }

    /// For splitting up a total whose own report counts the exclusions, such as a chart's bars or
    /// segments: an amount without a rate is 0 here.
    func amountInBreakdown(of entry: MoneyEntry) -> Double {
        var report = ConversionReport()
        return amount(of: entry, report: &report)
    }

    /// Adds in sequence order from zero, so amounts already in the main currency give the same Double as
    /// adding them up directly. `signed` subtracts expenses.
    func total<S: Sequence>(of entries: S, signed: Bool = false) -> MoneyTotal where S.Element == MoneyEntry {
        var total = MoneyTotal()

        for entry in entries {
            let value = amount(of: entry, report: &total.report)

            if signed && !entry.income {
                total.value -= value
            } else {
                total.value += value
            }
        }

        return total
    }
}
