//
//  AccountsView.swift
//  dime
//
//  The accounts list in Settings and onboarding, the account name editor, and the account picker.
//

import CoreData
import SwiftUI
import UIKit

/// The symbol for accounts: a wallet, since accounts hold cash and savings as much as cards.
enum AccountSymbol {
    static var outline: String {
        if #available(iOS 17.0, *) {
            return "wallet.bifold"
        }
        return "banknote"
    }

    static var filled: String {
        if #available(iOS 17.0, *) {
            return "wallet.bifold.fill"
        }
        return "banknote.fill"
    }
}

// MARK: - Account icons

extension AccountIcons {
    /// Symbols newer than iOS 15, and what stands in for them there.
    private static let fallbacks = [
        "wallet.bifold": "wallet.pass",
        "giftcard": "gift",
        "chart.line.uptrend.xyaxis": "chart.bar"
    ]

    /// The symbol to draw: the saved one, or a stand-in where this iOS version lacks it, such as one picked
    /// on a newer device.
    static func displayable(_ symbol: String) -> String {
        if UIImage(systemName: symbol) != nil {
            return symbol
        }

        if let fallback = fallbacks[symbol], UIImage(systemName: fallback) != nil {
            return fallback
        }

        return "wallet.pass"
    }
}

/// An account's icon: a plain symbol in the colour of the text around it, never a coloured tile,
/// so an account can't be mistaken for a category.
struct AccountIconView: View {
    let symbol: String

    var body: some View {
        Image(systemName: AccountIcons.displayable(symbol))
            .accessibilityHidden(true)
    }
}

/// Every account icon, to pick one. The account editor shows it where the keyboard was, like the emoji
/// keyboard in the category editor.
struct AccountIconGrid: View {
    let selection: String
    let onPick: (String) -> Void

    var body: some View {
        PickerKeyGrid(items: AccountIcons.all) { symbol in
            let isSelected = symbol == selection

            Button {
                onPick(symbol)
            } label: {
                Image(systemName: AccountIcons.displayable(symbol))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(isSelected ? Color.DarkBackground : Color.PrimaryText.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(PickerKeyButtonStyle())
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
    }
}

/// Six keys to a row. Laid out eagerly rather than lazily: a lazy grid recycled its keys as the selection
/// changed, which showed as flicker.
struct PickerKeyGrid<Item: Hashable, Key: View>: View {
    let items: [Item]
    var columns = 6
    @ViewBuilder let key: (Item) -> Key

    private var rows: [[Item]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0 ..< min($0 + columns, items.count)]) }
    }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.self) { item in
                        key(item)
                            .frame(maxWidth: .infinity)
                    }
                    // A short last row keeps its keys under the ones above.
                    ForEach(row.count ..< columns, id: \.self) { _ in
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
    }
}

/// A grid of choices shown in place of the keyboard, the way the category editor's emoji tile brings up the
/// emoji keyboard: a tile takes focus with it, and moving between the tile and a text field swaps one keyboard
/// for the other in place, so the sheet above them never moves. The account editor picks icons with it, and
/// the category editor colours.
struct PickerKeyboard<Value: Hashable, Grid: View>: UIViewRepresentable {
    @Binding var isActive: Bool
    let selection: Value
    let onPick: (Value) -> Void
    /// The grid, given what's selected and what to call when something is picked.
    let grid: (_ selection: Value, _ pick: @escaping (Value) -> Void) -> Grid

    init(isActive: Binding<Bool>, selection: Value, onPick: @escaping (Value) -> Void, @ViewBuilder grid: @escaping (_ selection: Value, _ pick: @escaping (Value) -> Void) -> Grid) {
        _isActive = isActive
        self.selection = selection
        self.onPick = onPick
        self.grid = grid
    }

    final class Coordinator {
        var isActive: Binding<Bool>
        let model: PickerKeyboardModel<Value, Grid>
        var hosting: UIHostingController<PickerKeyboardContent<Value, Grid>>?
        weak var host: PickerKeyboardHost?
        /// How tall the text field's keyboard is, so the grid can be as tall and the sheet above it stays put.
        private var textKeyboardHeight: CGFloat?
        private var observer: NSObjectProtocol?
        /// Whether the grid's height was already corrected while it shows. Reloading the input views posts
        /// another frame change, and correcting on each one fed back into itself and hung the app (DIME-IOS-2M).
        private var correctedWhileShowing = false
        /// Whether the grid was on at the last update, so it takes focus only when switched on.
        var wasActive = false

        init(isActive: Binding<Bool>, model: PickerKeyboardModel<Value, Grid>) {
            self.isActive = isActive
            self.model = model
            observer = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] notification in
                guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                self?.keyboardWillChange(to: frame.height)
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func focusChanged(_ focused: Bool) {
            correctedWhileShowing = false
            // Losing focus leaves wasActive on until the sheet turns the grid off, so an update in between, which
            // still reads the grid as on, doesn't take focus back (see updateUIView).
            if focused {
                wasActive = true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isActive.wrappedValue != focused else { return }
                self.isActive.wrappedValue = focused
            }
        }

        /// Makes the grid as tall as the text field's keyboard, before it shows.
        func sizeGrid() {
            guard let host, let keyboard = host.gridKeyboard else { return }
            let padding = PickerKeyboardMetrics.systemPadding ?? host.window?.safeAreaInsets.bottom ?? 0
            let height = gridHeight(padding: padding)

            if keyboard.frame.height != height {
                keyboard.frame.size.height = height
            }
        }

        private func gridHeight(padding: CGFloat) -> CGFloat {
            // A hardware keyboard leaves only a short bar, which the grid can't fit in.
            guard let textKeyboardHeight, textKeyboardHeight >= 200 else {
                return PickerKeyboardMetrics.fallbackHeight
            }
            return max(PickerKeyboardMetrics.minimumHeight, (textKeyboardHeight - padding).rounded())
        }

