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

    var body: some View {
        if transaction.isBalanceAdjustment {
            BalanceAdjustmentView(editing: transaction)
        } else {
            TransactionView(toEdit: transaction)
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
    @State private var note: String
    @State private var noteFocused = false
    @State private var showingDatePicker = false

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
        _note = State(initialValue: "")
    }

    init(editing adjustment: Transaction) {
        edited = adjustment
        account = adjustment.accountChoice
        currencyCode = (adjustment.currencyCode ?? CurrencyConverter.currentMainCurrency()).uppercased()
        _hasEntry = State(initialValue: true)
        _price = State(initialValue: adjustment.amount)
        _isNegative = State(initialValue: !adjustment.income)
        _date = State(initialValue: adjustment.wrappedDate)
        _note = State(initialValue: adjustment.wrappedNote)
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
            guard let currentBalance else { return nil }
            raw = signedEntry - currentBalance.value
        }

        let scale = pow(10, Double(fractionDigits))
        let rounded = (raw * scale).rounded() / scale
        return abs(rounded) < 0.5 / scale ? 0 : rounded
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
        VStack(spacing: 8) {
            header
                .padding(.top, 3)

            accountLine

            VStack(spacing: 8) {
                Spacer(minLength: 0)

                NumberPadTextView(
                    price: entry,
                    isEditingDecimal: $isEditingDecimal,
                    decimalValuesAssigned: $decimalValuesAssigned,
                    fractionDigits: fractionDigits,
                    currencyCode: currencyCode,
                    isNegative: isNegative
                )
                .opacity(hasEntry ? 1 : 0.4)
                .padding(.horizontal, 52)
                .overlay(alignment: .leading) {
                    signToggle
                }

                preview

                NoteView(note: $note, focused: $noteFocused)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            dateToken
                .padding(.bottom, 4)

            NumberPad(
                price: entry,
                category: .constant(nil),
                isEditingDecimal: $isEditingDecimal,
                decimalValuesAssigned: $decimalValuesAssigned,
                fractionDigits: fractionDigits,
                submit: submit
            )
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.PrimaryBackground)
        .contentShape(Rectangle())
        .onTapGesture {
            if noteFocused {
                hideKeyboard()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .ignoresSafeArea(.keyboard, edges: .all)
        .modifier(TransactionSheetPresentation())
        .interactiveDismissDisabled(hasUnsavedInput)
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            // Conditions go inside the item: `if` in toolbar content needs iOS 16.
            ToolbarItem(placement: .topBarTrailing) {
                if isEditing {
                    Button(role: .destructive) {
                        deleteMode = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .task {
            guard !isEditing else { return }
            let balances = await dataController.loadAccountBalances()
            currentBalance = balances[account.key] ?? MoneyTotal()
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
            return hasEntry || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !edited.isGone else { return false }
        return signedEntry != edited.signedAdjustment || note != edited.wrappedNote || date != edited.wrappedDate
    }

    /// Up to now: a balance is reconciled as it is today or was before, never ahead of time.
    private var dateRange: ClosedRange<Date> {
        let now = Date.now
        let earliest = Calendar.current.date(byAdding: .year, value: -5, to: min(date, now)) ?? min(date, now)
        return earliest ... max(now, earliest)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                dismiss()
            }
            .hiddenInSideBar()

            Spacer()

            if isEditing {
                GlassIconButton(
                    systemName: "trash.fill",
                    accessibilityLabel: "Delete",
                    foreground: Color.AlertRed,
                    tint: Color.AlertRed.opacity(0.2),
                    fallback: Color.AlertRed.opacity(0.23)
                ) {
                    deleteMode = true
                }
                .hiddenInSideBar()
            }
        }
        .frame(height: 44)
        .overlay {
            CategoryEditorTitle(title: isEditing ? "Edit Adjustment" : "Adjust Balance")
        }
    }

    /// The account, its currency when it isn't the main one, and today's balance to compare with.
    private var accountLine: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                AccountIconView(symbol: account.symbol)
                    .font(.app(.subheadline, weight: .semibold))

                Text(verbatim: showsCurrencyCode ? "\(accountName) · \(currencyCode)" : accountName)
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(Color.PrimaryText)

            if !isEditing {
                Group {
                    if let currentBalance {
                        Text("Current balance: \(signedBalance(currentBalance.value))")
                    } else {
                        Text(verbatim: " ")
                    }
                }
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func signedBalance(_ value: Double) -> String {
        value <= -0.5 / pow(10, Double(fractionDigits)) ? "−" + money(abs(value)) : money(abs(value))
    }

    /// Flips the typed amount between above and below zero, for a card or an overdraft.
    private var signToggle: some View {
        GlassIconButton(
            systemName: "plus.slash.minus",
            accessibilityLabel: "Negative Amount",
            foreground: isNegative ? Color.LightIcon : Color.PrimaryText,
            tint: isNegative ? Color.DarkBackground : Color.glassTint,
            fallback: isNegative ? Color.DarkBackground : Color.SecondaryBackground
        ) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            isNegative.toggle()
        }
        .accessibilityAddTraits(isNegative ? .isSelected : [])
    }

    /// The difference this logs, and that it only moves the balance.
    private var preview: some View {
        VStack(spacing: 2) {
            if let difference {
                if difference == 0 {
                    Text(isEditing ? LocalizedStringKey("Missing Amount") : LocalizedStringKey("No change, balance already matches"))
                        .foregroundColor(Color.SubtitleText)
                } else {
                    Text("Adjustment: \(signed(difference))")
                        .foregroundColor(Color.PrimaryText)

                    Text("Only updates the balance, never spending, income or budgets")
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                }
            } else {
                Text("Type the balance you see in your bank or wallet")
                    .foregroundColor(Color.SubtitleText)
            }
        }
        .font(.app(.subheadline, weight: .semibold))
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .frame(minHeight: 40)
        .animation(.easeInOut(duration: 0.15), value: difference)
    }

    private var dateToken: some View {
        Button {
            hideKeyboard()
            showingDatePicker = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.app(.subheadline, weight: .semibold))

                Text(dateText)
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(Color.SubtitleText)
            .padding(.vertical, 11)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Date") + Text(", ") + Text(dateText))
        .accessibilityAddTraits(.isButton)
    }

    private var dateText: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return String(format: NSLocalizedString("Today, %@", comment: ""), time)
        }
        return CachedFormatter.date(template: "EdMMM").string(from: date) + ", " + time
    }

    // MARK: - Saving

    private func submit() {
        let generator = UINotificationFeedbackGenerator()

        guard let difference else {
            if hasEntry {
                // Today's balance is still being worked out.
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
        let note = self.note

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
