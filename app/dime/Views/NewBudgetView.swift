//
//  NewBudgetView.swift
//  dime
//
//  Created by Rafael Soh on 15/7/23.
//

import CoreData
import Popovers
import SwiftUI

struct InstructionHeadings {
    let title: String
    let subtitle: String
}

private enum BudgetSentenceToken: Hashable {
    case amount, category, period, start, rollover
}

/// The alert shown before saving an edit that starts, stops or changes a budget's rollover.
private struct RolloverNotice: Identifiable {
    let id = UUID()
    let change: RolloverChange
    let title: String
    let message: String
    let confirm: String
    let isDestructive: Bool
}

private enum BudgetEditor: Hashable {
    case amount, category, accounts, start
}

struct BrandNewBudgetView: View {
    @Environment(\.managedObjectContext) var moc
    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) var dismiss

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var numberEntryType: Int = 1
    @AppStorage("keyboard", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var savedKeyboardHeight: Double = .init(UIScreen.main.bounds.height / 2.5)

    let overallBudgetCreated: Bool
    let toEditBudget: Budget?
    let toEditMainBudget: MainBudget?
    let toEditGroupBudget: GroupBudget?

    @State private var price: Double
    @State private var isEditingDecimal: Bool
    @State private var decimalValuesAssigned: AssignedDecimal

    @State private var isOverall: Bool
    @State private var selectedCategory: Category?
    /// A group, for a group budget. Picking a group clears the category, and the other way round.
    @State private var selectedGroup: CategoryGroup?
    @State private var timeFrame: BudgetTimeFrame
    @State private var chosenDayWeek: Int
    @State private var chosenDayMonth: Int
    @State private var chosenDayYear: Date

    @State private var activeEditor: BudgetEditor?
    @State private var showPeriodMenu = false
    @State private var showWeekdayMenu = false
    @State private var showStartDateSheet = false
    @State private var showRolloverMenu = false

    @State private var rollover: Bool
    @State private var rolloverNotice: RolloverNotice?

    /// Which accounts the budget counts. Only offered once there's an account besides Main.
    @State private var accountScope: AccountScope
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: Account.budgetablePredicate) private var accounts: FetchedResults<Account>
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""

    @State private var errorTokens: Set<BudgetSentenceToken> = []
    @State private var shake = false

    @ScaledMetric(relativeTo: .title) private var sentenceSize: CGFloat = 27

    private var sentenceFont: Font {
        .app(size: min(sentenceSize, 33), weight: .semibold)
    }

    private let editorAnimation = Animation.spring(response: 0.38, dampingFraction: 0.86)

    /// Room between the pinned bottom bar's top edge and what's in it, as wide as the side margins, so the sentence
    /// scrolling under the bar doesn't run into the keys or tiles.
    private let bottomBarTopPadding: CGFloat = 20

    var editMode: Bool {
        toEditBudget != nil || toEditMainBudget != nil || toEditGroupBudget != nil
    }

    var canChooseOverall: Bool {
        !editMode && !overallBudgetCreated
    }

    var canChooseCategory: Bool {
        toEditMainBudget == nil
    }

    var oneYearAgo: Date {
        Calendar.current.date(byAdding: .year, value: -1, to: Date.now)!
    }

    /// The keypad's box: the height the pad gives itself, so it fills the box and sits 20 under the bar's top and 15 over
    /// its bottom like the other pickers. The last keyboard's height, used before, could be taller than the pad and left
    /// it floating with extra space above and below.
    var editorHeight: CGFloat {
        KeyboardHeightCache.editorPadHeight(fallback: savedKeyboardHeight)
    }

    /// Small phones open the yearly calendar in a sheet instead of inline.
    var yearCalendarFitsInline: Bool {
        UIScreen.main.bounds.height >= 750
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    sentence

                    if let perDayHint {
                        Text(perDayHint)
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 20)
                .frame(minHeight: proxy.size.height)
                .padding(.horizontal, 20)
            }
            .budgetScrollBounceBasedOnSize()
            .bottomEditorGlass(activeEditor != nil)
        }
        .tabHeader {
            header
                .padding(.top, 20)
                .padding(.horizontal, 20)
        }
        .bottomBar {
            Group {
                if let activeEditor {
                    editor(activeEditor)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    primaryButton
                        .padding(.top, bottomBarTopPadding)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color.PrimaryBackground)
        .modifier(TransactionSheetPresentation())
        .animation(editorAnimation, value: activeEditor)
        .animation(.easeInOut(duration: 0.2), value: timeFrame)
        .diagnosedSheet("budgetStartDate", isPresented: $showStartDateSheet) {
            BudgetStartDateSheet(date: $chosenDayYear, range: oneYearAgo ... Date.now)
        }
        #if DEBUG
        .onAppear {
            // Accounts screenshots, removed before merging: `-accountsBudget picker` opens the accounts editor,
            // `categories` the category editor, `amount` the number pad.
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-accountsBudget"), index + 1 < arguments.count else { return }

            let opened: BudgetEditor?
            switch arguments[index + 1] {
            case "picker":
                opened = .accounts
            case "categories":
                opened = .category
            case "amount":
                opened = .amount
            default:
                opened = nil
            }

            if let opened {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    withAnimation(editorAnimation) {
                        activeEditor = opened
                    }
                }
            }
        }
        #endif
        .alert(rolloverNotice?.title ?? "", isPresented: Binding(get: { rolloverNotice != nil }, set: { if !$0 { rolloverNotice = nil } }), presenting: rolloverNotice) { notice in
            Button(notice.confirm, role: notice.isDestructive ? ButtonRole.destructive : nil) {
                save(rolloverChange: notice.change)
            }
            Button("Cancel", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
    }

    var header: some View {
        HStack {
            GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                dismiss()
            }
            .hiddenInSideBar()

            Spacer()
        }
        .frame(height: 44)
    }

    var primaryButton: some View {
        Button {
            submit()
        } label: {
            Text(editMode ? "Save" : "Create Budget")
                .font(.app(.headline))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
        }
        .whiteGlassButtonStyle()
    }

    // MARK: - Bottom editors

    /// The keypad keeps the keyboard's height; the tiles, the day grid and the calendar size themselves.
    private func editor(_ editor: BudgetEditor) -> some View {
        ZStack {
            switch editor {
            case .amount:
                NumberPad(
                    price: $price,
                    category: $selectedCategory,
                    isEditingDecimal: $isEditingDecimal,
                    decimalValuesAssigned: $decimalValuesAssigned
                ) {
                    commitAmount()
                }
                .frame(height: editorHeight)
                .padding(.top, bottomBarTopPadding)
                .transition(.opacity)
            case .category:
                BudgetCategoryGrid(
                    category: $selectedCategory,
                    group: $selectedGroup,
                    overall: canChooseOverall ? $isOverall : nil,
                    editing: toEditBudget,
                    editingGroupBudget: toEditGroupBudget
                ) {
                    advance(from: .category)
                }
                .padding(.top, bottomBarTopPadding)
                .padding(.bottom, 15)
                .transition(.opacity)
            case .accounts:
                BudgetAccountGrid(scope: $accountScope) {
                    advance(from: .accounts)
                }
                .padding(.top, bottomBarTopPadding)
                .padding(.bottom, 15)
                .transition(.opacity)
            case .start:
                startEditor
                    .transition(.opacity)
            }
        }
    }

    /// Weekly budgets pick their day from a menu on the token, so only monthly and yearly budgets have an editor here.
    /// The day cells and the weekday letters have 4pt of their own above them, so they're 4pt less down.
    @ViewBuilder var startEditor: some View {
        switch timeFrame {
        case .month:
            BudgetDayGrid(selection: $chosenDayMonth, title: dayTitle, onPick: finishStartEditorSoon)
                .padding(.top, bottomBarTopPadding - 4)
                .padding(.bottom, 15)
        case .year:
            GlassDatePicker(selection: $chosenDayYear, in: oneYearAgo ... Date.now, visibleWeeks: 5, onPick: finishStartEditorSoon)
                .padding(.top, bottomBarTopPadding - 4)
                .padding(.bottom, 15)
        case .day, .week:
            EmptyView()
        }
    }

    /// Leaves the choice on screen for a moment before the editor closes.
    func finishStartEditorSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard activeEditor == .start else { return }
            finishStartEditor()
        }
    }

    // MARK: - Sentence

    /// One sentence, with `{amount}` and the other tokens in the order this language uses.
    var sentencePattern: String {
        let hasStart = timeFrame != .day
        if !accounts.isEmpty && hasStart {
            return String(localized: "Spend at most {amount} on {category} from {accounts} every {period} starting {start} with {rollover}.")
        }
        if !accounts.isEmpty {
            return String(localized: "Spend at most {amount} on {category} from {accounts} every {period} with {rollover}.")
        }
        if hasStart {
            return String(localized: "Spend at most {amount} on {category} every {period} starting {start} with {rollover}.")
        }
        return String(localized: "Spend at most {amount} on {category} every {period} with {rollover}.")
    }

    var sentencePieces: [(text: String, token: String?)] {
        let tokens = ["amount", "category", "accounts", "period", "start", "rollover"]
        var pieces: [(text: String, token: String?)] = []
        var rest = sentencePattern[...]
        while let open = rest.range(of: "{") {
            let word = rest[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
            if !word.isEmpty {
                pieces.append((String(word), nil))
            }
            rest = rest[open.upperBound...]
            guard let close = rest.range(of: "}") else { break }
            let name = String(rest[..<close.lowerBound])
            if tokens.contains(name) {
                pieces.append(("", name))
            }
            rest = rest[close.upperBound...]
        }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty {
            pieces.append((String(tail), nil))
        }
        return pieces
    }

    @ViewBuilder
    func sentenceToken(_ name: String) -> some View {
        switch name {
        case "amount": amountToken
        case "category": categoryToken
        case "accounts": accountsToken
        case "period": periodToken
        case "start": startToken
        case "rollover": rolloverToken
        default: EmptyView()
        }
    }

    @ViewBuilder var sentence: some View {
        Group {
            if #available(iOS 16.0, *) {
                SentenceFlowLayout(spacing: 10, lineSpacing: 6) {
                    ForEach(Array(sentencePieces.enumerated()), id: \.offset) { _, piece in
                        if let token = piece.token {
                            sentenceToken(token)
                        } else {
                            lead(verbatim: piece.text)
                                .padding(.leading, sentencePunctuation(piece.text) ? -10 : 0)
                                .layoutValue(key: KeepWithNext.self, value: true)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(sentencePieces.enumerated()), id: \.offset) { _, piece in
                        if let token = piece.token {
                            sentenceToken(token)
                        } else {
                            lead(verbatim: piece.text)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    func sentencePunctuation(_ text: String) -> Bool {
        text.count <= 2 && text.rangeOfCharacter(from: .letters.union(.decimalDigits)) == nil
    }

    func lead(verbatim text: String) -> some View {
        Text(verbatim: text)
            .font(sentenceFont)
            .foregroundColor(Color.PrimaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    var amountToken: some View {
        let isFocused = activeEditor == .amount

        return SentenceTokenButton(
            text: amountText,
            font: sentenceFont,
            foreground: price == 0 && !isFocused ? Color.SubtitleText : Color.PrimaryText,
            tint: nil,
            isFocused: isFocused,
            isError: errorTokens.contains(.amount),
            shake: shake && errorTokens.contains(.amount),
            accessibilityLabel: Text("Amount") + Text(", ") + Text(amountText),
            clear: isFocused && (price != 0 || isEditingDecimal) ? clearAmount : nil
        ) {
            toggleEditor(.amount)
        }
    }

    var categoryToken: some View {
        let groupMembers = selectedGroup?.members(in: moc) ?? []
        let colour: Color? = isOverall ? nil : selectedGroup.map { $0.tint(members: groupMembers) } ?? selectedCategory.map { Color(hex: $0.wrappedColour) }
        let text: String
        if isOverall {
            text = String(localized: "everything")
        } else if let selectedGroup {
            text = selectedGroup.wrappedName
        } else if let selectedCategory {
            text = selectedCategory.wrappedEmoji + " " + selectedCategory.wrappedName
        } else {
            text = String(localized: "a category")
        }

        return SentenceTokenButton(
            text: text,
            font: sentenceFont,
            foreground: colour ?? (isOverall ? Color.PrimaryText : Color.SubtitleText),
            tint: colour,
            isFocused: activeEditor == .category,
            isError: errorTokens.contains(.category),
            shake: shake && errorTokens.contains(.category),
            accessibilityLabel: Text("Category") + Text(", ") + Text(text)
        ) {
            toggleEditor(.category)
        }
        .disabled(!canChooseCategory)
        .opacity(canChooseCategory ? 1 : 0.6)
    }

    /// "all accounts", "Card", "Card + Cash" or "3 accounts".
    var accountsText: String {
        guard let keys = accountScope.keys else {
            return String(localized: "all accounts")
        }

        let names = ([AccountChoice.main] + accounts.map(AccountChoice.account)).filter { keys.contains($0.key) }.map(\.name)

        switch names.count {
        case 0:
            return String(localized: "all accounts")
        case 1:
            return names[0]
        case 2:
            return names[0] + " + " + names[1]
        default:
            return String(localized: "\(names.count) accounts")
        }
    }

    var accountsToken: some View {
        SentenceTokenButton(
            text: accountsText,
            font: sentenceFont,
            foreground: Color.PrimaryText,
            tint: nil,
            isFocused: activeEditor == .accounts,
            isError: false,
            shake: false,
            accessibilityLabel: Text("Accounts") + Text(", ") + Text(accountsText)
        ) {
            toggleEditor(.accounts)
        }
        .accessibilityHint("Which accounts' spending counts towards this budget")
    }

    var periodToken: some View {
        SentenceTokenButton(
            text: periodText,
            font: sentenceFont,
            foreground: Color.PrimaryText,
            tint: nil,
            isFocused: false,
            isError: false,
            shake: false,
            accessibilityLabel: Text("Repeats every") + Text(" ") + Text(periodText)
        ) {
            closeEditor {
                showPeriodMenu = true
            }
        }
        .popover(present: $showPeriodMenu, attributes: { popoverAttributes(&$0, present: $showPeriodMenu) }) {
            GlassPopoverMenu {
                ForEach(BudgetTimeFrame.allCases, id: \.self) { frame in
                    GlassPopoverRow(LocalizedStringKey(frame.rawValue), isSelected: frame == timeFrame) {
                        selectTimeFrame(frame)
                    }
                }
            }
        }
    }

    var startToken: some View {
        SentenceTokenButton(
            text: startText,
            font: sentenceFont,
            foreground: Color.PrimaryText,
            tint: nil,
            isFocused: activeEditor == .start,
            isError: false,
            shake: false,
            accessibilityLabel: Text(String(localized: "Starting \(startText)"))
        ) {
            if timeFrame == .week {
                closeEditor {
                    showWeekdayMenu = true
                }
            } else if timeFrame == .year && !yearCalendarFitsInline {
                closeEditor {
                    showStartDateSheet = true
                }
            } else {
                toggleEditor(.start)
            }
        }
        .popover(present: $showWeekdayMenu, attributes: { weekdayMenuAttributes(&$0, present: $showWeekdayMenu) }) {
            GlassPopoverMenu {
                ForEach(orderedWeekdays, id: \.self) { weekday in
                    GlassPopoverRow(LocalizedStringKey(weekdaySymbol(weekday)), isSelected: weekday == chosenDayWeek) {
                        selectWeekday(weekday)
                    }
                }
            }
        }
    }

    var rolloverToken: some View {
        SentenceTokenButton(
            text: rolloverText(rollover),
            font: sentenceFont,
            foreground: rollover ? Color.PrimaryText : Color.SubtitleText,
            tint: nil,
            isFocused: false,
            isError: false,
            shake: false,
            accessibilityLabel: Text("Rollover") + Text(", ") + Text(rolloverText(rollover))
        ) {
            closeEditor {
                showRolloverMenu = true
            }
        }
        .accessibilityHint("Whether what's left, or overspent, carries into the next period")
        .popover(present: $showRolloverMenu, attributes: { popoverAttributes(&$0, present: $showRolloverMenu) }) {
            GlassPopoverMenu {
                ForEach([false, true], id: \.self) { value in
                    GlassPopoverRow(LocalizedStringKey(rolloverText(value)), isSelected: value == rollover) {
                        selectRollover(value)
                    }
                }
            }
        }
    }

    func rolloverText(_ value: Bool) -> String {
        value ? String(localized: "rollover") : String(localized: "no rollover")
    }

    func popoverAttributes(_ attributes: inout Popover.Attributes, present: Binding<Bool>) {
        attributes.position = .absolute(originAnchor: .bottom, popoverAnchor: .top)
        attributes.rubberBandingMode = .none
        attributes.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -8, right: 0)
        attributes.presentation.animation = .easeInOut(duration: 0.2)
        attributes.dismissal.animation = .easeInOut(duration: 0.3)
        attributes.dismissesOnTapOutside(present)
    }

    /// Seven rows don't fit under the last line of the sentence, so the weekday menu opens above its token.
    func weekdayMenuAttributes(_ attributes: inout Popover.Attributes, present: Binding<Bool>) {
        popoverAttributes(&attributes, present: present)
        attributes.position = .absolute(originAnchor: .top, popoverAnchor: .bottom)
        attributes.sourceFrameInset = UIEdgeInsets(top: -8, left: 0, bottom: 0, right: 0)
    }

    // MARK: - Token text

    var amountText: String {
        if activeEditor == .amount || price == 0 {
            return CurrencyLayout.of(currency).string(typedAmount)
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let fractionDigits = price.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        return formatter.string(from: NSNumber(value: price)) ?? CurrencyLayout.of(currency).string(typedAmount)
    }

    /// Digits as the user is typing them, with the locale's decimal separator and no grouping.
    func typedNumber(fractionDigits: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        return formatter.string(from: NSNumber(value: price)) ?? "0"
    }

    var typedAmount: String {
        if numberEntryType == 1 {
            return typedNumber(fractionDigits: 2)
        }
        let separator = Locale.current.decimalSeparator ?? "."
        if isEditingDecimal {
            switch decimalValuesAssigned {
            case .none:
                return typedNumber(fractionDigits: 0) + separator
            case .first:
                return typedNumber(fractionDigits: 1)
            case .second:
                return typedNumber(fractionDigits: 2)
            case .third:
                return typedNumber(fractionDigits: 3)
            }
        }
        return typedNumber(fractionDigits: 0)
    }

    var periodText: String {
        switch timeFrame {
        case .day:
            return String(localized: "day")
        case .week:
            return String(localized: "weekNewBudget")
        case .month:
            return String(localized: "monthNewBudget")
        case .year:
            return String(localized: "yearNewBudget")
        }
    }

    var startText: String {
        switch timeFrame {
        case .day:
            return ""
        case .week:
            return weekdaySymbol(chosenDayWeek)
        case .month:
            if chosenDayMonth == lastDayOfMonthStartDay {
                return lastDayOfMonthInSentence
            }
            return String(format: NSLocalizedString("the %@", comment: "Budget start day of month, e.g. the 1st"), ordinal(chosenDayMonth))
        case .year:
            return chosenDayYear.formatted(.dateTime.day().month(.abbreviated).year())
        }
    }

    var orderedWeekdays: [Int] {
        let setting = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstWeekday") ?? 0
        let first = (1 ... 7).contains(setting) ? setting : Calendar.current.firstWeekday
        return (0 ..< 7).map { (first - 1 + $0) % 7 + 1 }
    }

    func weekdaySymbol(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        return symbols[(weekday - 1 + symbols.count) % symbols.count]
    }

    /// "Last day of month", lower-cased to sit in the middle of the sentence.
    var lastDayOfMonthInSentence: String {
        let text = String(localized: "Last day of month")
        guard let first = text.first else { return text }
        return String(first).lowercased(with: Locale.current) + text.dropFirst()
    }

    /// A day of the grid as VoiceOver reads it.
    func dayTitle(_ day: Int) -> String {
        day == lastDayOfMonthStartDay ? String(localized: "Last day of month") : ordinal(day)
    }

    func ordinal(_ day: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }

    var perDayHint: String? {
        guard timeFrame != .day, price > 0 else { return nil }

        let average: Double
        switch timeFrame {
        case .day:
            return nil
        case .week:
            average = price / 7
        case .month:
            average = price / 30
        case .year:
            average = price / 365
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = average < 10 ? 2 : 0
        formatter.minimumFractionDigits = 0

        let value = formatter.string(from: NSNumber(value: average)) ?? ""
        return String(format: NSLocalizedString("≈ %@ a day", comment: "Budget per-day hint"), value)
    }

    // MARK: - Actions

    private func toggleEditor(_ editor: BudgetEditor) {
        withAnimation(editorAnimation) {
            activeEditor = activeEditor == editor ? nil : editor
        }
    }

    func closeEditor(then action: @escaping () -> Void) {
        if activeEditor != nil {
            withAnimation(editorAnimation) {
                activeEditor = nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
        } else {
            action()
        }
    }

    private func advance(from editor: BudgetEditor) {
        let next: BudgetEditor?
        if price == 0 && editor != .amount {
            next = .amount
        } else if !isOverall && selectedCategory == nil && canChooseCategory && editor != .category {
            next = .category
        } else {
            next = nil
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + (editor == .amount ? 0 : 0.25)) {
            guard activeEditor == editor else { return }
            withAnimation(editorAnimation) {
                activeEditor = next
            }
        }
    }

    func selectTimeFrame(_ frame: BudgetTimeFrame) {
        guard frame != timeFrame else {
            showPeriodMenu = false
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        timeFrame = frame

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            showPeriodMenu = false
        }
    }

    func selectWeekday(_ weekday: Int) {
        guard weekday != chosenDayWeek else {
            showWeekdayMenu = false
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        chosenDayWeek = weekday

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            showWeekdayMenu = false
        }
    }

    func selectRollover(_ value: Bool) {
        guard value != rollover else {
            showRolloverMenu = false
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        rollover = value

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            showRolloverMenu = false
        }
    }

    func finishStartEditor() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(editorAnimation) {
            activeEditor = nil
        }
    }

    func commitAmount() {
        if price == 0 {
            flagError(title: "Missing Amount", image: "centsign.circle", tokens: [.amount])
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        advance(from: .amount)
    }

    func clearAmount() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        price = 0
        isEditingDecimal = false
        decimalValuesAssigned = .none
    }

    private func flagError(title: String, image: String, tokens: Set<BudgetSentenceToken>) {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        Toasts.shared.showProblem(title, systemImage: image)

        withAnimation(.easeOut(duration: 0.2)) {
            errorTokens = tokens
        }
        withAnimation(.easeInOut(duration: 0.1).repeatCount(5)) {
            shake = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeInOut(duration: 0.1)) {
                shake = false
            }
            withAnimation(.easeOut(duration: 0.6)) {
                errorTokens = []
            }
        }
    }

    /// What this page edits, or the category picked on it, can be deleted while the page is open, most often
    /// by a change synced from another device. Linking a deleted category throws "Illegal attempt to establish
    /// a relationship ... between objects in different contexts". Flags it and returns true.
    private func flagDeletedMeanwhile() -> Bool {
        if toEditBudget?.isGone == true || toEditMainBudget?.isGone == true || toEditGroupBudget?.isGone == true {
            flagError(title: "Budget Was Deleted", image: "trash", tokens: [])
            return true
        }

        if let chosen = selectedGroup, chosen.isGone {
            selectedGroup = nil
            flagError(title: "Group Was Deleted", image: "folder", tokens: [.category])
            return true
        }

        if let chosen = selectedCategory, chosen.isGone {
            selectedCategory = nil
            flagError(title: "Category Was Deleted", image: "tray", tokens: [.category])
            return true
        }

        return false
    }

    func submit() {
        if flagDeletedMeanwhile() {
            return
        }

        let missingCategory = !isOverall && selectedCategory == nil && selectedGroup == nil

        if price == 0 && missingCategory {
            flagError(title: "Incomplete Entry", image: "questionmark.app", tokens: [.amount, .category])
            return
        } else if price == 0 {
            flagError(title: "Missing Amount", image: "centsign.circle", tokens: [.amount])
            withAnimation(editorAnimation) {
                activeEditor = .amount
            }
            return
        } else if missingCategory {
            flagError(title: "Missing Category", image: "tray", tokens: [.category])
            withAnimation(editorAnimation) {
                activeEditor = .category
            }
            return
        }

        let change = pendingRolloverChange
        if let notice = notice(for: change) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            rolloverNotice = notice
            return
        }

        save(rolloverChange: change)
    }

    /// The budget being edited, if any.
    var editedBudget: RolloverBudget? {
        if let toEditBudget {
            return toEditBudget
        }
        if let toEditGroupBudget {
            return toEditGroupBudget
        }
        return toEditMainBudget
    }

    /// The first day of the period the edited budget is in now, before any changes.
    var originalCurrentStart: Date? {
        guard let budget = editedBudget else { return nil }
        return BudgetPeriod(type: Int(budget.type), start: budget.startDate ?? Date.now).current.start
    }

    /// The first day of the current period with the chosen settings.
    var newCurrentStart: Date {
        BudgetPeriod(type: budgetTypeInteger(timeFrame), start: computedStartDate()).current.start
    }

    private var pendingRolloverChange: RolloverChange {
        guard let budget = editedBudget else {
            return rollover ? .start : .unchanged
        }

        return RolloverChange.make(
            wasEnabled: budget.rolloverEnabled,
            isEnabled: rollover,
            isNew: false,
            typeChanged: Int(budget.type) != budgetTypeInteger(timeFrame),
            // Counting other accounts changes what was spent before, like another category would.
            categoryChanged: (toEditBudget != nil && toEditBudget?.category != selectedCategory) || (toEditGroupBudget != nil && toEditGroupBudget?.group != selectedGroup) || accountsChanged,
            amountChanged: budget.amount != price,
            startChanged: originalCurrentStart != newCurrentStart
        )
    }

    /// Whether the edited budget will count other accounts than it does now.
    var accountsChanged: Bool {
        guard let budget = editedBudget else { return false }
        return Self.resolvedScope(of: budget) != savedAccountScope
    }

    /// The scope as picked, except that every account picked is saved as all of them, so accounts added later count too.
    var savedAccountScope: AccountScope {
        guard let keys = accountScope.keys else { return .all }
        let everyKey = Set(([AccountChoice.main] + accounts.map(AccountChoice.account)).map(\.key))
        return everyKey.isSubset(of: keys) ? .all : accountScope
    }

    static func resolvedScope(of budget: RolloverBudget) -> AccountScope {
        guard let context = budget.managedObjectContext else { return budget.countedAccounts }
        return budget.countedAccounts.resolved(existingAccountKeys: AccountScope.accountKeys(in: context))
    }

    /// What has rolled into the edited budget's current period so far, under its saved settings.
    var currentCarry: Double {
        guard let budget = editedBudget, let start = originalCurrentStart else { return 0 }
        if let toEditGroupBudget {
            // Its group can go on another device. Never fall through to a scope that counts all spending.
            guard let group = toEditGroupBudget.group else { return 0 }
            let members = group.members(in: moc)
            return dataController.rolloverCarryIn(for: budget, scope: .members(members), at: start) ?? 0
        }
        return dataController.rolloverCarryIn(for: budget, category: toEditBudget?.category, at: start) ?? 0
    }

    /// "$42 left over" or "$18 overspend".
    func carryPhrase(_ carry: Double) -> String {
        let money = BudgetFormatter.current.money(carry)
        return carry < 0 ? String(localized: "\(money) overspend") : String(localized: "\(money) left over")
    }

    /// New budgets need no alert; edits explain what will happen to rollover, unless nothing carried would be lost or moved.
    private func notice(for change: RolloverChange) -> RolloverNotice? {
        guard let budget = editedBudget else { return nil }
        let carry = currentCarry
        let hasCarry = abs(carry) >= 0.005
        // Rollover that began this period has nothing earlier to keep or lose.
        let startedThisPeriod = (budget.rolloverAnchor ?? .distantPast) >= (originalCurrentStart ?? .distantFuture)

        switch change {
        case .unchanged:
            return nil
        case .start:
            return RolloverNotice(
                change: change,
                title: String(localized: "Rollover starts this period"),
                message: String(localized: "What's left at the end of this period, or overspent, carries into the next one. Earlier periods aren't counted."),
                confirm: String(localized: "Turn On Rollover"),
                isDestructive: false
            )
        case .stop:
            return RolloverNotice(
                change: change,
                title: String(localized: "Turn off rollover?"),
                message: hasCarry
                    ? String(localized: "The \(carryPhrase(carry)) from earlier periods will be cleared. Turning rollover back on starts fresh.")
                    : String(localized: "Leftovers will stop carrying over. Turning rollover back on starts fresh."),
                confirm: String(localized: "Turn Off"),
                isDestructive: true
            )
        case .reset:
            guard hasCarry || !startedThisPeriod else { return nil }
            let typeChanged = Int(budget.type) != budgetTypeInteger(timeFrame)
            let message: String
            let categoryChanged = (toEditBudget != nil && toEditBudget?.category != selectedCategory) || (toEditGroupBudget != nil && toEditGroupBudget?.group != selectedGroup)
            if hasCarry {
                if typeChanged {
                    message = String(localized: "Changing how often this budget repeats clears the \(carryPhrase(carry)) from earlier periods. Rollover starts again from this period.")
                } else if categoryChanged {
                    message = String(localized: "Changing the category clears the \(carryPhrase(carry)) from earlier periods. Rollover starts again from this period.")
                } else {
                    message = String(localized: "Changing which accounts count clears the \(carryPhrase(carry)) from earlier periods. Rollover starts again from this period.")
                }
            } else {
                if typeChanged {
                    message = String(localized: "Changing how often this budget repeats restarts rollover from this period.")
                } else if categoryChanged {
                    message = String(localized: "Changing the category restarts rollover from this period.")
                } else {
                    message = String(localized: "Changing which accounts count restarts rollover from this period.")
                }
            }
            return RolloverNotice(
                change: change,
                title: String(localized: "Reset rollover?"),
                message: message,
                confirm: String(localized: "Save"),
                isDestructive: true
            )
        case .lockIn:
            guard hasCarry || !startedThisPeriod else { return nil }
            let amountChanged = budget.amount != price
            let startChanged = originalCurrentStart != newCurrentStart
            let first: String
            if amountChanged && startChanged {
                first = String(localized: "Your changes apply from this period on, and earlier periods keep their old settings.")
            } else if amountChanged {
                first = String(localized: "The new amount applies from this period on, and earlier periods keep the old one.")
            } else {
                first = String(localized: "The new reset day applies from this period on, and earlier periods keep the old one.")
            }
            let second = hasCarry ? " " + String(localized: "The \(carryPhrase(carry)) from earlier periods is kept.") : ""
            return RolloverNotice(
                change: change,
                title: String(localized: "Apply from this period?"),
                message: first + second,
                confirm: String(localized: "Save"),
                isDestructive: false
            )
        }
    }

    func save(rolloverChange change: RolloverChange) {
        // The rollover notice can stay up long enough for sync to delete either.
        if flagDeletedMeanwhile() {
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // Worked out under the saved settings, before they change.
        let carry = change == .lockIn ? currentCarry : 0
        let budgetType = Int16(budgetTypeInteger(timeFrame))
        let startDate = computedStartDate()
        let currentStart = newCurrentStart
        var created: NSManagedObject?

        if let budget = toEditBudget {
            budget.category = selectedCategory
            budget.startDate = startDate
            budget.amount = price
            budget.type = budgetType
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: carry)
        } else if let budget = toEditGroupBudget {
            if let group = selectedGroup, budget.group != group, group.budget == nil {
                budget.group = group
            }
            budget.startDate = startDate
            budget.amount = price
            budget.type = budgetType
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: carry)
        } else if let budget = toEditMainBudget {
            budget.startDate = startDate
            budget.amount = price
            budget.type = budgetType
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: carry)
        } else if !isOverall, let group = selectedGroup, group.budget == nil {
            let budget = CategoryGroupEditor(context: moc).makeBudget(for: group, amount: price, type: budgetType, startDate: startDate, accountScope: nil)
            created = budget
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: 0)
        } else if !isOverall, selectedGroup != nil {
            // Another device gave the group a budget while this page was open.
            flagError(title: "Group Already Has a Budget", image: "folder", tokens: [.category])
            return
        } else if isOverall {
            guard !overallBudgetCreated else {
                dismiss()
                return
            }

            let budget = MainBudget(context: moc)
            created = budget
            budget.startDate = startDate
            budget.amount = price
            budget.type = budgetType
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: 0)
        } else if let category = selectedCategory, category.budget == nil {
            let budget = Budget(context: moc)
            created = budget
            budget.category = category
            budget.startDate = startDate
            budget.amount = price
            budget.dateCreated = Date.now
            budget.type = budgetType
            budget.id = UUID()
            budget.countedAccounts = savedAccountScope
            change.apply(to: budget, currentStart: currentStart, carry: 0)
        }

        dataController.save()
        if let created, !created.isInserted { ReviewEngagement.record(.budget) }
        dismiss()
    }

    func computedStartDate() -> Date {
        let today = Calendar.current.startOfDay(for: Date.now)

        switch timeFrame {
        case .day:
            return today
        case .week:
            let calendar = Calendar.current
            let daysSinceStart = (calendar.component(.weekday, from: today) - chosenDayWeek + 7) % 7
            return calendar.date(byAdding: .day, value: -daysSinceStart, to: today)!
        case .month:
            // The chosen day this month, or last month's if it hasn't come yet. The last day of the month is
            // each month's own: 30 Nov, 31 Dec, 28 Feb.
            return calculateStartOfMonthPeriod(earliestDate: today, startOfMonthDay: chosenDayMonth)
        case .year:
            return Calendar.current.startOfDay(for: chosenDayYear)
        }
    }

    func budgetTypeInteger(_ frame: BudgetTimeFrame) -> Int {
        switch frame {
        case .day:
            return 1
        case .week:
            return 2
        case .month:
            return 3
        case .year:
            return 4
        }
    }

    // MARK: - Init

    init(overallBudgetCreated: Bool, toEditBudget: Budget? = nil, toEditMainBudget: MainBudget? = nil, toEditGroupBudget: GroupBudget? = nil) {
        self.overallBudgetCreated = overallBudgetCreated
        self.toEditBudget = toEditBudget
        self.toEditMainBudget = toEditMainBudget
        self.toEditGroupBudget = toEditGroupBudget

        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let firstWeekday = defaults?.integer(forKey: "firstWeekday") ?? 0
        let firstDayOfMonth = defaults?.integer(forKey: "firstDayOfMonth") ?? 0
        let numberEntryType = defaults?.object(forKey: "numberEntryType") as? Int ?? 1

        var amount: Double = 0
        var frame = BudgetTimeFrame.month
        var weekday = (1 ... 7).contains(firstWeekday) ? firstWeekday : 1
        // The start of month: the 1st to the 28th, or the last day of the month.
        var monthDay = firstDayOfMonth == lastDayOfMonthStartDay ? lastDayOfMonthStartDay : min(max(firstDayOfMonth, 1), 28)
        var yearDate = Date.now
        var storedType: Int16?
        var storedStart: Date?

        if let budget = toEditBudget {
            amount = budget.amount
            storedType = budget.type
            storedStart = budget.startDate
        } else if let budget = toEditMainBudget {
            amount = budget.amount
            storedType = budget.type
            storedStart = budget.startDate
        } else if let budget = toEditGroupBudget {
            amount = budget.amount
            storedType = budget.type
            storedStart = budget.startDate
        }

        if let storedType {
            switch storedType {
            case 1:
                frame = .day
            case 2:
                frame = .week
            case 4:
                frame = .year
            default:
                frame = .month
            }

            if let storedStart {
                switch frame {
                case .week:
                    weekday = Calendar.current.component(.weekday, from: storedStart)
                case .month:
                    monthDay = monthlyBudgetStartsOnLastDay(storedStart) ? lastDayOfMonthStartDay : min(Calendar.current.component(.day, from: storedStart), 28)
                case .year:
                    yearDate = storedStart
                case .day:
                    break
                }
            }
        }

        let hasDecimals = amount.truncatingRemainder(dividingBy: 1) > 0 && numberEntryType == 2

        _price = State(initialValue: amount)
        _isEditingDecimal = State(initialValue: hasDecimals)
        _decimalValuesAssigned = State(initialValue: hasDecimals ? .second : .none)
        _isOverall = State(initialValue: toEditMainBudget != nil)
        _selectedCategory = State(initialValue: toEditBudget?.category)
        _selectedGroup = State(initialValue: toEditGroupBudget?.group)
        _timeFrame = State(initialValue: frame)
        _chosenDayWeek = State(initialValue: weekday)
        _chosenDayMonth = State(initialValue: monthDay)
        _chosenDayYear = State(initialValue: yearDate)
        _activeEditor = State(initialValue: toEditBudget == nil && toEditMainBudget == nil && toEditGroupBudget == nil ? .amount : nil)
        _rollover = State(initialValue: toEditBudget?.rolloverEnabled ?? toEditMainBudget?.rolloverEnabled ?? toEditGroupBudget?.rolloverEnabled ?? false)

        if let budget = toEditBudget {
            _accountScope = State(initialValue: Self.resolvedScope(of: budget))
        } else if let budget = toEditGroupBudget {
            _accountScope = State(initialValue: Self.resolvedScope(of: budget))
        } else if let budget = toEditMainBudget {
            _accountScope = State(initialValue: Self.resolvedScope(of: budget))
        } else {
            _accountScope = State(initialValue: .all)
        }
    }
}

// MARK: - Sentence token

struct SentenceTokenButton: View {
    let text: String
    let font: Font
    let foreground: Color
    let tint: Color?
    let isFocused: Bool
    let isError: Bool
    let shake: Bool
    let accessibilityLabel: Text
    var clear: (() -> Void)?
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = Capsule()
        let accent = isError ? Color.AlertRed : tint

        HStack(spacing: 0) {
            Button(action: action) {
                Text(text)
                    .font(font)
                    .foregroundColor(isError ? Color.AlertRed : foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 14)
                    .padding(.trailing, clear == nil ? 14 : 6)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(isFocused ? .isSelected : [])

            if let clear {
                Button(action: clear) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.app(size: 22, weight: .semibold))
                        .foregroundColor(Color.SubtitleText)
                        .frame(width: 38)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .accessibilityLabel("Clear Amount")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(shape.fill((accent ?? .clear).opacity(isFocused ? 0.22 : 0.12)))
        .glassBackground(
            in: shape,
            tint: accent?.opacity(isFocused ? 0.35 : 0.25) ?? Color.glassTint,
            interactive: isEnabled,
            fallback: accent?.opacity(0.25) ?? Color.SecondaryBackground
        )
        .overlay(shape.strokeBorder(accent ?? Color.SubtitleText, lineWidth: 2).opacity(isFocused ? 1 : 0))
        .padding(.vertical, 2)
        .offset(x: shake ? -5 : 0)
    }
}

// MARK: - Wrapping sentence layout

@available(iOS 16.0, *)
struct KeepWithNext: LayoutValueKey {
    static let defaultValue = false
}

/// Lays out words and tokens like wrapping text. A subview marked `KeepWithNext` moves to the next line
/// together with the following subview, so a lead word ("on", "every") never ends a line without its token.
@available(iOS 16.0, *)
struct SentenceFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private struct Line {
        var items: [(index: Int, width: CGFloat)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let lines = arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        let width = proposal.width ?? lines.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY

        for line in arrange(maxWidth: bounds.width, subviews: subviews) {
            var x = bounds.minX

            for item in line.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + line.height / 2),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: item.width, height: nil)
                )
                x += item.width + spacing
            }

            y += line.height + lineSpacing
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> [Line] {
        let sizes: [CGSize] = subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            return ideal.width <= maxWidth ? ideal : subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }

        var groups: [[Int]] = []
        var pending: [Int] = []
        for index in subviews.indices {
            pending.append(index)
            if !subviews[index][KeepWithNext.self] {
                groups.append(pending)
                pending = []
            }
        }
        if !pending.isEmpty {
            groups.append(pending)
        }

        var lines: [Line] = []
        var line = Line()

        func append(_ index: Int) {
            let width = min(sizes[index].width, maxWidth)
            if !line.items.isEmpty && line.width + spacing + width > maxWidth {
                lines.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + width
            line.height = max(line.height, sizes[index].height)
            line.items.append((index, width))
        }

        for group in groups {
            let groupWidth = group.reduce(0) { $0 + min(sizes[$1].width, maxWidth) } + spacing * CGFloat(group.count - 1)
            if !line.items.isEmpty && groupWidth <= maxWidth && line.width + spacing + groupWidth > maxWidth {
                lines.append(line)
                line = Line()
            }
            group.forEach(append)
        }

        if !line.items.isEmpty {
            lines.append(line)
        }

        return lines
    }
}

// MARK: - Bottom editors

private struct BudgetCategoryGrid: View {
    @Binding var category: Category?
    @Binding var group: CategoryGroup?
    let overall: Binding<Bool>?
    /// Editing a category budget offers categories only, and a group budget groups only: a budget can't turn
    /// from one into the other.
    let offersCategories: Bool
    let offersGroups: Bool
    let editingGroupBudget: GroupBudget?
    let onSelect: () -> Void

    @FetchRequest private var categories: FetchedResults<Category>
    @FetchRequest private var allCategories: FetchedResults<Category>
    @FetchRequest private var groups: FetchedResults<CategoryGroup>
    @FetchRequest(sortDescriptors: []) private var memberships: FetchedResults<GroupMembership>
    @State private var showNewCategory = false

    /// Groups that can take a budget: those without one, plus the one being edited.
    private var resolved: CategoryGroups.Resolved {
        CategoryGroups.resolve(groups: Array(groups), categories: Array(allCategories), memberships: Array(memberships), income: false)
    }

    private var pickedGroup: Binding<CategoryGroup?> {
        Binding {
            group
        } set: { newValue in
            group = newValue
            if newValue != nil {
                category = nil
                overall?.wrappedValue = false
            }
        }
    }

    private var pickedCategory: Binding<Category?> {
        Binding {
            category
        } set: { newValue in
            category = newValue
            if newValue != nil { group = nil }
        }
    }

    var body: some View {
        let resolved = resolved
        let groupTiles = offersGroups ? resolved.groups.filter { $0.budget == nil || $0.budget == editingGroupBudget } : []

        Group {
            // Groups are still offered when every category has a budget of its own.
            if categories.isEmpty && overall == nil && groupTiles.isEmpty {
                VStack(spacing: 16) {
                    Text("no_expense_categories")
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .multilineTextAlignment(.center)

                    NewCategoryCapsule {
                        showNewCategory = true
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                let shownCategories = offersCategories ? Array(categories) : []
                let rows = PickerTiles.scrollingRows(selectableCount: shownCategories.count + groupTiles.count + (overall == nil ? 0 : 1))

                BudgetTileStrip(rows: rows) {
                    CategoryTileGrid(categories: shownCategories, category: pickedCategory, overall: overall, rows: rows, groupTiles: groupTiles, groupMembers: { resolved.members(of: $0) }, pickedGroup: pickedGroup, onAdd: offersCategories ? {
                        showNewCategory = true
                    } : nil, onSelect: onSelect)
                }
            }
        }
        .diagnosedSheet("budgetNewCategory", isPresented: $showNewCategory) {
            CategoryView(mode: .transaction, income: false)
        }
    }

    init(category: Binding<Category?>, group: Binding<CategoryGroup?>, overall: Binding<Bool>?, editing budget: Budget?, editingGroupBudget: GroupBudget?, onSelect: @escaping () -> Void) {
        _category = category
        _group = group
        self.overall = overall
        self.onSelect = onSelect
        self.editingGroupBudget = editingGroupBudget
        offersCategories = editingGroupBudget == nil
        offersGroups = budget == nil
        _categories = FetchRequest<Category>(
            sortDescriptors: [SortDescriptor(\.order)],
            predicate: Category.budgetablePredicate(editing: budget)
        )
        _allCategories = FetchRequest<Category>(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", false))
        _groups = FetchRequest<CategoryGroup>(sortDescriptors: [], predicate: NSPredicate(format: "income = %d", false))
    }
}

/// The accounts editor: All Accounts, then Main and each account, as tiles like the category editor's.
/// Accounts add to or come out of the budget's scope as they're tapped, so the editor stays open for more;
/// All Accounts picks everything and moves on, like Everything does for categories.
/// Picked tiles invert rather than take the category tiles' outline, since they're all one neutral colour.
private struct BudgetAccountGrid: View {
    @Binding var scope: AccountScope
    let onSelectAll: () -> Void

    @ObservedObject var dataController = DataController.shared
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: Account.budgetablePredicate) private var accounts: FetchedResults<Account>
    // Read so renaming Main, or changing its icon, redraws its tile.
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainSymbol = ""

    @State private var showNewAccount = false

    var choices: [AccountChoice] {
        [.main] + accounts.map(AccountChoice.account)
    }

    var body: some View {
        let rows = PickerTiles.scrollingRows(selectableCount: choices.count + 1)

        BudgetTileStrip(rows: rows) {
            PickerTiles.strip(rows: rows) {
                allTile

                ForEach(choices) { choice in
                    accountTile(choice)
                }

                NewPickerTile(accessibilityLabel: Text("New Account")) {
                    showNewAccount = true
                }
            }
        }
        .diagnosedSheet("budgetNewAccount", isPresented: $showNewAccount) {
            AccountEditorSheet(target: .new) { created in
                // A scope of every account counts the new one already.
                if let keys = scope.keys {
                    scope = AccountScope(keys: keys.union([created.key]))
                }
            }
            .environmentObject(dataController)
        }
    }

    var allTile: some View {
        let isSelected = scope.isAll

        return PickerTile(Text("All Accounts"), tint: Color.PrimaryText, fill: 0.08, isSelected: isSelected, invertsWhenSelected: true) {
            withAnimation(.easeOut(duration: 0.15)) {
                scope = .all
            }
            onSelectAll()
        } icon: {
            Image(systemName: "rectangle.stack")
                .font(.app(.title2))
                .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
        }
    }

    func accountTile(_ choice: AccountChoice) -> some View {
        let isSelected = !scope.isAll && scope.includes(choice)

        return PickerTile(Text(choice.name), tint: Color.PrimaryText, fill: 0.08, isSelected: isSelected, invertsWhenSelected: true) {
            toggle(choice)
        } icon: {
            AccountIconView(symbol: choice.symbol)
                .font(.app(.title2))
                .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
        }
    }

    /// Picks stay as tapped: picking every account doesn't jump to All Accounts, and the last picked account
    /// can't be unpicked, since a budget counts at least one. All Accounts is a tap of its own.
    func toggle(_ choice: AccountChoice) {
        var keys = scope.keys ?? []
        if keys.contains(choice.key) {
            guard keys.count > 1 else { return }
            keys.remove(choice.key)
        } else {
            keys.insert(choice.key)
        }

        withAnimation(.easeOut(duration: 0.15)) {
            scope = AccountScope(keys: keys)
        }
    }
}

/// A sideways-scrolling strip of tiles that runs to the screen's edges, past the page's 20pt margins.
private struct BudgetTileStrip<Content: View>: View {
    let rows: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content()
                .padding(.horizontal, 20)
        }
        .frame(height: PickerTiles.scrollingHeight(rows: rows))
        .padding(.horizontal, -20)
    }
}

/// The start-day editor for monthly budgets: the days 1 to 28 as plain numerals, with one filled circle on the chosen day,
/// then the last day of the month. The days stop at the 28th because not every month has later days; the last day is
/// each month's own.
struct BudgetDayGrid: View {
    @Binding var selection: Int
    let title: (Int) -> String
    let onPick: () -> Void
    var offersLastDay = true

    /// Only the days 1 to 28, for reminders, which can't be kept on the last day of the month.
    func withoutLastDay() -> BudgetDayGrid {
        var grid = self
        grid.offersLastDay = false
        return grid
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0 ..< 4, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(1 ... 7, id: \.self) { column in
                        cell(row * 7 + column)
                    }
                }
            }

            if offersLastDay {
                lastDayCell
            }
        }
    }

    var lastDayCell: some View {
        let isSelected = selection == lastDayOfMonthStartDay

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selection = lastDayOfMonthStartDay
            onPick()
        } label: {
            Text("Last day of month")
                .font(.app(size: 17, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
                .padding(.horizontal, 16)
                .frame(height: 42)
                .background {
                    Capsule()
                        .fill(Color.DarkBackground)
                        .opacity(isSelected ? 1 : 0)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(lastDayOfMonthStartDay))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func cell(_ day: Int) -> some View {
        let isSelected = day == selection

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selection = day
            onPick()
        } label: {
            Text("\(day)")
                .font(.app(size: 20, weight: isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background {
                    Circle()
                        .fill(Color.DarkBackground)
                        .frame(width: 42, height: 42)
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(day))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A calendar in a sheet, for phones too small to show it under a sentence: a budget's start date, or a goal's deadline.
struct BudgetStartDateSheet: View {
    @Binding var date: Date
    let range: ClosedRange<Date>
    var title: LocalizedStringKey = "Start Date"

    @Environment(\.dismiss) var dismiss
    @State private var contentHeight: CGFloat = 0

    init(date: Binding<Date>, range: ClosedRange<Date>, title: LocalizedStringKey = "Start Date") {
        _date = date
        self.range = range
        self.title = title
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
    var detents: Set<PresentationDetent> {
        if contentHeight == 0 {
            return [.height(480)]
        } else if contentHeight > UIScreen.main.bounds.height * 0.9 {
            return [.large]
        } else {
            return [.height(contentHeight)]
        }
    }

    var content: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                GlassIconButton(
                    systemName: "checkmark",
                    accessibilityLabel: "Done",
                    foreground: Color.LightIcon,
                    tint: Color.DarkBackground,
                    fallback: Color.DarkBackground
                ) {
                    dismiss()
                }
                .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: title)
            }

            GlassDatePicker(selection: $date, in: range) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    dismiss()
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: BudgetStartDateSheetHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(BudgetStartDateSheetHeightKey.self) { height in
            contentHeight = height
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            SideBarConfirmItem(title: "Done") { dismiss() }
        }
    }
}

private struct BudgetStartDateSheetHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    @ViewBuilder func budgetScrollBounceBasedOnSize() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }
}