        private func keyboardWillChange(to height: CGFloat) {
            guard height > 0, let host, let keyboard = host.gridKeyboard else { return }

            guard host.isFirstResponder else {
                textKeyboardHeight = height
                return
            }

            // The grid is showing: learn what the system added below it, and if the guess was off, correct it
            // once. Only once: the reload below posts another frame change.
            guard !correctedWhileShowing else { return }
            correctedWhileShowing = true

            let padding = height - keyboard.frame.height
            guard padding >= 0, padding < 200 else { return }
            PickerKeyboardMetrics.systemPadding = padding
            let corrected = gridHeight(padding: padding)

            if abs(corrected - keyboard.frame.height) > 1 {
                keyboard.frame.size.height = corrected
                host.reloadInputViews()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let model = PickerKeyboardModel(selection: selection, colorScheme: .light, onPick: onPick, grid: grid)
        return Coordinator(isActive: $isActive, model: model)
    }

    func makeUIView(context: Context) -> PickerKeyboardHost {
        let host = PickerKeyboardHost()
        let model = context.coordinator.model
        model.colorScheme = context.environment.colorScheme

        // The hosting controller's view is made once and redraws itself from the model. Handing it a new root
        // view on every update of the sheet redrew the whole grid each time, so it flickered and lagged behind
        // what was picked.
        let hosting = UIHostingController(rootView: PickerKeyboardContent(model: model))
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 16.4, *) {
            // The keyboard's window has its own safe area, which moved the grid as the keyboard slid in.
            hosting.safeAreaRegions = []
        }

        // Drawn on the keyboard's own background, like the emoji keyboard.
        // The system sets the width; the height is the text field's keyboard's, once that's known (see Coordinator).
        let keyboard = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: PickerKeyboardMetrics.fallbackHeight), inputViewStyle: .keyboard)
        keyboard.allowsSelfSizing = false
        keyboard.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: keyboard.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor)
        ])

        host.gridKeyboard = keyboard
        host.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }
        context.coordinator.hosting = hosting
        context.coordinator.host = host
        return host
    }

    func updateUIView(_ host: PickerKeyboardHost, context: Context) {
        let coordinator = context.coordinator
        coordinator.isActive = $isActive

        // Only what changed reaches the grid, and after this update, since the grid is drawn apart from the sheet.
        let model = coordinator.model
        model.onPick = onPick
        model.grid = grid
        let selection = selection
        let colorScheme = context.environment.colorScheme
        DispatchQueue.main.async {
            model.update(selection: selection, colorScheme: colorScheme)
        }

        // The keyboard has its own window, which doesn't follow the app's appearance setting.
        let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        if host.gridKeyboard?.overrideUserInterfaceStyle != style {
            host.gridKeyboard?.overrideUserInterfaceStyle = style
        }

        // Focus is taken only when the grid is switched on, never because it still reads as on. When a text field
        // takes focus from the grid, the grid only reads as off once focusChanged has run, and an update of the
        // sheet before then (such as the field showing that it has focus) took the focus straight back: the
        // keyboards flickered and the field was left without focus.
        let switchedOn = isActive && !coordinator.wasActive
        coordinator.wasActive = isActive

        if switchedOn, !host.isFirstResponder {
            DispatchQueue.main.async { [weak coordinator] in
                // Still wanted: a text field may have been tapped since.
                guard let coordinator, coordinator.isActive.wrappedValue, !host.isFirstResponder else { return }
                coordinator.sizeGrid()

                // If the grid can't take focus, the tile goes back to unfocused, so tapping it tries again.
                if !host.becomeFirstResponder() {
                    coordinator.focusChanged(false)
                }
            }
        } else if !isActive, host.isFirstResponder {
            DispatchQueue.main.async { [weak coordinator] in
                guard coordinator?.isActive.wrappedValue == false, host.isFirstResponder else { return }
                _ = host.resignFirstResponder()
            }
        }
    }
}

/// Sizes shared by every picker keyboard.
enum PickerKeyboardMetrics {
    /// Used until a text field's keyboard has been seen, such as with a hardware keyboard.
    static let fallbackHeight: CGFloat = 270
    /// Four rows of choices.
    static let minimumHeight: CGFloat = 240
    /// What the system adds below a custom keyboard, such as room for the home indicator. Measured the first
    /// time a grid shows.
    static var systemPadding: CGFloat?
}

/// What a picker keyboard shows. A pick is shown here at once, without waiting for the sheet to pass it back.
final class PickerKeyboardModel<Value: Hashable, Grid: View>: ObservableObject {
    @Published private(set) var selection: Value
    @Published var colorScheme: ColorScheme
    var onPick: (Value) -> Void
    var grid: (Value, @escaping (Value) -> Void) -> Grid
    private let feedback = UISelectionFeedbackGenerator()

    init(selection: Value, colorScheme: ColorScheme, onPick: @escaping (Value) -> Void, grid: @escaping (Value, @escaping (Value) -> Void) -> Grid) {
        self.selection = selection
        self.colorScheme = colorScheme
        self.onPick = onPick
        self.grid = grid
    }

    func update(selection: Value, colorScheme: ColorScheme) {
        if self.selection != selection {
            self.selection = selection
        }
        if self.colorScheme != colorScheme {
            self.colorScheme = colorScheme
        }
    }

    func pick(_ value: Value) {
        feedback.selectionChanged()
        if selection != value {
            selection = value
        }
        onPick(value)
    }
}

struct PickerKeyboardContent<Value: Hashable, Grid: View>: View {
    @ObservedObject var model: PickerKeyboardModel<Value, Grid>

    var body: some View {
        model.grid(model.selection, model.pick)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, model.colorScheme)
    }
}

/// A key in a picker keyboard. It shrinks a little while pressed rather than fading, so the selection drawn on it
/// never flickers.
struct PickerKeyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A text field whose keyboard is a picker's grid. It has no size, draws nothing and takes no text.
///
/// It's a text field rather than a plain view with an input view: the sheet only rises above the keyboard of
/// a text field, and with a plain view the grid covered the sheet.
final class PickerKeyboardHost: UITextField, UITextFieldDelegate {
    var gridKeyboard: UIView? {
        didSet {
            inputView = gridKeyboard
        }
    }

    var onFocusChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        borderStyle = .none
        backgroundColor = .clear
        textColor = .clear
        tintColor = .clear
        autocorrectionType = .no
        spellCheckingType = .no
        autocapitalizationType = .none
        // No undo, redo and paste bar above the grid on iPad.
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func caretRect(for _: UITextPosition) -> CGRect {
        .zero
    }

    override func selectionRects(for _: UITextRange) -> [UITextSelectionRect] {
        []
    }

    override func canPerformAction(_: Selector, withSender _: Any?) -> Bool {
        false
    }

    // Typing on a hardware keyboard goes nowhere.
    func textField(_: UITextField, shouldChangeCharactersIn _: NSRange, replacementString _: String) -> Bool {
        false
    }

    func textFieldShouldReturn(_: UITextField) -> Bool {
        false
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onFocusChange?(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onFocusChange?(false)
        }
        return resigned
    }
}

enum AccountsViewMode {
    /// In Settings; in onboarding, after the welcome page; once, as a half sheet, for people updating from before accounts;
    /// and from the account picker's Edit button, as the category picker opens its categories.
    case settings, welcome, announcement, picker
}

// MARK: - Announcement

/// Introduces accounts, once, to people who used Dime before them. New installs meet accounts in onboarding instead.
enum AccountsIntro {
    /// Renamed from "accountsIntroSeen" and then "accountsIntroSeen2" so that people who saw it in earlier
    /// TestFlight builds see it again.
    private static let seenKey = "accountsIntroSeen3"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime") ?? .standard
    }

    static var isSeen: Bool {
        defaults.bool(forKey: seenKey)
    }

    static func markSeen() {
        defaults.set(true, forKey: seenKey)
    }
}

