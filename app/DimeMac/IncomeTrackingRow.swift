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

/// Whether income is tracked, for any view that hides it when it isn't: `@TracksIncome private var tracksIncome`. The
/// view updates when the setting changes.
@propertyWrapper struct TracksIncome: DynamicProperty {
    @AppStorage(IncomeTracking.key, store: dimeDefaults) private var stored = true

    var wrappedValue: Bool { stored }
    var projectedValue: Binding<Bool> { $stored }
}

struct IncomeTrackingRow: View {
    @TracksIncome private var tracksIncome

    var body: some View {
        SettingsRow(title: String(localized: "Track income"), detail: String(localized: "Turn off to see only spending. Income you’ve logged stays in the Log.")) {
            Toggle("Track income", isOn: $tracksIncome).labelsHidden()
                .accessibilityIdentifier("trackIncome")
        }
    }
}
