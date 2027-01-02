//
//  BalanceAdjustmentView.swift
//  dime
//
//  Brings an account's balance in line with the real one: type the balance the bank or wallet shows, and the
//  difference is logged as a balance adjustment (see `BalanceAdjustmentPredicate`). Editing one changes the
//  difference itself, since later transactions may have moved the balance since.
//

import SwiftUI

/// Opens the sheet a transaction is edited in: the balance adjustment sheet for an adjustment, the entry sheet otherwise.
struct EntryEditor: View {
    let transaction: Transaction
    /// Opened from Upcoming, for the next payment of one that repeats.
    var editsUpcoming = false

    var body: some View {
        if transaction.isBalanceAdjustment {
            BalanceAdjustmentView(editing: transaction)
        } else {
            TransactionView(toEdit: transaction, editsUpcoming: editsUpcoming)
        }
    }
}

extension View {
    /// The sheet that adjusts `account`'s balance, shown while there is one. `name` is what Sentry calls it.
    func balanceAdjustmentSheet(_ name: StaticString, account: Binding<AccountChoice?>) -> some View {
        diagnosedSheet(name, item: account) { choice in
            BalanceAdjustmentView(account: choice)
        }
    }
}

struct BalanceAdjustmentView: View {
    /// The icon for balance adjustments, in the log and on buttons that open this sheet.
    static let symbol = "plus.forwardslash.minus"

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var numberEntryType: Int = 1
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""

    /// Nil for a new adjustment.
    private let edited: Transaction?
    private let account: AccountChoice
    /// The account's own currency, which an adjustment is always in. An edited one keeps its own.
    private let currencyCode: String

    /// What's typed, without its sign: the balance for a new adjustment, the difference when editing one.
    @State private var price: Double = 0
    @State private var isNegative = false
    /// Whether anything has been typed yet. A new adjustment starts empty rather than at zero, which is a balance too.
    @State private var hasEntry: Bool
    @State private var isEditingDecimal = false
    @State private var decimalValuesAssigned: AssignedDecimal = .none
    @State private var date: Date
    @State private var showingDatePicker = false
    @State private var usesVerticalBar = VerticalBar.isActiveInKeyWindow
    @State private var isDismissDragging = false

    /// The account's balance today, in its currency. Nil until it's worked out.
    @State private var currentBalance: MoneyTotal?

    @State private var deleteMode = false
    @State private var deleteConfirmed = false

    init(account: AccountChoice) {
        edited = nil
        self.account = account
        currencyCode = account.currency(mainCurrency: CurrencyConverter.currentMainCurrency())
        _hasEntry = State(initialValue: false)
        _date = State(initialValue: .now)
    }

    init(editing adjustment: Transaction) {
        edited = adjustment
        account = adjustment.accountChoice
        currencyCode = (adjustment.currencyCode ?? CurrencyConverter.currentMainCurrency()).uppercased()
        _hasEntry = State(initialValue: true)
        _price = State(initialValue: adjustment.amount)
        _isNegative = State(initialValue: !adjustment.income)
        _date = State(initialValue: adjustment.wrappedDate)
    }

    private var isEditing: Bool {
        edited != nil
    }

    private var fractionDigits: Int {
        CurrencyDigits.fractionDigits(for: currencyCode)
    }

    private var signedEntry: Double {
        isNegative ? -price : price
    }

    /// What gets logged: the typed balance less today's, or the typed difference when editing. Rounded to the
    /// currency's digits so binary leftovers never log a sliver. Nil until there's something to compare.
    private var difference: Double? {
        guard hasEntry else { return nil }

        let raw: Double
        if isEditing {
            raw = signedEntry
        } else {
            guard let adjustment = currentBalance?.adjustment(to: signedEntry) else { return nil }
            raw = adjustment
        }

        let scale = pow(10, Double(fractionDigits))
        let rounded = (raw * scale).rounded() / scale
        return abs(rounded) < 0.5 / scale ? 0 : rounded
    }

    /// An amount in today's balance has no exchange rate, so there's no telling what to log.
    private var lacksRate: Bool {
        !isEditing && currentBalance?.report.isComplete == false
    }

    private func money(_ value: Double) -> String {
        MoneyFormatter.string(value, currencyCode: currencyCode)
    }

    private func signed(_ value: Double) -> String {
        (value < 0 ? "−" : "+") + money(abs(value))
    }

    /// Edits redraw the account's name when Main is renamed.
    private var accountName: String {
        _ = mainAccountName
        return account.name
    }

    private var showsCurrencyCode: Bool {
        currencyCode != CurrencyConverter.currentMainCurrency().uppercased()
    }

