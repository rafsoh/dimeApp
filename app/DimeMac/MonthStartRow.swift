//
//  MonthStartRow.swift
//  DimeMac
//
//  Settings' start of month: the 1st to the 28th, which every month has, or the last day. It only moves where months
//  begin and end in the Log, Insights and Accounts, and the day a new budget suggests. Nothing logged changes, and
//  budgets that exist keep their own days.
//

import SwiftUI

struct MonthStartRow: View {
    @AppStorage("firstDayOfMonth", store: dimeDefaults) private var startDay = 1

    var body: some View {
        SettingsRow(title: String(localized: "Month starts on"), detail: String(localized: "The same on every device that syncs with iCloud.")) {
            MenuField(options: Self.options, selection: Binding(get: { Self.shown(startDay) }, set: { PeriodStarts.choose($0, for: .month) }))
                .fixedSize()
                .accessibilityIdentifier("monthStart")
        }
    }

    private static let options: [(Int, String)] = {
        let ordinal = NumberFormatter()
        ordinal.numberStyle = .ordinal
        return (1 ... 28).map { ($0, ordinal.string(from: $0 as NSNumber) ?? String($0)) }
            + [(lastDayOfMonthStartDay, String(localized: "Last day"))]
    }()

    /// Unset or out of range counts as the 1st, as everywhere else.
    private static func shown(_ day: Int) -> Int {
        day == lastDayOfMonthStartDay || (1 ... 28).contains(day) ? day : 1
    }
}
