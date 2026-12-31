//
//  InsightsStyle.swift
//  dime
//

import Foundation
import SwiftUI

struct InsightsFormatter {
    let layout: CurrencyLayout
    let showCents: Bool

    static var current: InsightsFormatter {
        let formatter = BudgetFormatter.current
        return InsightsFormatter(layout: formatter.layout, showCents: formatter.showCents)
    }

    /// The same, in a goal's or debt's own currency, for what's about it alone: its target, what's in it.
    func inCurrency(of account: Account) -> InsightsFormatter {
        InsightsFormatter(layout: CurrencyLayout.of(account.currency(mainCurrency: CurrencyConverter.currentMainCurrency())), showCents: showCents)
    }

    func number(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let digits = showCents && amount < 10000 ? 2 : 0
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: amount)) ?? "0"
    }

    func string(_ amount: Double) -> String {
        layout.string(number(amount))
    }

    func rounded(_ amount: Double) -> String {
        layout.string(roundedNumber(amount))
    }

    /// The whole number, without the currency symbol.
    func roundedNumber(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: amount.rounded())) ?? "0"
    }

    /// Short enough for a chart label. Compact notation and the currency-symbol position follow the locale.
    func compact(_ amount: Double) -> String {
        let magnitude = abs(amount)
        // Compact notation has no "plain" case, so smaller amounts skip it.
        let number = magnitude >= 1000
            ? magnitude.formatted(.number.notation(.compactName).precision(.fractionLength(magnitude < 10_000 ? 1 : 0)))
            : magnitude.formatted(.number.precision(.fractionLength(0)))
        return layout.string(number, sign: amount < 0 ? "-" : "")
    }

    /// A bar's amount: no currency symbol and three digits at most, "456", "1.23K", "12.3K" (the locale's own
    /// compact form; English writes a capital K).
    func bar(_ amount: Double) -> String {
        let magnitude = abs(amount).rounded()
        let number = magnitude >= 1000
            ? magnitude.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
            : magnitude.formatted(.number.precision(.fractionLength(0)))
        return (amount < 0 ? "-" : "") + number
    }
}

extension CurrencyLayout {
    /// An amount as one Text, with the sign and symbol in a quieter colour than the number: "$12", "12 €".
    func text(_ number: String, sign: String = "", symbolColour: Color = Color.SubtitleText, numberColour: Color = Color.PrimaryText) -> Text {
        Text(verbatim: sign + prefix).foregroundColor(symbolColour)
            + Text(verbatim: number).foregroundColor(numberColour)
            + Text(verbatim: suffix).foregroundColor(symbolColour)
    }
}

struct InsightsCardTitle: View {
    let title: Text

    init(_ title: LocalizedStringKey) {
        self.title = Text(title)
    }

    init(verbatim title: String) {
        self.title = Text(title)
    }

    init(text title: Text) {
        self.title = title
    }

    var body: some View {
        title
            .font(.app(.subheadline, weight: .semibold))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

struct InsightsAmountText: View {
    let amount: Double
    var sign: String = ""
    let formatter: InsightsFormatter
    let font: Font
    var colour: Color = .PrimaryText

    var body: some View {
        formatter.layout.text(formatter.number(amount), sign: sign, numberColour: colour)
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(sign + formatter.string(amount))
    }
}