    var body: some View {
        EntrySheetLayout(
            usesVerticalBar: $usesVerticalBar,
            isLocked: hasUnsavedInput,
            isDismissDragging: $isDismissDragging
        ) {
            header
        } display: {
            VStack(spacing: 8) {
                NumberPadTextView(
                    price: entry,
                    isEditingDecimal: $isEditingDecimal,
                    decimalValuesAssigned: $decimalValuesAssigned,
                    fractionDigits: fractionDigits,
                    currencyCode: currencyCode,
                    isNegative: isNegative
                )
                .opacity(hasEntry ? 1 : 0.4)

                // Where New Transaction has its note.
                prompt
            }
        } footer: {
            EntryDateToken(date: date) {
                showingDatePicker = true
            }
            .disabled(isDismissDragging)
            .padding(.bottom, 4)
        } pad: { floats in
            NumberPad(
                price: entry,
                category: .constant(nil),
                isEditingDecimal: $isEditingDecimal,
                decimalValuesAssigned: $decimalValuesAssigned,
                fillsSheet: floats,
                fractionDigits: fractionDigits,
                submit: submit
            )
            .disabled(isDismissDragging)
        } sideBarItems: {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Label("Close", systemImage: "xmark")
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: toggleSign) {
                    Label("Negative Amount", systemImage: "plus.slash.minus")
                }
                .tint(isNegative ? Color.AlertRed : Color.PrimaryText)
                .accessibilityAddTraits(isNegative ? .isSelected : [])

                if isEditing {
                    Button(role: .destructive) {
                        deleteMode = true
                    } label: {
                        Label("Delete", systemImage: "trash.fill")
                    }
                    .tint(Color.AlertRed)
                }
            }
        }
        .task { await loadBalance() }
        .onReceive(NotificationCenter.default.publisher(for: ExchangeRateStore.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            // The missing rate may be in now.
            if lacksRate { Task { await loadBalance() } }
        }
        .onAppear {
            #if DEBUG
            // `-adjustBalanceEntry <amount>` types a balance, and `-adjustBalanceNegative` makes it negative, for screenshots.
            let arguments = ProcessInfo.processInfo.arguments
            if !isEditing, let index = arguments.firstIndex(of: "-adjustBalanceEntry"), index + 1 < arguments.count, let typed = Double(arguments[index + 1]) {
                price = typed
                hasEntry = true
                isNegative = arguments.contains("-adjustBalanceNegative")
            }
            #endif

            if price.truncatingRemainder(dividingBy: 1) > 0, numberEntryType == 2, fractionDigits > 0 {
                isEditingDecimal = true
                decimalValuesAssigned = AssignedDecimal(count: fractionDigits)
            }
        }
        .diagnosedSheet("balanceAdjustmentDate", isPresented: $showingDatePicker) {
            DateTimePickerSheet(date: $date, range: dateRange)
        }
        .confirmationSheet(
            isPresented: $deleteMode,
            title: "Delete Adjustment?",
            message: "The balance goes back to what it was without it. This action cannot be undone.",
            onDismiss: {
                if deleteConfirmed {
                    dismiss()
                }
            }
        ) {
            deleteConfirmed = true
        }
        .onDisappear {
            guard deleteConfirmed, let edited, !edited.isGone else { return }
            deleteConfirmed = false

            withAnimation {
                dataController.deleteTransaction(edited)
            }
        }
    }

    /// The pad types into `price`. Any key counts as an entry, even 0, so a balance of zero can be typed.
    private var entry: Binding<Double> {
        Binding {
            price
        } set: { value in
            price = value
            hasEntry = true
        }
    }

    private var hasUnsavedInput: Bool {
        guard let edited else {
            return hasEntry
        }
        guard !edited.isGone else { return false }
        return signedEntry != edited.signedAdjustment || date != edited.wrappedDate
    }

    /// Up to now: a balance is reconciled as it is today or was before, never ahead of time.
    private var dateRange: ClosedRange<Date> {
        let now = Date.now
        let earliest = Calendar.current.date(byAdding: .year, value: -5, to: min(date, now)) ?? min(date, now)
        return earliest ... max(now, earliest)
    }

    private func loadBalance() async {
        let balances = await dataController.loadAccountBalances()
        currentBalance = balances[account.key] ?? MoneyTotal()
    }

    private func toggleSign() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isNegative.toggle()
    }

    // MARK: - Header

    /// Laid out like New Transaction's: close on the left, the sign on the right, and delete under it when editing.
    /// The middle names the account and its balance today.
    private var header: some View {
        HStack(spacing: 10) {
            if !usesVerticalBar {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }

                Spacer()

                if isEditing && KeyboardHeightCache.sheetsFloat {
                    deleteButton
                }

                GlassIconButton(
                    systemName: "plus.slash.minus",
                    accessibilityLabel: "Negative Amount",
                    foreground: isNegative ? Color.LightIcon : Color.PrimaryText,
                    tint: isNegative ? Color.DarkBackground : Color.glassTint,
                    fallback: isNegative ? Color.DarkBackground : Color.SecondaryBackground,
                    action: toggleSign
                )
                .accessibilityAddTraits(isNegative ? .isSelected : [])
            }
        }
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .overlay {
            accountTitle
                // Clear of the buttons on either side.
                .padding(.horizontal, usesVerticalBar ? 0 : (isEditing && KeyboardHeightCache.sheetsFloat ? 2 : 1) * (44 + 10))
        }
        .overlay(alignment: .topTrailing) {
            if isEditing && !usesVerticalBar && !KeyboardHeightCache.sheetsFloat {
                deleteButton
                    .offset(y: 44 + 10)
            }
        }
    }

    /// Under the header, or in it on a floating sheet, which is shorter: there it would cover the amount's delete key.
    private var deleteButton: some View {
        GlassIconButton(
            systemName: "trash.fill",
            accessibilityLabel: "Delete",
            foreground: Color.AlertRed,
            tint: Color.AlertRed.opacity(0.2),
            fallback: Color.AlertRed.opacity(0.23)
        ) {
            deleteMode = true
        }
    }

    private var accountTitle: some View {
        VStack(spacing: 1) {
            Text(verbatim: accountName)
                .font(.app(.body, weight: .semibold))
                .foregroundColor(Color.PrimaryText)

            Group {
                if let currentBalance {
                    Text("Current balance: \(balanceText(currentBalance.value))")
                } else {
                    Text(verbatim: " ")
                }
            }
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(Color.SubtitleText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func balanceText(_ value: Double) -> String {
        let amount = value <= -0.5 / pow(10, Double(fractionDigits)) ? "−" + money(abs(value)) : money(abs(value))
        return showsCurrencyCode ? "\(amount) \(currencyCode)" : amount
    }

    /// In the note's place: what to type, then the difference it logs.
    private var prompt: some View {
        Group {
            if let difference {
                if difference == 0 {
                    Text(isEditing ? LocalizedStringKey("Missing Amount") : LocalizedStringKey("No change, balance already matches"))
                        .foregroundColor(Color.SubtitleText)
                } else {
                    Text("Adjustment: \(signed(difference))")
                        .foregroundColor(Color.PrimaryText)
                }
            } else if hasEntry, lacksRate {
                Text("No exchange rate yet")
                    .foregroundColor(Color.SubtitleText)
            } else {
                Text("Type the balance you see in your bank or wallet")
                    .foregroundColor(Color.SubtitleText.opacity(0.6))
            }
        }
        .font(.app(.body, weight: .medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .multilineTextAlignment(.center)
        // Full size like the note it stands in for, on two lines where one is too narrow, as on the SE.
        .lineLimit(2)
        .minimumScaleFactor(0.85)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .frame(minHeight: 44)
        .animation(.easeInOut(duration: 0.15), value: difference)
    }

    // MARK: - Saving

    private func submit() {
        let generator = UINotificationFeedbackGenerator()

        guard let difference else {
            if hasEntry {
                // Otherwise today's balance is still being worked out.
                if lacksRate {
                    dataController.refreshExchangeRates(force: true)
                    Toasts.shared.showProblem(String(localized: "No exchange rate yet"), systemImage: "arrow.triangle.2.circlepath")
                    generator.notificationOccurred(.error)
                }
                return
            }
            Toasts.shared.showProblem("Missing Amount", systemImage: "centsign.circle")
            generator.notificationOccurred(.error)
            return
        }

        guard difference != 0 else {
            Toasts.shared.showProblem(isEditing ? "Missing Amount" : "Balance Already Matches", systemImage: isEditing ? "centsign.circle" : "checkmark.circle")
            generator.notificationOccurred(.error)
            return
        }

        if let edited, edited.isGone {
            Toasts.shared.showProblem("Expense Was Deleted", systemImage: "trash")
            generator.notificationOccurred(.error)
            return
        }

        if account.account?.isGone == true {
            Toasts.shared.showProblem("Account Was Deleted", systemImage: AccountSymbol.outline)
            generator.notificationOccurred(.error)
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let edited = self.edited
        let account = self.account
        let currencyCode = self.currencyCode
        let date = min(self.date, .now)
        // There's no note to type: a new adjustment is titled "Balance adjustment", and an edit keeps the note it had.
        let note = edited?.wrappedNote ?? ""

        // Like other edits, the change waits for the sheet to start closing so the list animates it.
        DispatchQueue.main.asyncAfter(deadline: .now() + (edited == nil ? 0 : 0.3)) {
            guard edited?.isGone != true else { return }

            withAnimation(.easeInOut(duration: 0.5)) {
                _ = dataController.saveBalanceAdjustment(editing: edited, in: account, difference: difference, currencyCode: currencyCode, date: date, note: note)
            }
        }

        dismiss()
    }
}
