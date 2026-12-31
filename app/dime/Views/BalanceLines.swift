//
//  BalanceLines.swift
//  dime
//

import SwiftUI

/// An account's balance as a line of text shows it: in the account's own currency, its symbol and sign lighter
/// than the number.
private struct BalanceAmount {
    let sign: String
    let number: String
    let layout: CurrencyLayout

    init(of choice: AccountChoice, in balances: AccountBalancesSummary, currencyCode: String, showCents: Bool) {
        let balance = balances.balance(of: choice).value
        // The net worth is in the main currency.
        let code = balances.currencies.foreignCurrency(of: choice.key) ?? currencyCode
        let digits = showCents ? CurrencyDigits.fractionDigits(for: code) : 0
        layout = CurrencyLayout.of(code)
        number = CachedFormatter.decimal(fractionDigits: digits).string(from: NSNumber(value: abs(balance))) ?? "\(abs(balance))"
        sign = balance <= -0.005 ? "-" : ""
    }

    var spoken: String {
        layout.string(number, sign: sign)
    }

    var text: Text {
        Text(verbatim: sign + layout.prefix).foregroundColor(Color.SubtitleText)
            + Text(verbatim: number).foregroundColor(Color.PrimaryText)
            + Text(verbatim: layout.suffix).foregroundColor(Color.SubtitleText)
    }
}

/// The accounts under the Log's net worth, a line of text for each. Tapping one shows its logs, and holding any of
/// them picks which show.
struct BalanceLines: View {
    let choices: [AccountChoice]
    let balances: AccountBalancesSummary
    let currencyCode: String
    let showCents: Bool
    /// Opens `ShownBalancesSheet`.
    let chooseShown: () -> Void

    @AppStorage(HiddenBalances.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var stored = ""
    @Environment(\.filterLogToAccount) private var filterLogToAccount
    @ScaledMetric(relativeTo: .title3) private var lineHeight: CGFloat = 40
    @State private var pressed: String?

    var body: some View {
        let hidden = HiddenBalances(stored: stored)
        let hiddenCount = hidden.count(of: choices)

        VStack(spacing: 0) {
            ForEach(hidden.shown(of: choices)) { choice in
                line(for: choice)
            }

            // Says why the lines don't add up to the net worth, and is the way back once every account is hidden.
            if hiddenCount > 0 {
                Button(action: chooseShown) {
                    Text("\(hiddenCount) hidden")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .frame(maxWidth: .infinity, minHeight: lineHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BouncyButton(duration: 0.15, scale: 0.98))
            }
        }
        // In line with the Log's rows, which sit 10 further in than the header.
        .padding(.horizontal, 10)
    }

    /// Not a button, which would also act when a hold ends.
    private func line(for choice: AccountChoice) -> some View {
        let amount = BalanceAmount(of: choice, in: balances, currencyCode: currencyCode, showCents: showCents)

        return HStack(spacing: 14) {
            Text(verbatim: choice.name)
                .foregroundColor(Color.SubtitleText)

            Spacer(minLength: 0)

            amount.text
                .layoutPriority(1)
        }
        .font(.app(.title3, weight: .medium))
        .lineLimit(1)
        .frame(minHeight: lineHeight)
        .contentShape(Rectangle())
        .scaleEffect(pressed == choice.key ? 0.98 : 1)
        .animation(.easeOut(duration: 0.15), value: pressed)
        .onTapGesture {
            filterLogToAccount?(choice)
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            chooseShown()
        } onPressingChanged: { isPressing in
            pressed = isPressing ? choice.key : nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(choice.name), \(amount.spoken)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            filterLogToAccount?(choice)
        }
        .accessibilityAction(named: Text("Accounts"), chooseShown)
    }
}

/// Picks which accounts show under the Log's net worth, in rows like the account picker's. Each tap applies at
/// once, to the lines behind it too.
struct ShownBalancesSheet: View {
    let choices: [AccountChoice]
    let balances: AccountBalancesSummary
    let currencyCode: String
    let showCents: Bool

    @Environment(\.dismiss) private var dismiss
    @AppStorage(HiddenBalances.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var stored = ""

    private var everyday: [AccountChoice] {
        choices.filter { ($0.account?.accountKind ?? .everyday) == .everyday }
    }

    private var goals: [AccountChoice] {
        choices.filter { $0.account?.isGoal == true }
    }

    private var debts: [AccountChoice] {
        choices.filter { $0.account?.isDebt == true }
    }

    private var hidden: HiddenBalances {
        HiddenBalances(stored: stored)
    }

    private var showsAll: Bool {
        hidden.count(of: choices) == 0
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents(detents)
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }

    @available(iOS 16.0, *)
    private var detents: Set<PresentationDetent> {
        // A heading is about as tall as a row.
        let rows = choices.count + (goals.isEmpty ? 0 : 1) + (debts.isEmpty ? 0 : 1)
        // Header, rows and margins, as in the account picker.
        let height = 84 + CGFloat(rows) * 60 + 28
        return height <= UIScreen.main.bounds.height * 0.7 ? [.height(height), .large] : SheetDetents.halfThenFull
    }

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 8) {
                rows(everyday)

                if !goals.isEmpty {
                    sectionTitle("Goals")
                    rows(goals)
                }

                if !debts.isEmpty {
                    sectionTitle("Debts")
                    rows(debts)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .tabHeader {
            HStack {
                // Picks apply as they're made, so closing is all there is to do.
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                GlassIconButton(systemName: allSymbol, accessibilityLabel: allLabel, action: toggleAll)
                    .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: "Balances")
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleAll) {
                    Label(allLabel, systemImage: allSymbol)
                }
            }
        }
    }

    // MARK: Every account at once

    /// What it does: hides every account, or shows them all once any is hidden.
    private var allSymbol: String {
        showsAll ? "eye.slash" : "eye"
    }

    private var allLabel: LocalizedStringKey {
        showsAll ? "Deselect All" : "Select All"
    }

    private func toggleAll() {
        let hides = showsAll
        change { hidden in
            for choice in choices {
                hidden.set(choice, hidden: hides)
            }
        }
    }

    private func change(_ edit: (inout HiddenBalances) -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        var edited = hidden
        edit(&edited)
        withAnimation(.easeOut(duration: 0.2)) { stored = edited.stored }
    }

    // MARK: Rows

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.app(.subheadline, weight: .semibold))
            .foregroundColor(Color.SubtitleText)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ choices: [AccountChoice]) -> some View {
        ForEach(choices) { choice in
            row(for: choice)
        }
    }

    private func row(for choice: AccountChoice) -> some View {
        let isShown = !hidden.contains(choice)
        let amount = BalanceAmount(of: choice, in: balances, currencyCode: currencyCode, showCents: showCents)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return Button {
            change { $0.set(choice, hidden: isShown) }
        } label: {
            HStack(spacing: 12) {
                AccountIconView(symbol: choice.symbol)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .frame(width: 24)

                Text(verbatim: choice.name)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(verbatim: amount.spoken)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)

                Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                    .font(.app(.title3))
                    .foregroundColor(isShown ? Color.PrimaryText : Color.SubtitleText)
            }
            .opacity(isShown ? 1 : 0.45)
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .glassBackground(in: shape, tint: Color.glassTint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: choice.name))
        .accessibilityValue(Text(verbatim: amount.spoken))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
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
