//
//  IncomeTrackingRow.swift
//  DimeMac
//
//  Settings' income tracking, the iPhone's own setting. Off, Dime is about spending alone: income leaves the totals,
//  Insights, New Transaction, Quick Add and Categories. Income already logged stays in the Log and in every balance.
//

import SwiftUI

enum IncomeTracking {
    /// The iPhone's key. Kept on each device, as there.
    static let key = "incomeTracking"
}

struct IncomeTrackingRow: View {
    @AppStorage(IncomeTracking.key, store: dimeDefaults) private var tracksIncome = true

    var body: some View {
        SettingsRow(title: String(localized: "Track income"), detail: String(localized: "Turn off to see only spending. Income you’ve logged stays in the Log.")) {
            Toggle("Track income", isOn: $tracksIncome).labelsHidden()
                .accessibilityIdentifier("trackIncome")
        }
    }
}