/// The accounts list as a half sheet that can be pulled up to full height (full height from the start on iPad), with a note above it saying what's new.
struct AccountsIntroSheet: View {
    @ObservedObject var dataController = DataController.shared

    var body: some View {
        if #available(iOS 16.0, *) {
            AccountsView(mode: .announcement)
                .presentationDetents(SheetDetents.halfThenFull)
                .fullHeightSheetOnPad()
                .presentationDragIndicator(.visible)
        } else {
            AccountsView(mode: .announcement)
        }
    }
}

/// The green "NEW" capsule on feature announcements, so every intro sheet marks itself the same way.
struct NewBadge: View {
    var body: some View {
        Text("New")
            .font(.app(.caption, weight: .bold))
            .textCase(.uppercase)
            .foregroundColor(Color.IncomeGreen)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.IncomeGreen.opacity(0.14)))
            .fixedSize()
    }
}

// MARK: - Onboarding

private struct FinishOnboardingKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// Ends onboarding from any page pushed inside it.
    var finishOnboarding: (() -> Void)? {
        get { self[FinishOnboardingKey.self] }
        set { self[FinishOnboardingKey.self] = newValue }
    }
}

// MARK: - Accounts list

struct AccountsView: View {
    let mode: AccountsViewMode

    @ObservedObject var dataController = DataController.shared
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss

    /// Everyday accounts.
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: AccountKind.everyday.predicate) private var accounts: FetchedResults<Account>
    /// Goals and debts, listed under the everyday accounts. They're kept on the Plan tab, but an account made one
    /// here would otherwise vanish from this list, with no way back from where it was changed.
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: NSCompoundPredicate(orPredicateWithSubpredicates: [AccountKind.goal.predicate, AccountKind.debt.predicate])) private var savings: FetchedResults<Account>

    /// Redraws Main's row when it's renamed or given another icon, here or on another device.
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainSymbol = ""

    /// Onboarding picks the primary currency here, and a new one redraws the balances.
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @State private var showsCurrencies = false
    @State private var showsCategoriesStep = false

    @State private var isReordering = false
    @State private var editing: AccountEditorSheet.Target?
    @State private var toDelete: Account?
    @State private var showsMainDeleteAlert = false
    @State private var conversion: AccountConversion?
    @State private var adjusting: AccountChoice?
    @State private var savingsDetail: Account?
    @State private var editingSavings: SavingsEditorView.Target?
    @State private var savingsToDelete: Account?
    @State private var confirmedSavingsDelete: Account?
    /// Each account's balance in its own currency, by `AccountChoice.key`, shown on its row.
    @State private var balances: [String: MoneyTotal] = [:]
    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var showCents: Bool = true
    private let didSave = NSManagedObjectContext.recordsDidSave

    /// The announcement is only for meeting accounts. Onboarding shows balances as buttons that set them.
    private var showsBalances: Bool {
        mode != .announcement
    }

    var body: some View {
        switch mode {
        case .settings:
            content
                .modifier(SettingsPageHeader(title: "Accounts"))
        case .announcement:
            // A sheet of its own, headed like the app's other sheets: close, the title centred, and New, which
            // a half sheet has no room to float over its list.
            content
                .tabHeader {
                    HStack {
                        GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                            dismiss()
                        }
                        .hiddenInSideBar()

                        Spacer()

                        GlassIconButton(systemName: "plus", accessibilityLabel: "New Account") {
                            editing = .new
                        }
                        .hiddenInSideBar()
                    }
                    .frame(height: 44)
                    .overlay {
                        CategoryEditorTitle(title: "Accounts")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                }
                .sideBarSheet {
                    SideBarCloseItem { dismiss() }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            editing = .new
                        } label: {
                            Label("New Account", systemImage: "plus")
                        }
                    }
                }
        case .welcome:
            content
                .navigationTitle(Text("Accounts"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            editing = .new
                        } label: {
                            Label("New Account", systemImage: "plus")
                        }
                    }
                }
                .settingsNavigationBar(hidden: false)
                .tint(Color.PrimaryText)
                .modifier(OnboardingDestination(isPresented: $showsCurrencies) {
                    SettingsCurrencyView(isSetup: true)
                })
                .modifier(OnboardingDestination(isPresented: $showsCategoriesStep) {
                    OnboardingCategoriesView()
                })
                .onboardingDebugAdvance(from: .accounts, showsNext: $showsCategoriesStep)
        case .picker:
            // Like the category picker's Edit Categories sheet: close and the title in the bar, New at the bottom.
            if #available(iOS 16.0, *) {
                NavigationStack { pickerContent }
            } else {
                NavigationView { pickerContent }
                    .navigationViewStyle(.stack)
            }
        }
    }

    private var pickerContent: some View {
        content
            .navigationTitle(Text("Accounts"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
            }
            .tint(Color.PrimaryText)
    }

    private var content: some View {
        list
            .frame(maxWidth: mode == .welcome ? 560 : .infinity)
            .bottomBar {
                if mode == .welcome {
                    OnboardingButton("Continue") {
                        Onboarding.passedAccounts(dataController: dataController)
                        showsCategoriesStep = true
                    }
                    .padding(.horizontal, .settingsPageInset)
                    .padding(.vertical, 8)
                    .onboardingColumn()
                } else if mode != .announcement {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)

                        Button {
                            editing = .new
                        } label: {
                            Label("New", systemImage: "plus")
                                .font(.app(.body, weight: .semibold))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .lineLimit(1)
                                .foregroundColor(Color.PrimaryText)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glassBackground(in: Capsule(), tint: .glassTint)
                        .accessibilityLabel("New Account")
                    }
                    .padding(.horizontal, .settingsPageInset)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(.keyboard, edges: .all)
            .background(Color.PrimaryBackground)
            .diagnosedSheet("editAccount", item: $editing) { target in
                AccountEditorSheet(target: target)
                    .environmentObject(dataController)
            }
            .sheet(item: $conversion) { conversion in
                AccountConversionSheet(conversion: conversion) {}
            }
            .diagnosedSheet("deleteAccount", item: $toDelete) { account in
                DeleteAccountSheet(account: account, dataController: dataController)
            }
            .diagnosedSheet("accountsSavingsDetail", item: $savingsDetail) { account in
                SavingsDetailSheet(account: account)
                    .environmentObject(dataController)
            }
            .diagnosedSheet("accountsEditSavings", item: $editingSavings) { target in
                SavingsEditorView(target: target)
            }
            .confirmationSheet(
                item: $savingsToDelete,
                title: { "Delete '\($0.wrappedName)'?" },
                message: { LocalizedStringKey(SavingsDeletion.message(for: $0)) },
                onDismiss: deleteSavingsIfConfirmed
            ) { account in
                confirmedSavingsDelete = account
            }
            .diagnosedSheet("accountsAdjustBalance", item: $adjusting) { choice in
                BalanceAdjustmentView(account: choice)
            }
            .task {
                await loadBalances()
            }
            .onReceive(didSave) { _ in
                Task { await loadBalances() }
            }
            .onChange(of: currency) { _ in
                Task { await loadBalances() }
            }
            .modifier(MainAccountDeleteAlert(isPresented: $showsMainDeleteAlert))
            #if DEBUG
            .onAppear {
                // Screenshots, removed with the other accounts launch arguments: `-accountEditor new|typed|edit|icons`
                // opens the account editor for a new account, a new one with a name typed, Card, or Card with its icons;
                // `travel` opens Travel, in euros with `-demoAccountCurrencies`.
                let arguments = ProcessInfo.processInfo.arguments
                // `-accountsConvert` asks to make the first account a debt, as its menu does, for AccountConversionUITests.
                if arguments.contains("-accountsConvert"), let account = accounts.first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        conversion = AccountConversion(account: account, kind: .debt)
                    }
                }
                guard let index = arguments.firstIndex(of: "-accountEditor"), index + 1 < arguments.count else { return }

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    switch arguments[index + 1] {
                    case "new", "typed":
                        editing = .new
                    case "travel":
                        if let travel = accounts.first(where: { $0.wrappedName == DemoLocale.text("Travel") }) {
                            editing = .edit(.account(travel))
                        }
                    default:
                        if let card = accounts.first(where: { $0.wrappedName == DemoLocale.text("Card") }) ?? accounts.first {
                            editing = .edit(.account(card))
                        }
                    }
                }
            }
            #endif
    }

    @ViewBuilder private var list: some View {
        let list = List {
            if mode == .announcement {
                announcement
            }

            if mode == .welcome {
                currencySection
            }

            Section {
                row(name: MainAccount.name, symbol: MainAccount.symbol, isMain: true, choice: .main)
                    .moveDisabled(true)
                    .onTapGesture {
                        editing = .edit(.main)
                    }
                    // Main can't be deleted, but its row still answers the swipe, with an alert that says why.
                    .swipeActions(edge: .trailing) {
                        Button {
                            showsMainDeleteAlert = true
                        } label: {
                            Image(systemName: "trash.fill")
                        }
                        .tint(Color.AlertRed)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            editing = .edit(.main)
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .tint(Color("Yellow"))

                        adjustSwipeButton(.main)
                    }
                    .contextMenu {
                        Button {
                            adjusting = .main
                        } label: {
                            Label("Adjust Balance", systemImage: BalanceAdjustmentView.symbol)
                        }

                        Button {
                            editing = .edit(.main)
                        } label: {
                            Label("Edit Account", systemImage: "pencil")
                        }
                    }

                ForEach(accounts) { account in
                    row(name: account.wrappedName, symbol: account.wrappedSymbol, isMain: false, choice: .account(account))
                        .onTapGesture {
                            editing = .edit(.account(account))
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                toDelete = account
                            } label: {
                                Image(systemName: "trash.fill")
                            }
                            .tint(Color.AlertRed)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                editing = .edit(.account(account))
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .tint(Color("Yellow"))

                            adjustSwipeButton(.account(account))
                        }
                        .contextMenu {
                            Button {
                                adjusting = .account(account)
                            } label: {
                                Label("Adjust Balance", systemImage: BalanceAdjustmentView.symbol)
                            }

                            Button {
                                editing = .edit(.account(account))
                            } label: {
                                Label("Edit Account", systemImage: "pencil")
                            }

                            Button {
                                conversion = AccountConversion(account: account, kind: .goal)
                            } label: {
                                Label("Make It a Goal", systemImage: "target")
                            }

                            Button {
                                conversion = AccountConversion(account: account, kind: .debt)
                            } label: {
                                Label("Make It a Debt", systemImage: "creditcard")
                            }

                            Button(role: .destructive) {
                                toDelete = account
                            } label: {
                                Label("Delete Account", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                }
                .onMove { source, destination in
                    dataController.moveAccounts(Array(accounts), fromOffsets: source, toOffset: destination)
                }
            } header: {
                header
            } footer: {
                Text("Transactions not in another account are in \(MainAccount.name). You can rename \(MainAccount.name), but not delete it.")
                    .font(.app(.footnote))
                    .foregroundColor(Color.SubtitleText)
                    .padding(.top, 4)
                    // Keeps the footer with its own section, apart from the next one's header.
                    .padding(.bottom, .settingsHeaderSpacing)
                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
            }

            savingsSection(.goal, title: "Goals")
            savingsSection(.debt, title: "Debts")

            // A name a goal or debt has can't be taken again.
            AccountSuggestionsSection(existingNames: [MainAccount.name] + accounts.map(\.wrappedName) + savings.map(\.wrappedName))
        }
        .environment(\.editMode, .constant(isReordering ? EditMode.active : EditMode.inactive))
        .environment(\.defaultMinListRowHeight, .settingsRowHeight)
        .settingsListMargins()
        .modifier(OnboardingListMargin(isOn: mode == .welcome))

        if #available(iOS 16.0, *) {
            list
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
        } else {
            list
        }
    }

    // MARK: Goals and debts

    private func deleteSavingsIfConfirmed() {
        guard let account = confirmedSavingsDelete else { return }
        confirmedSavingsDelete = nil
        withAnimation {
            dataController.deleteAccount(account)
        }
    }

    /// Goals or debts, in the order the Plan tab has them. Nothing when there are none.
    @ViewBuilder private func savingsSection(_ kind: AccountKind, title: LocalizedStringKey) -> some View {
        let shown = LocalOrder.sorted(savings.filter { !$0.isGone && $0.accountKind == kind }, list: kind == .goal ? "goals" : "debts")

        if !shown.isEmpty {
            Section {
                ForEach(shown) { account in
                    savingsRow(account)
                }
            } header: {
                Text(title)
                    .font(.app(.subheadline, weight: .semibold))
                    .frame(height: 32)
                    .foregroundColor(Color.SubtitleText)
                    .textCase(.uppercase)
                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
            }
        }
    }

    /// Opens the same sheet as its tile on the Plan tab, with that sheet's menu on a hold.
    private func savingsRow(_ account: Account) -> some View {
        let editTitle: LocalizedStringKey = account.isGoal ? "Edit Goal" : "Edit Debt"
        let deleteTitle: LocalizedStringKey = account.isGoal ? "Delete Goal" : "Delete Debt"

        return row(name: account.wrappedName, symbol: account.wrappedSymbol, isMain: false, choice: .account(account))
            .onTapGesture {
                savingsDetail = account
            }
            .swipeActions(edge: .trailing) {
                Button {
                    savingsToDelete = account
                } label: {
                    Image(systemName: "trash.fill")
                }
                .tint(Color.AlertRed)
                .accessibilityLabel(Text(deleteTitle))
            }
            .swipeActions(edge: .leading) {
                Button {
                    editingSavings = .edit(account)
                } label: {
                    Image(systemName: "pencil")
                }
                .tint(Color("Yellow"))
                .accessibilityLabel(Text(editTitle))
            }
            .contextMenu {
                Button {
                    editingSavings = .edit(account)
                } label: {
                    Label(editTitle, systemImage: "pencil")
                }

                Button {
                    conversion = AccountConversion(account: account, kind: .everyday)
                } label: {
                    Label("Make It an Everyday Account", systemImage: "wallet.bifold")
                }

                Button(role: .destructive) {
                    savingsToDelete = account
                } label: {
                    Label(deleteTitle, systemImage: "trash")
                }
                .tint(.red)
            }
    }

    /// Shown only in the announcement sheet: what accounts are for, and that nothing logged so far has moved.
    private var announcement: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                NewBadge()
                    .accessibilityHidden(true)

                Text("Keep cash, cards and savings apart")
                    .font(.app(.title3, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Everything you've logged so far is in \(MainAccount.name). Tap it to rename it, or add an account below.")
                    .font(.app(.subheadline))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, .settingsRowInset)
            .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
            // The same card as the accounts and suggestions below; the list rounds its corners.
            .listRowBackground(Rectangle().fill(Color.SettingsBackground))
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
        }
    }

    /// Shown only in onboarding: the currency everything starts in, taken from the region until it's changed here.
    private var currencySection: some View {
        Section {
            Button {
                showsCurrencies = true
            } label: {
                SettingsRowView(systemImage: "coloncurrencysign.square.fill", title: "Primary Currency", colour: 103, optionalText: currency)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
            .listRowBackground(Rectangle().fill(Color.SettingsBackground))
        } footer: {
            Text("Used for \(MainAccount.name) and for totals across your accounts.")
                .font(.app(.footnote))
                .foregroundColor(Color.SubtitleText)
                .padding(.top, 4)
                .padding(.bottom, .settingsHeaderSpacing)
                .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
        }
    }

    /// Whether the header is the first thing under the page's title. In onboarding the currency comes first, and in
    /// the announcement its card. The side page on a wide screen has a big title with room under it already.
    private var opensList: Bool {
        switch mode {
        case .settings: return isPresented
        case .picker: return true
        case .welcome, .announcement: return false
        }
    }

    private var header: some View {
        HStack {
            Text("Accounts")

            Spacer()

            if accounts.count > 1 {
                SectionHeaderButton(
                    title: isReordering ? "Done" : "Reorder",
                    systemImage: isReordering ? "checkmark" : "arrow.up.arrow.down",
                    color: isReordering ? Color.IncomeGreen : Color.SubtitleText
                ) {
                    withAnimation {
                        isReordering.toggle()
                    }
                }
            }
        }
        .font(.app(.subheadline, weight: .semibold))
        .frame(height: 32)
        .padding(.top, opensList ? .settingsFirstHeaderSpacing : 0)
        .foregroundColor(Color.SubtitleText)
        .textCase(.uppercase)
        .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
    }

    private func adjustSwipeButton(_ choice: AccountChoice) -> some View {
        Button {
            adjusting = choice
        } label: {
            Image(systemName: BalanceAdjustmentView.symbol)
        }
        .tint(Color.SubtitleText)
        .accessibilityLabel(Text("Adjust Balance"))
    }

    private func loadBalances() async {
        guard showsBalances else { return }
        balances = await dataController.loadAccountBalances()
    }

    /// In the account's own currency, as in the Log's balances.
    private func balanceText(of choice: AccountChoice) -> String {
        let value = balances[choice.key]?.value ?? 0
        let currency = choice.currency(mainCurrency: dataController.mainCurrency)
        return (value <= -0.005 ? "-" : "") + MoneyFormatter.string(abs(value), currencyCode: currency, showCents: showCents)
    }

    /// On an account's row in onboarding: its balance once it has one, and until then an invitation to set it.
    private func setBalanceButton(_ choice: AccountChoice) -> some View {
        let isSet = abs(balances[choice.key]?.value ?? 0) >= 0.005

        return Button {
            adjusting = choice
        } label: {
            (isSet ? Text(balanceText(of: choice)) : Text("Set Balance"))
                .font(.app(.body))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1)
                .foregroundColor(Color.SubtitleText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        // Its own target: a plain button in a list row would take the whole row's taps.
        .buttonStyle(.borderless)
    }

    private func row(name: String, symbol: String, isMain: Bool, choice: AccountChoice) -> some View {
        HStack(spacing: 12) {
            AccountIconView(symbol: symbol)
                .font(.app(.body, weight: .medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .frame(width: 26)

            Text(name)
                .font(.app(.body))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1)
                .foregroundColor(Color.PrimaryText)

            Spacer()

            if mode == .welcome && choice.adjustsBalance {
                setBalanceButton(choice)
            } else if showsBalances {
                Text(balanceText(of: choice))
                    .font(.app(.body))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .lineLimit(1)
                    .foregroundColor(Color.SubtitleText)
            }
        }
        .frame(minHeight: .settingsRowHeight)
        .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
        .listRowBackground(Rectangle().fill(Color.SettingsBackground))
        .listRowSeparatorTint(Color.Outline)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text(isMain ? "Renames the account" : "Edits the account"))
    }
}

/// A few common accounts, one tap to add.
private struct AccountSuggestionsSection: View {
    let existingNames: [String]

    @ObservedObject var dataController = DataController.shared

    static var all: [String] {
        [String(localized: "Cash"), String(localized: "Debit Card"), String(localized: "Credit Card"), String(localized: "Savings")]
    }

    var suggestions: [String] {
        Self.all.filter { suggestion in
            !existingNames.contains { $0.compare(suggestion, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
    }

    var body: some View {
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions, id: \.self) { name in
                    HStack(spacing: 12) {
                        AccountIconView(symbol: AccountIcons.guess(for: name))
                            .font(.app(.body, weight: .medium))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundColor(Color.SubtitleText)
                            .frame(width: 26)

                        Text(name)
                            .font(.app(.body))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .lineLimit(1)

                        Spacer()

                        Image(systemName: "plus")
                            .font(.app(.body, weight: .semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundColor(Color.SubtitleText)
                    }
                    .foregroundColor(Color.PrimaryText)
                    .frame(minHeight: .settingsRowHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
                    .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                    .listRowSeparatorTint(Color.Outline)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard dataController.accountNameCheck(name) == .none else { return }

                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        withAnimation {
                            _ = dataController.addAccount(named: name)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Add \(name)"))
                    .accessibilityAddTraits(.isButton)
                }
            } header: {
                Text("Suggested")
                    .font(.app(.subheadline, weight: .semibold))
                    .frame(height: 32)
                    .foregroundColor(Color.SubtitleText)
                    .textCase(.uppercase)
                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
            }
        }
    }
}

// MARK: - Editor

/// Names a new account, or renames one. Main can be renamed but not deleted.
struct AccountEditorSheet: View {
    enum Target: Identifiable {
        case new
        case edit(AccountChoice)

        var id: String {
            switch self {
            case .new:
                return "new"
            case let .edit(choice):
                return choice.key
            }
        }
    }

    let target: Target
    /// Called with the account a new one created, so a picker can select it.
    var onCreate: ((AccountChoice) -> Void)?

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    /// The icon picked here. Until one is, a new account's icon follows its name.
    @State private var pickedSymbol: String?
    @State private var showingIcons = false
    /// Raised after an icon is picked, so the name's keyboard comes back in place of the icons.
    @State private var nameFocusRequest = 0
    /// The currency the account's balance is kept in. Main's is always the main currency.
    @State private var currencyCode: String
    @State private var showingCurrencies = false
    /// Set when a new currency could convert what Dime keeps for the account, to ask whether to.
    @State private var askingToConvert = false
    @State private var adjusting: AccountChoice?

    init(target: Target, onCreate: ((AccountChoice) -> Void)? = nil) {
        self.target = target
        self.onCreate = onCreate
        let main = CurrencyConverter.currentMainCurrency()

        if case let .edit(choice) = target {
            _name = State(initialValue: choice.name)
            _pickedSymbol = State(initialValue: choice.symbol)
            _currencyCode = State(initialValue: choice.currency(mainCurrency: main))
        } else {
            _name = State(initialValue: "")
            _currencyCode = State(initialValue: main.uppercased())
        }
    }

    /// Main always uses the main currency, so only other accounts pick one.
    private var picksCurrency: Bool {
        editingChoice != .main
    }

    var symbol: String {
        pickedSymbol ?? AccountIcons.guess(for: name)
    }

    var editingChoice: AccountChoice? {
        if case let .edit(choice) = target {
            return choice
        }
        return nil
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            // The icons are a keyboard of their own, so the sheet keeps one height above whichever is showing.
            content(fixedHeight: false)
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.hidden)
        } else {
            content(fixedHeight: true)
        }
    }

    /// Laid out like the category editor: the title, the icon where a category has its emoji, then the name
    /// and the confirm button.
    private func content(fixedHeight: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                if let editingChoice, editingChoice.adjustsBalance {
                    GlassIconButton(systemName: BalanceAdjustmentView.symbol, accessibilityLabel: "Adjust Balance") {
                        adjusting = editingChoice
                    }
                }
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: editingChoice == nil ? "New Account" : "Edit Account")
            }

            Spacer(minLength: 16)

            iconTile

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                // Before the name, where the category editor has its colour.
                if picksCurrency {
                    currencyToken
                }

                NormalTextField(text: $name, placeholder: String(localized: "Account Name"), autofocus: true, focusRequest: nameFocusRequest, action: save)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .glassField(in: Capsule(), isFocused: !showingIcons)

                CategoryConfirmButton(systemImage: editingChoice == nil ? "plus" : "checkmark", accessibilityLabel: editingChoice == nil ? "Add Account" : "Save", action: save)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: fixedHeight ? 350 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        #if DEBUG
        .onAppear {
            // `-accountEditor typed` types a name, and `-accountEditor icons` shows the icons (see AccountsView).
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-accountEditor"), index + 1 < arguments.count else { return }

            switch arguments[index + 1] {
            case "typed":
                name = "Visa Platinum"
            case "icons":
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showIcons()
                }
            default:
                break
            }
        }
        #endif
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
        .sheet(isPresented: $showingCurrencies) {
            CurrencyPickerSheet(currencyCode: $currencyCode, mainCurrency: CurrencyConverter.currentMainCurrency())
        }
        .diagnosedSheet("accountEditorAdjustBalance", item: $adjusting) { choice in
            BalanceAdjustmentView(account: choice)
        }
        .confirmationDialog(Text("Currency"), isPresented: $askingToConvert, titleVisibility: .hidden) {
            Button("Convert to \(currencyCode)") {
                finishSaving(convertingStoredAmounts: true)
            }
            Button("Keep the Same Amounts") {
                finishSaving(convertingStoredAmounts: false)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Whether changing an existing account's currency could convert amounts Dime keeps for it: what was in it
    /// before Dime, a target or a payment. Its transactions keep their own currencies, so with none of these
    /// there's nothing to ask. Without a rate there's nothing to convert with, and the amounts keep their numbers.
    private var canConvertStoredAmounts: Bool {
        guard let account = editingChoice?.account else { return false }
        let previous = account.currency(mainCurrency: dataController.mainCurrency)
        guard previous != currencyCode.uppercased(),
              account.startingBalance != 0 || account.targetAmount != 0 || account.paymentAmount != 0
        else { return false }
        return dataController.currencyConverter.rate(from: previous, to: currencyCode.uppercased(), on: .now) != nil
    }

    /// The currency the balance is shown in and new entries start in, in a capsule before the name like the
    /// category editor's colour. Tapping it lists every currency.
    private var currencyToken: some View {
        Button {
            showingCurrencies = true
        } label: {
            HStack(spacing: 4) {
                Text(currencyCode)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .glassField(in: Capsule(), isFocused: showingCurrencies)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Currency") + Text(", ") + Text(currencyCode))
        .accessibilityAddTraits(.isButton)
    }

    /// The account's icon, where a category has its emoji. Tapping it swaps the keyboard for every icon.
    private var iconTile: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

        return Button {
            showIcons()
        } label: {
            AccountIconView(symbol: symbol)
                .font(.system(size: 38, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .frame(width: 96, height: 96)
                .animation(.easeOut(duration: 0.15), value: symbol)
                .glassField(in: shape, isFocused: showingIcons)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Icon"))
        .background {
            // Takes focus from the name, which swaps the keyboard for the icons; tapping the name swaps back.
            PickerKeyboard(isActive: $showingIcons, selection: symbol, onPick: { picked in
                pickedSymbol = picked
                // There's one icon to pick, so once the choice has shown the icons give way to the name's
                // keyboard. People expected the icons to close after a pick.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if showingIcons {
                        nameFocusRequest += 1
                    }
                }
            }) { selection, pick in
                AccountIconGrid(selection: selection, onPick: pick)
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    private func showIcons() {
        showingIcons = true
    }

    func save() {
        // Renaming Main back to nothing restores its default name.
        if editingChoice == .main, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dataController.renameAccount(.main, to: "", symbol: symbol)
            dismiss()
            return
        }

        switch dataController.accountNameCheck(name, editing: editingChoice) {
        case .missingName:
            Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .duplicateName:
            Toasts.shared.showProblem("Duplicate Name", systemImage: "character.cursor.ibeam")
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .none:
            if canConvertStoredAmounts {
                askingToConvert = true
            } else {
                finishSaving(convertingStoredAmounts: false)
            }
        }
    }

    private func finishSaving(convertingStoredAmounts: Bool) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        if let editingChoice {
            dataController.renameAccount(editingChoice, to: name, symbol: symbol)
            dataController.setCurrency(currencyCode, of: editingChoice, convertingStoredAmounts: convertingStoredAmounts)
        } else {
            let account = dataController.addAccount(named: name, symbol: symbol)
            dataController.setCurrency(currencyCode, of: .account(account))
            onCreate?(.account(account))
        }

        dismiss()
    }
}

// MARK: - Picker

/// Picks one account. The budget page picks its accounts in place, with `BudgetAccountGrid`.
struct AccountPickerSheet: View {
    let title: LocalizedStringKey
    @Binding private var selection: AccountChoice?
    /// Adds an All Accounts row, which picks nil.
    private let allowsAll: Bool
    private let showsBalances: Bool

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) private var dismiss

    /// Every account: everyday ones, then goals and debts under their own headings.
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accounts: FetchedResults<Account>
    /// Each account's balance, worked out off the main thread. Nil until the first load.
    @State private var loadedBalances: [String: MoneyTotal]?
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainSymbol = ""
    @AppStorage("showCents", store: CurrencyConverter.appGroupDefaults) private var showCents = true

    @State private var showEditAccounts = false
    @State private var editing: AccountEditorSheet.Target?
    @State private var toDelete: Account?
    @State private var showsMainDeleteAlert = false

    /// Picks one account; with `allowsAll`, nil stands for every account.
    init(title: LocalizedStringKey, selection: Binding<AccountChoice?>, allowsAll: Bool = false, showsBalances: Bool = false) {
        self.title = title
        _selection = selection
        self.allowsAll = allowsAll
        self.showsBalances = showsBalances
    }

    var choices: [AccountChoice] {
        [.main] + accounts.filter { $0.accountKind == .everyday }.map(AccountChoice.account)
    }

    var goals: [AccountChoice] {
        accounts.filter(\.isGoal).map(AccountChoice.account)
    }

    var debts: [AccountChoice] {
        accounts.filter(\.isDebt).map(AccountChoice.account)
    }

    private var rowCount: Int {
        // A heading is about as tall as a row.
        choices.count + goals.count + debts.count + (allowsAll ? 1 : 0) + (goals.isEmpty ? 0 : 1) + (debts.isEmpty ? 0 : 1)
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            loadingContent
                .presentationDetents(detents)
                .presentationDragIndicator(.hidden)
        } else {
            loadingContent
        }
    }

    private var loadingContent: some View {
        content
            .task {
                guard showsBalances else { return }
                loadedBalances = await dataController.loadAccountBalances()
            }
    }

    @available(iOS 16.0, *)
    private var detents: Set<PresentationDetent> {
        // Header, rows and margins.
        let height = 84 + CGFloat(rowCount) * 60 + 28
        return height <= UIScreen.main.bounds.height * 0.7 ? [.height(height), .large] : SheetDetents.halfThenFull
    }

    private var content: some View {
        let balances = balancesByAccount

        // A list, not a stack, so everyday accounts can be swiped to edit or delete, as in Settings › Accounts.
        let list = List {
            gap(8)

            if allowsAll {
                row(Text("All Accounts"), symbol: "rectangle.stack", isSelected: isAllSelected) {
                    selectAll()
                }
                .pickerListRow()
            }

            ForEach(choices) { choice in
                row(Text(choice.name), symbol: choice.symbol, isSelected: isSelected(choice), balance: balances[choice]) {
                    select(choice)
                }
                .pickerListRow()
                .swipeActions(edge: .trailing) {
                    Button {
                        delete(choice)
                    } label: {
                        Image(systemName: "trash.fill")
                    }
                    .tint(Color.AlertRed)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        editing = .edit(choice)
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .tint(Color("Yellow"))
                }
            }

            if !goals.isEmpty {
                sectionTitle("Goals")
                    .pickerListRow()

                ForEach(goals) { choice in
                    row(Text(choice.name), symbol: choice.symbol, isSelected: isSelected(choice)) {
                        select(choice)
                    }
                    .pickerListRow()
                }
            }

            if !debts.isEmpty {
                sectionTitle("Debts")
                    .pickerListRow()

                ForEach(debts) { choice in
                    row(Text(choice.name), symbol: choice.symbol, isSelected: isSelected(choice)) {
                        select(choice)
                    }
                    .pickerListRow()
                }
            }

            gap(12)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)

        return Group {
            if #available(iOS 16.0, *) {
                list
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.hidden)
            } else {
                list
            }
        }
        .tabHeader {
            HStack {
                // Picks apply as they're made, so closing is all there is to do.
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                GlassIconButton(systemName: "pencil", accessibilityLabel: "Edit Accounts") {
                    showEditAccounts = true
                }
                .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: title)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .diagnosedSheet("manageAccounts", isPresented: $showEditAccounts) {
            AccountsView(mode: .picker)
                .environmentObject(dataController)
        }
        .diagnosedSheet("editAccount", item: $editing) { target in
            AccountEditorSheet(target: target)
                .environmentObject(dataController)
        }
        .diagnosedSheet("deleteAccount", item: $toDelete) { account in
            DeleteAccountSheet(account: account, dataController: dataController)
        }
        .modifier(MainAccountDeleteAlert(isPresented: $showsMainDeleteAlert))
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showEditAccounts = true
                } label: {
                    Label("Edit Accounts", systemImage: "pencil")
                }
            }
        }
    }

    /// Space above the first row and below the last, which the list can't pad on iOS 15 and 16.
    private func gap(_ height: CGFloat) -> some View {
        Color.clear
            .frame(height: height)
            .pickerListRow(vertical: 0)
            .accessibilityHidden(true)
    }

    private func delete(_ choice: AccountChoice) {
        if let account = choice.account {
            toDelete = account
        } else {
            showsMainDeleteAlert = true
        }
    }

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

    /// Fetching and grouping every transaction here, on each redraw of the sheet, held the main thread for over
    /// 13 seconds with a large book (DIME-IOS-3A). The totals now come from a background context.
    private var balancesByAccount: [AccountChoice: String] {
        guard showsBalances, let loadedBalances else { return [:] }

        let converter = dataController.currencyConverter
        return Dictionary(uniqueKeysWithValues: choices.map { choice in
            let total = loadedBalances[choice.key] ?? MoneyTotal()
            // Each account's balance is in its own currency.
            let amount = MoneyFormatter.string(total.value, currencyCode: choice.currency(mainCurrency: converter.mainCurrency), showCents: showCents)
            return (choice, total.report.marking(amount))
        })
    }

    @ViewBuilder
    private func row(_ name: Text, symbol: String, isSelected: Bool, balance: String? = nil, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let primary = isSelected ? Color.PrimaryBackground : Color.PrimaryText
        let secondary = isSelected ? Color.PrimaryBackground.opacity(0.75) : Color.SubtitleText

        let button = Button(action: action) {
            HStack(spacing: 12) {
                AccountIconView(symbol: symbol)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(secondary)
                    .frame(width: 24)

                name
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
                    .foregroundColor(primary)

                Spacer(minLength: 8)

                if let balance {
                    Text(balance)
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)

        if isSelected {
            button.background(Color.PrimaryText, in: shape)
        } else {
            button.glassBackground(in: shape, tint: Color.glassTint)
        }
    }

    private var isAllSelected: Bool {
        selection == nil
    }

    private func isSelected(_ choice: AccountChoice) -> Bool {
        selection == choice
    }

    private func selectAll() {
        UISelectionFeedbackGenerator().selectionChanged()

        withAnimation(.easeOut(duration: 0.15)) {
            selection = nil
            dismiss()
        }
    }

    private func select(_ choice: AccountChoice) {
        UISelectionFeedbackGenerator().selectionChanged()

        withAnimation(.easeOut(duration: 0.15)) {
            selection = choice
            dismiss()
        }
    }
}

private extension View {
    /// A picker row in a plain list: no background or separator, and half the old stack's spacing on each side.
    func pickerListRow(vertical: CGFloat = 4) -> some View {
        listRowInsets(EdgeInsets(top: vertical, leading: 20, bottom: vertical, trailing: 20))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Main holds every transaction not in another account, so it can't be deleted. Its row still answers the swipe
/// to delete, with this alert, so the swipe doesn't seem broken.
private struct MainAccountDeleteAlert: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content
            .alert(Text("Can't Delete \(MainAccount.name)"), isPresented: $isPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Transactions not in another account are in \(MainAccount.name). You can rename \(MainAccount.name), but not delete it.")
            }
            .onChange(of: isPresented) { presented in
                if presented {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
    }
}

// MARK: - Token

/// An account on the entry page's date and category line.
struct AccountToken: View {
    let name: String
    /// Left out for a side of a transfer that hasn't been picked.
    var symbol: String?
    var isError = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    AccountIconView(symbol: symbol)
                        .font(.app(.subheadline, weight: .semibold))
                }

                Text(name)
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(isError ? Color.AlertRed : Color.SubtitleText)
            .padding(.vertical, 11)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Account") + Text(", ") + Text(name))
        .accessibilityAddTraits(.isButton)
    }
}

struct SettingsAccountsView: View {
    var body: some View {
        AccountsView(mode: .settings)
            .background(Color.PrimaryBackground)
    }
}

private struct DeleteAccountSheet: View {
    @ObservedObject var account: Account
    @ObservedObject var dataController: DataController
    @Environment(\.dismiss) private var dismiss
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)])
    private var accounts: FetchedResults<Account>

    @State private var moveTarget: AccountChoice = .main
    @State private var deleting = false

    private var destinations: [AccountChoice] {
        // Everyday spending and income don't belong in a goal or a debt.
        [.main] + accounts.filter { $0 != account && !$0.isGone && $0.accountKind == .everyday }.map(AccountChoice.account)
    }

    private var destination: AccountChoice {
        destinations.contains(moveTarget) ? moveTarget : .main
    }

    var body: some View {
        let transactions = (account.transactions as? Set<Transaction> ?? []).filter { !$0.isGone }
        let count = transactions.count
        let hasTemplates = (account.templates as? Set<TemplateTransaction> ?? []).contains { !$0.isGone }
        let hasContents = count > 0 || hasTemplates

        ConfirmationSheet(title: "Delete '\(account.wrappedName)'?", message: message(count: count, hasTemplates: hasTemplates)) {
            if hasContents {
                VStack(spacing: 0) {
                    moveRow
                    Divider().padding(.leading, 34)
                    FateRow(title: "Delete contents", selected: deleting, destructive: true) {
                        deleting = true
                    }
                }
                .settingsSectionRows()

                if deleting && transactions.contains(where: \.isTransferBetweenAccounts) {
                    detail("Both sides of any transfers will be deleted.")
                } else if !deleting && !dataController.transfersCollapsing(from: account, to: destination).isEmpty {
                    detail("Transfers that would start and end in \(destination.name) will be deleted.")
                }
            }

            if transactions.contains(where: { $0.recurringType > 0 }) {
                detail(LocalizedStringKey(deleting ? RepeatNote.repeatsStop : RepeatNote.repeatsContinue))
            }

            // Only after converting a goal or debt: nothing else sets a starting balance on an everyday account.
            if abs(account.startingBalance) >= 0.005 {
                let amount = BudgetFormatter.current.inCurrency(of: account).money(abs(account.startingBalance))
                detail(account.startingBalance < 0
                    ? "The \(amount) already owed on it is no longer counted."
                    : "The \(amount) that was already in it is no longer counted.")
            }

            ConfirmationDestructiveButton("Delete Account") {
                let fate: DeleteAccountFate = hasContents && deleting ? .delete : .move(to: destination)
                dismiss()
                withAnimation {
                    dataController.deleteAccount(account, fate: fate)
                }
            }
            ConfirmationCancelButton { dismiss() }
        }
    }

    private func message(count: Int, hasTemplates: Bool) -> LocalizedStringKey {
        if count == 0 {
            return hasTemplates ? "What should happen to this account’s Quick Add templates?" : "This action cannot be undone."
        }
        if hasTemplates {
            return "What should happen to this account’s transactions and Quick Add templates?"
        }
        return "This account has \(count) transactions. What should happen to them?"
    }

    private func detail(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.app(.footnote))
            .foregroundColor(Color.SubtitleText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var moveRow: some View {
        HStack(spacing: 12) {
            FateRow(title: "Move to", selected: !deleting, destructive: false) {
                deleting = false
            }

            Menu {
                ForEach(destinations) { choice in
                    Button {
                        moveTarget = choice
                        deleting = false
                    } label: {
                        Label(choice.name, systemImage: !deleting && choice == destination ? "checkmark" : AccountIcons.displayable(choice.symbol))
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    AccountIconView(symbol: destination.symbol)
                    Text(destination.name)
                        .font(.app(.subheadline, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(Color.SubtitleText)
                }
                .foregroundColor(Color.PrimaryText)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .glassBackground(in: Capsule(), tint: .glassTint)
                .contentShape(Capsule())
                .frame(maxWidth: 220, alignment: .trailing)
                .opacity(deleting ? 0.4 : 1)
            }
            .layoutPriority(1)
            .accessibilityLabel(Text("Move to"))
            .accessibilityValue(Text(destination.name))
        }
    }
}

/// In onboarding's narrower column on iPad, a List keeps a smaller margin at the end than at the start. This evens them.
private struct OnboardingListMargin: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *), isOn, UIDevice.current.userInterfaceIdiom == .pad {
            content.contentMargins(.trailing, .settingsPageInset, for: .scrollContent)
        } else {
            content
        }
    }
}
