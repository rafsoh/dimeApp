//
//  BalanceLines.swift
//  dime
//

import SwiftUI

/// The accounts someone hid from the Log's balances, by `AccountChoice.key`. Only their lines go: they keep their
/// logs, and still count in the net worth.
struct HiddenBalances: Equatable {
    static let storageKey = "hiddenBalanceAccounts"

    private var keys: Set<String>

    init(stored: String) {
        keys = Set(stored.split(separator: ",").map(String.init))
    }

    /// How they're saved.
    var stored: String {
        keys.sorted().joined(separator: ",")
    }

    func contains(_ choice: AccountChoice) -> Bool {
        keys.contains(choice.key)
    }

    mutating func set(_ choice: AccountChoice, hidden: Bool) {
        if hidden {
            keys.insert(choice.key)
        } else {
            keys.remove(choice.key)
        }
    }

    func shown(of choices: [AccountChoice]) -> [AccountChoice] {
        choices.filter { !contains($0) }
    }

    /// How many of `choices` are hidden. An account that was hidden and then deleted isn't counted.
    func count(of choices: [AccountChoice]) -> Int {
        choices.filter(contains).count
    }
}

/// A menu's list of every account, with a checkmark on those whose balance shows.
struct ShownBalancesMenu: View {
    let choices: [AccountChoice]

    @AppStorage(HiddenBalances.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var stored = ""

    var body: some View {
        ForEach(choices) { choice in
            let toggle = Toggle(isOn: isShown(choice)) {
                Text(verbatim: choice.name)
            }

            // Stays open, so several can be hidden in one go.
            if #available(iOS 16.4, *) {
                toggle.menuActionDismissBehavior(.disabled)
            } else {
                toggle
            }
        }
    }

    private func isShown(_ choice: AccountChoice) -> Binding<Bool> {
        Binding(
            get: { !HiddenBalances(stored: stored).contains(choice) },
            set: { shown in
                var hidden = HiddenBalances(stored: stored)
                hidden.set(choice, hidden: !shown)
                withAnimation(.easeOut(duration: 0.2)) { stored = hidden.stored }
            }
        )
    }
}

/// The accounts under the Log's net worth, a line of text for each. Tapping one shows its logs, and holding them
/// picks which accounts show.
struct BalanceLines: View {
    let choices: [AccountChoice]
    let balances: AccountBalancesSummary
    let currencyCode: String
    let showCents: Bool

    @AppStorage(HiddenBalances.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var stored = ""
    @Environment(\.filterLogToAccount) private var filterLogToAccount
    @ScaledMetric(relativeTo: .title3) private var lineHeight: CGFloat = 40

    /// Room around the lines when they lift off the Log under the menu.
    private let previewInset: CGFloat = 14

    var body: some View {
        let hidden = HiddenBalances(stored: stored)
        let hiddenCount = hidden.count(of: choices)

        VStack(spacing: 0) {
            ForEach(hidden.shown(of: choices)) { choice in
                Button {
                    filterLogToAccount?(choice)
                } label: {
                    line(for: choice)
                }
                .buttonStyle(BouncyButton(duration: 0.15, scale: 0.98))
            }

            // Says why the lines don't add up to the net worth, and is the way back once every account is hidden.
            if hiddenCount > 0 {
                Menu {
                    ShownBalancesMenu(choices: choices)
                } label: {
                    Text("\(hiddenCount) hidden")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .frame(maxWidth: .infinity, minHeight: lineHeight)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, previewInset)
        .background(Color.PrimaryBackground)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            ShownBalancesMenu(choices: choices)
        }
        .padding(.horizontal, -previewInset)
    }

    private func line(for choice: AccountChoice) -> some View {
        let balance = balances.balance(of: choice).value
        // In the account's own currency; the net worth above is in the main currency.
        let code = balances.currencies.foreignCurrency(of: choice.key) ?? currencyCode
        let layout = CurrencyLayout.of(code)
        let digits = showCents ? CurrencyDigits.fractionDigits(for: code) : 0
        let number = CachedFormatter.decimal(fractionDigits: digits).string(from: NSNumber(value: abs(balance))) ?? "\(abs(balance))"
        let sign = balance <= -0.005 ? "-" : ""

        return HStack(spacing: 14) {
            Text(verbatim: choice.name)
                .foregroundColor(Color.SubtitleText)

            Spacer(minLength: 0)

            (Text(verbatim: sign + layout.prefix).foregroundColor(Color.SubtitleText)
                + Text(verbatim: number).foregroundColor(Color.PrimaryText)
                + Text(verbatim: layout.suffix).foregroundColor(Color.SubtitleText))
                .layoutPriority(1)
        }
        .font(.app(.title3, weight: .medium))
        .lineLimit(1)
        .frame(minHeight: lineHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(choice.name), \(layout.string(number, sign: sign))"))
    }
}

/// One account's balance over its logs, after tapping its line. Its name goes back to all of them.
struct AccountBalanceTitle: View {
    let account: AccountChoice
    /// Bumped by the log on every change to the view context.
    let dataVersion: Int
    /// For what that doesn't cover: new exchange rates, a new day.
    let refreshCount: Int

    @ObservedObject private var dataController = DataController.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clearLogFilters) private var clearLogFilters

    private struct Key: Equatable {
        let account: String
        let dataVersion: Int
        let refreshCount: Int
        let currency: String
    }

    @State private var balance = MoneyTotal()
    @State private var loadedKey: Key?
    @State private var adjusting: AccountChoice?

    private var key: Key {
        Key(account: account.key, dataVersion: dataVersion, refreshCount: refreshCount, currency: mainCurrency)
    }

    private var mainCurrency: String {
        dataController.currencyConverter.mainCurrency
    }

    var body: some View {
        let amount = abs(balance.value)

        VStack(spacing: 4) {
            Button {
                clearLogFilters?()
            } label: {
                HStack(spacing: 7) {
                    Text(verbatim: account.name)
                        .font(.app(.title3, weight: .medium))
                        .lineLimit(1)

                    Image(systemName: "xmark")
                        .font(.app(.footnote, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundColor(Color.SubtitleText)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(BouncyButton(duration: 0.15, scale: 0.97))
            .accessibilityHint(Text("Clear Filters"))

            EmptyView()
                .modifier(NumberView(number: amount, dynamicTypeSize: dynamicTypeSize, netTotal: true, positive: balance.value > -0.005, hasCents: Int((amount * 100).rounded()) % 100 != 0, showsPlusSign: false, currencyCode: account.currency(mainCurrency: mainCurrency)))
                // Hidden rather than showing zero, or another account's, until it's worked out.
                .opacity(loadedKey?.account == account.key ? 1 : 0)

            ConversionNote(report: balance.report)

            if account.adjustsBalance {
                Button {
                    adjusting = account
                } label: {
                    Text("Adjust Balance")
                        .font(.app(.callout, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BouncyButton(duration: 0.15, scale: 0.97))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        // Where the net worth's own title sits.
        .padding(.top, LogInsightsView.titleInset)
        .padding(.bottom, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .diagnosedSheet("accountBalanceAdjust", item: $adjusting) { choice in
            BalanceAdjustmentView(account: choice)
        }
        .task(id: key) {
            let key = key
            // An import changes the store many times a second; let a burst be read once.
            if loadedKey?.account == key.account { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }

            let loaded = await dataController.loadAccountBalances()[key.account] ?? MoneyTotal()
            guard !Task.isCancelled else { return }

            balance = loaded
            loadedKey = key
        }
    }
}
