//
//  ExchangeRatesSettings.swift
//  DimeMac
//
//  Settings' exchange rates: where they came from, when, and a button to fetch them again.
//

import SwiftUI

struct ExchangeRatesSettings: View {
    @EnvironmentObject private var data: DataController
    @State private var cache = ExchangeRateStore.shared.snapshot
    @State private var isRefreshing = false
    @State private var hasFailed = false

    private var source: String { cache.latestDay.flatMap { cache.days[$0]?.source.name } ?? String(localized: "None yet") }

    private var lastUpdated: String {
        cache.latestFetchedAt?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Never")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup(title: "Exchange Rates") {
                SettingsRow(title: "Source") { value(source) }
                SettingsRow(title: "Days Saved") { value(cache.days.count.formatted()) }
                SettingsRow(title: "Last Updated") {
                    HStack(spacing: 12) {
                        value(lastUpdated)
                        // The spinner goes over the title, so the button keeps its width.
                        Button(action: refresh) {
                            Text("Refresh Rates").opacity(isRefreshing ? 0 : 1)
                                .overlay { if isRefreshing { ProgressView().controlSize(.small) } }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(isRefreshing)
                        .accessibilityIdentifier("refreshRates")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if hasFailed {
                    Text("Some rates couldn't be downloaded. Dime will try again later, and amounts without a rate are left out of totals until then.")
                        .foregroundStyle(DM.over)
                }
                Text("Rates come from fawazahmed0/exchange-api, and from Frankfurter (European Central Bank) for dates before March 2024. Each transaction is converted at the rate on its own date. Rates are kept on this device only and are never added to your data or iCloud.")
                    .foregroundStyle(DM.secondary)
            }
            .dmText(.detail)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DM.panelInset)
        }
        .onReceive(NotificationCenter.default.publisher(for: ExchangeRateStore.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            cache = ExchangeRateStore.shared.snapshot
        }
    }

    private func value(_ text: String) -> some View {
        Text(verbatim: text).dmText(.body).foregroundStyle(DM.secondary).monospacedDigit().lineLimit(1)
    }

    private func refresh() {
        isRefreshing = true
        let dates = data.foreignCurrencyDates()
        Task { @MainActor in
            // It can finish at once, which would only flash the spinner.
            async let minimum: Void? = try? Task.sleep(for: .seconds(1))
            let result = await ExchangeRateStore.shared.refresh(dates: dates, force: true)
            _ = await minimum
            hasFailed = result.failedRequests > 0
            cache = ExchangeRateStore.shared.snapshot
            isRefreshing = false
            data.objectWillChange.send()
            WidgetReloader.reloadAll()
        }
    }
}
