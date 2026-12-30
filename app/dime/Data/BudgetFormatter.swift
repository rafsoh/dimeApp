//
//  BudgetFormatter.swift
//  dime
//
//  Amounts as budgets, goals and their reminders write them.
//

import CoreData
import Foundation

/// Amounts under 100 keep their cents (when the user shows cents); budgets and rates drop a trailing ".00".
struct BudgetFormatter {
    let layout: CurrencyLayout
    let showCents: Bool

    static var current: BudgetFormatter {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let code = defaults?.string(forKey: "currency") ?? Locale.current.currencyCode ?? "USD"
        let showCents = defaults?.object(forKey: "showCents") as? Bool ?? true
        return BudgetFormatter(layout: CurrencyLayout.of(code), showCents: showCents)
    }

    /// The same, in an account's currency: a goal's or debt's amounts are all in it.
    func inCurrency(of account: Account) -> BudgetFormatter {
        inCurrency(account.currency(mainCurrency: CurrencyConverter.currentMainCurrency()))
    }

    func inCurrency(_ currencyCode: String) -> BudgetFormatter {
        BudgetFormatter(layout: CurrencyLayout.of(currencyCode), showCents: showCents)
    }

    func number(_ value: Double, trimWhole: Bool = false) -> String {
        let value = abs(value)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let cents = showCents && value < 100 && !(trimWhole && value == value.rounded())
        formatter.minimumFractionDigits = cents ? 2 : 0
        formatter.maximumFractionDigits = cents ? 2 : 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    func money(_ value: Double, trimWhole: Bool = false) -> String {
        layout.string(number(value, trimWhole: trimWhole))
    }

    func whole(_ value: Double) -> String {
        money(value, trimWhole: true)
    }

    /// Estimates read as whole amounts once they're above 10.
    func approx(_ value: Double) -> String {
        abs(value) < 10 ? money(value) : whole(abs(value).rounded())
    }
}
