//
//  TransactionView.swift
//  xpenz
//
//  Created by Rafael Soh on 14/5/22.
//

import Combine
import CoreData
import Foundation
import Popovers
import SwiftUI

/// The note's text field, with its tags in blue. A UIKit field because SwiftUI's can't colour part of what it holds.
struct NoteField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    /// How long the note's words can be. Its tags are on top.
    let characterLimit: Int

    static let textColour = UIColor(named: "PrimaryText") ?? .label

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField(frame: .zero)
        // The size comes from the text it's laid over. A longer note scrolls inside it.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .vertical)
        // Dime suggests notes of its own above the field. The system's autocorrection made the keyboard wait for its
        // candidates when closing, freezing the page for seconds (DIME-IOS-33).
        field.autocorrectionType = .no
        // Spell checking follows autocorrection unless it's set itself, so it went too (#272). Underlining
        // misspellings asks nothing of the keyboard's suggestions.
        field.spellCheckingType = .yes
        field.returnKeyType = .done
        field.textColor = Self.textColour
        field.attributedPlaceholder = NSAttributedString(
            string: String(localized: "Note"),
            attributes: [.foregroundColor: UIColor(Color.SubtitleText.opacity(0.6))]
        )
        field.accessibilityLabel = String(localized: "Note")
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self

        let size = UIFont.getBodyFontSize(dynamicTypeSize: context.environment.dynamicTypeSize)
        if context.coordinator.fontSize != size {
            context.coordinator.fontSize = size
            field.font = .rounded(ofSize: size, weight: .medium)
            Self.colourTags(in: field, always: true)
        }

        // Not while a keyboard is composing, such as a Japanese one: that would end it.
        if field.markedTextRange == nil {
            if field.text != text {
                field.text = text
                Self.colourTags(in: field, always: true)
            }
            context.coordinator.synced = text
        }

        if focused != field.isFirstResponder {
            // After this update, since the field reports back when its focus changes.
            DispatchQueue.main.async { [weak field, coordinator = context.coordinator] in
                guard let field, field.window != nil, coordinator.parent.focused != field.isFirstResponder else { return }
                if coordinator.parent.focused {
                    field.becomeFirstResponder()
                } else {
                    field.resignFirstResponder()
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Colours the tags and nothing else. Left alone when it's already right, as it is for most letters typed.
    static func colourTags(in field: UITextField, always: Bool = false) {
        guard field.markedTextRange == nil else { return }
        let note = field.text ?? ""

        var attributes = field.defaultTextAttributes
        attributes[.foregroundColor] = textColour
        if let font = field.font { attributes[.font] = font }
        let coloured = NSMutableAttributedString(string: note, attributes: attributes)
        for range in NoteTags.typedRanges(in: note) {
            coloured.addAttribute(.foregroundColor, value: UIColor.noteTag, range: NSRange(range, in: note))
        }

        guard always || colours(of: field.attributedText) != colours(of: coloured) else { return }
        // Setting the text moves the caret to the end.
        let selection = field.selectedTextRange
        field.attributedText = coloured
        field.selectedTextRange = selection
    }

    /// Each stretch of one colour, joined up, to compare.
    private static func colours(of text: NSAttributedString?) -> [NSRange: UIColor] {
        guard let text else { return [:] }
        var colours: [NSRange: UIColor] = [:]
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            colours[range] = value as? UIColor
        }
        return colours
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NoteField
        var fontSize: CGFloat?
        /// The note the field and `parent.text` last agreed on.
        var synced: String

        init(parent: NoteField) {
            self.parent = parent
            synced = parent.text
        }

        @objc func textChanged(_ field: UITextField) {
            if field.markedTextRange == nil {
                let typed = field.text ?? ""
                let limited = NoteTags.limited(typed, to: parent.characterLimit)
                if limited != typed {
                    let caret = field.selectedTextRange
                    field.text = limited
                    field.selectedTextRange = caret
                }
                NoteField.colourTags(in: field)
            }

            let note = field.text ?? ""
            synced = note
            if parent.text != note {
                parent.text = note
            }
        }

        func textFieldDidBeginEditing(_: UITextField) {
            if !parent.focused { parent.focused = true }
        }

        // Text committed from a composing keyboard arrives here at the latest.
        func textFieldDidEndEditing(_ field: UITextField) {
            // A suggestion just picked sets the note and closes the keyboard before the field has caught up.
            if parent.text == synced {
                textChanged(field)
            }
            if parent.focused { parent.focused = false }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return false
        }
    }
}

struct TransactionView: View {
    @ObservedObject var dataController = DataController.shared
    // Not the environment's context: a sheet SwiftUI shows without its environment would get an empty one.
    private var moc: NSManagedObjectContext {
        dataController.container.viewContext
    }
    @Environment(\.dismiss) var dismiss

    @Environment(\.colorScheme) var colorScheme

    @State private var note = ""
    @State var category: Category?
    /// The category the page opened with, so saving only changes it when the user did.
    @State private var openedCategory: Category?
    @State private var date = Date.now
    @State private var repeatType = 0
    @State private var repeatCoefficient = 1
    /// The last moment a repeat can log a payment, or nil when it goes on.
    @State private var repeatEnd: Date?
    @State var income = false

    var transactionTypeString: String {
        if income {
            return "Income"
        } else {
            return "Expense"
        }
    }

    @State var showCategorySheet = false

    // accounts and transfers
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accountObjects: FetchedResults<Account>
    /// Redraws account names and icons when Main is renamed or given another icon.
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountSymbol = ""
    /// The account an expense or income goes into, or where a transfer comes from.
    @State private var account: AccountChoice = .main
    @State private var isTransfer = false
    /// Where a transfer goes.
    @State private var transferTo: AccountChoice?
    @State private var accountPicker: AccountPickerTarget?

    enum AccountPickerTarget: String, Identifiable {
        case account, from, to

        var id: String { rawValue }
    }

    /// Every entry shows its account, Main included, so accounts are there to find before there's a second one.
    /// A transfer needs two, so Transfer only shows once there's an account besides Main, or when editing one.
    var allowsTransfer: Bool {
        (!accountObjects.isEmpty || toEdit?.isTransfer == true) && !isTemplate
    }

    var kindSelection: Binding<EntryKind> {
        Binding {
            isTransfer ? .transfer : (income ? .income : .expense)
        } set: { kind in
            let becomesTransfer = kind == .transfer

            if becomesTransfer && !isTransfer {
                // A transfer goes somewhere other than where it comes from. It can repeat, such as saving
                // towards a goal or paying off a debt every month.
                if transferTo == nil || transferTo == account {
                    transferTo = defaultTransferDestination
                }
            }

            isTransfer = becomesTransfer
            income = kind == .income
        }
    }

    var kindOptions: [(value: EntryKind, title: LocalizedStringKey)] {
        var options: [(value: EntryKind, title: LocalizedStringKey)] = [(value: .expense, title: "Expense")]

        if showsIncomeControls {
            options.append((value: .income, title: "transaction-view-income-picker"))
        }

        if allowsTransfer {
            options.append((value: .transfer, title: "Transfer"))
        }

        return options
    }

    /// The first account that isn't where the transfer comes from.
    var defaultTransferDestination: AccountChoice? {
        firstAccount(otherThan: account)
    }

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"

    @State var showingDatePicker = false


    // shaking category error

    @AppStorage(
        "firstTransactionViewLaunch", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var firstLaunch: Bool = true

    // edit mode
    let toEdit: Transaction?

    /// What the page edits when it's a Quick Add template rather than a transaction.
    enum TemplateTarget {
        case new
        case existing(TemplateTransaction)
    }

    /// Set when the page edits a Quick Add template. Templates have no date and don't repeat.
    let template: TemplateTarget?

    var isTemplate: Bool {
        template != nil
    }

    var editedTemplate: TemplateTransaction? {
        if case let .existing(existing) = template {
            return existing
        }
        return nil
    }

    /// The saved transaction or template this page edits, if any.
    var editedObject: NSManagedObject? {
        if let toEdit {
            return toEdit
        }
        return editedTemplate
    }

    var isEditing: Bool {
        toEdit != nil || editedTemplate != nil
    }

    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true

    var showsIncomeControls: Bool {
        incomeTracking || toEdit?.income == true || editedTemplate?.income == true
    }

    /// Opened from Upcoming, on the next payment of one that's logged already: saving leaves the logged one alone.
    var editsUpcoming = false
    /// The date the page opened with.
    private var openedDate: Date?

    enum EditScope {
        case onlyThis, following
    }

    /// Which payments an edit of a repeating transaction is for, once it's been asked.
    @State private var editScope: EditScope?
    @State private var showScopeSheet = false

    // delete mode

    @State var toDelete: Transaction?
    @State var deleteMode = false
    /// Set when the delete is confirmed; the sheet closes, then deletes once it's gone.
    @State private var deleteConfirmed = false
    /// Only this payment goes, and the ones after it are still logged.
    @State private var deleteKeepsRepeat = false

    /// Where what's edited stands in its repeat, read when the page opens: it looks for the rest of the repeat.
    @State private var repeatRole = RepeatRole.none

    /// More payments follow, so deleting it has two meanings. A transfer can't be told apart from the ones after it.
    private var deletesFromRepeat: Bool {
        repeatRole.hasLaterPayments && toEdit.map { dataController.canSplitRecurrence(of: $0) } == true
    }

    private var deleteMessage: LocalizedStringKey {
        if isTemplate { return "Transactions you've logged with it stay as they are." }
        return LocalizedStringKey(RepeatNote.deleting(repeatRole, isTransfer: toEdit?.isTransfer == true))
    }

    private var deleteTitle: LocalizedStringKey {
        if editsUpcoming { return "Stop Recurring" }
        return repeatRole.hasLaterPayments ? "Delete and Stop Recurring" : "Delete"
    }

    /// What saving does to the other payments of a repeat, under the note.
    private var repeatNote: String? {
        guard let toEdit, !toEdit.isGone else { return nil }
        return RepeatNote.editing(repeatRole, repeats: repeatType > 0,
                                  asksOnSave: !isTransfer && !toEdit.isTransfer && !repeatChanged(from: toEdit))
    }

    let numberArray = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

    var repeatButtonAccessibility: String {
        if repeatType == 1 {
            return "transaction recurs daily, button to edit recurring duration"
        } else if repeatType == 2 {
            return "transaction recurs weekly, button to edit recurring duration"
        } else if repeatType == 3 {
            return "transaction recurs monthly, button to edit recurring duration"
        } else {
            return "button to make transaction recurring"
        }
    }

    var dateString: String {
        CachedFormatter.date(template: "dMMMyyyy").string(from: date)
    }

    @State var showPicker = false
    @State var animateIcon = false

    @State var swipingOffset: CGFloat = 0
    @GestureState var isDragging = false
    @State private var isDismissDragging = false

    // show recommendations

    @State var textFieldFocused: Bool = false

    /// Every tag in use, latest first. Read when the note field is picked rather than on each redraw.
    @State private var knownTags: [NoteTag] = []

    var suggestedTransactions: [Transaction] {
        let words = NoteTags.removing(from: note).trimmingCharacters(in: .whitespacesAndNewlines)
        // A tag being typed isn't part of what's searched for, and nor are words already finished with one.
        guard !isEditing, !words.isEmpty, note.last?.isWhitespace == false,
              !NoteTags.startsTag(NoteTags.lastWord(of: note)) else { return [] }
        return dataController.getSuggestedNotes(searchQuery: words, category: category, income: income)
    }

    var tagOffer: NoteTags.Offer {
        NoteTags.offer(for: note, from: knownTags)
    }

    func toggleTag(_ tag: NoteTag) {
        note = tagOffer.applied.contains(tag)
            ? NoteTags.removing(from: note) { $0 == tag }
            : NoteTags.adding(tag, to: note)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func startTag() {
        note += (note.isEmpty || note.last?.isWhitespace == true ? "" : " ") + "#"
    }

    /// Fills in a suggestion's note, and its amount and category where there's none yet.
    func fillIn(_ suggestion: Transaction) {
        // The tags already picked stay. The suggestion's own don't come along: last year's trip isn't this one.
        note = ([suggestion.noteWithoutTags] + NoteTags.tags(in: note).map(\.label)).joined(separator: " ")
        withAnimation {
            if price == 0 {
                price = suggestion.wrappedAmount
                selectedCurrency = (suggestion.currencyCode ?? currency).uppercased()
            }
            if category == nil {
                category = suggestion.category
            }
        }
        hideKeyboard()
    }

    private func showsNotePicker(_ offer: NoteTags.Offer, _ suggestions: [Transaction]) -> Bool {
        textFieldFocused && (offer.showsAdd || !offer.tags.isEmpty || offer.new != nil || !suggestions.isEmpty)
    }

    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    var capsuleWidth: CGFloat {
        if dynamicTypeSize > .xLarge {
            return 120
        } else {
            return 100
        }
    }

    @State private var price: Double = 0
    @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var numberEntryType: Int = 1
    @State var isEditingDecimal = false
    @State var decimalValuesAssigned: AssignedDecimal = .none
    @State private var priceString: String = "0"

    // calculator

    /// Settings › New Transactions › Calculator, off by default: shows the button that brings up the operator row.
    @AppStorage("showCalculator", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var showCalculator: Bool = false
    /// Whether the operator row was left open, so it's there next time for people who calculate a lot.
    @AppStorage("calculatorShown", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var calculatorShown: Bool = false
    @State private var expression = CalculatorExpression()
    /// The amount last taken from the sum. Any other change to the amount, such as a suggestion or the
    /// transaction being opened, starts the sum again from it.
    @State private var expressionPrice: Double?

    /// The keys type into the sum rather than the amount.
    var isCalculating: Bool {
        showCalculator && calculatorShown
    }

    private let calculatorAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)

    @State private var selectedCurrency: String?
    @State private var showCurrencyPicker = false
    /// A new entry's starting currency, chosen once for the page. Choosing it reads the app group's settings, and
    /// the body asks for the currency many times; doing that on each one hung the main thread (DIME-IOS-13, 14).
    /// A state object is made once however often the page's parent re-creates it, and an edit never reads it.
    @StateObject private var newEntryCurrency = NewEntryCurrency()

    private final class NewEntryCurrency: ObservableObject {
        private var codes: [String: String] = [:]

        /// The account's currency when it has its own, otherwise the last used. Worked out once per account.
        func code(in account: AccountChoice) -> String {
            if let code = codes[account.key] {
                return code
            }

            let code = DataController.shared.currencyForNewEntry(in: account)
            codes[account.key] = code
            return code
        }
    }

    /// The currency was picked here, so it no longer follows the account.
    @State private var currencyChosen = false

    var transactionCurrency: String {
        if let selectedCurrency {
            return selectedCurrency
        }

        if let transaction = toEdit {
            return (transaction.currencyCode ?? currency).uppercased()
        }

        if let editedTemplate {
            return (editedTemplate.currencyCode ?? currency).uppercased()
        }

        // A transfer is in where it comes from.
        return newEntryCurrency.code(in: account)
    }

    var usesMainCurrency: Bool {
        CurrencyPreferences.isSameCurrency(transactionCurrency, as: nil, mainCurrency: currency)
    }

    var fractionDigits: Int {
        CurrencyDigits.fractionDigits(for: transactionCurrency)
    }

    /// What the amount is shown converted into: the currency of the account it lands in when that has its own,
    /// otherwise the main currency.
    var previewCurrency: String {
        let main = currency.uppercased()
        let landing = isTransfer ? (transferTo?.currency(mainCurrency: main) ?? main) : account.currency(mainCurrency: main)
        return landing == transactionCurrency.uppercased() ? main : landing
    }

    var convertedPreview: String? {
        let target = previewCurrency

        guard target != transactionCurrency.uppercased() else {
            return nil
        }

        guard let converted = CurrencyConverter.current().converting(into: target).convert(price, from: transactionCurrency, on: date) else {
            return String(localized: "No exchange rate yet")
        }

        return "≈ " + MoneyFormatter.string(converted, currencyCode: target)
    }

    @State private var usesVerticalBar = VerticalBar.isActiveInKeyWindow

    private var deleteButton: some View {
        GlassIconButton(
            systemName: "trash.fill",
            accessibilityLabel: "delete transaction",
            foreground: Color.AlertRed,
            tint: Color.AlertRed.opacity(0.2),
            fallback: Color.AlertRed.opacity(0.23)
        ) {
            toDelete = toEdit
            deleteMode = true
        }
    }

    var body: some View {
        // Once for the whole body: the suggestions are a search through every note.
        let offer = textFieldFocused ? tagOffer : NoteTags.Offer()
        let suggestions = textFieldFocused ? suggestedTransactions : []
        let showingNotePicker = showsNotePicker(offer, suggestions)

        EntrySheetLayout(
            usesVerticalBar: $usesVerticalBar,
            isLocked: hasUnsavedInput,
            isDismissDragging: $isDismissDragging,
            onBackgroundTap: {
                // Only when the note has the keyboard: resigning waits for the keyboard's pending work (DIME-IOS-33).
                if textFieldFocused {
                    self.hideKeyboard()
                }
            }
        ) {
            // income/expense picker
            HStack(spacing: 10) {
                if !usesVerticalBar {
                    GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                        dismiss()
                    }

                    Spacer()

                    // A floating sheet is shorter, so under the header it would cover the amount's delete key.
                    if isEditing && KeyboardHeightCache.sheetsFloat {
                        deleteButton
                    }

                    if !isTemplate {
                        RecurringMenu(
                            repeatType: $repeatType, repeatCoefficient: $repeatCoefficient, repeatEnd: $repeatEnd,
                            showPicker: $showPicker, accessibilityLabel: repeatButtonAccessibility)
                    }
                }
            }
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .overlay {
                if kindOptions.count > 1 && usesVerticalBar {
                    // The Duo's sheet has room for every choice side by side.
                    GlassSegmentedPicker(selection: kindSelection, options: kindOptions, segmentPadding: kindOptions.count > 2 ? 12 : 16)
                } else if kindOptions.count > 1 {
                    EntryKindMenu(selection: kindSelection, options: kindOptions)
                } else {
                    CategoryEditorTitle(title: "Expense")
                }
            }
            .overlay(alignment: .topTrailing) {
                if isEditing && !usesVerticalBar && !KeyboardHeightCache.sheetsFloat {
                    deleteButton
                        .offset(y: 44 + 10)
                }
            }
        } display: {
            ZStack {
                // swipe to change between income and expense
                Color.PrimaryBackground
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .simultaneousGesture(
                        DragGesture()
                            .updating(
                                $isDragging,
                                body: { _, state, _ in
                                    state = true
                                }
                            )
                            .onChanged { gesture in
                                let swipe = gesture.translation.width

                                guard showsIncomeControls, !isTransfer, abs(swipe) > abs(gesture.translation.height) else { return }

                                if income {
                                    if swipe < 0 {
                                        swipingOffset = max(-capsuleWidth, -pow(abs(swipe), 0.8)) + capsuleWidth
                                    }

                                } else {
                                    if swipe > 0 {
                                        swipingOffset = min(capsuleWidth, pow(swipe, 0.8))
                                    }
                                }
                            }
                            .onEnded { _ in
                                guard !isTransfer else { return }

                                if income {
                                    if swipingOffset < (capsuleWidth / 2) {
                                        withAnimation {
                                            swipingOffset = 0
                                            income = false
                                        }
                                    } else {
                                        withAnimation {
                                            swipingOffset = capsuleWidth
                                        }
                                    }
                                } else {
                                    if swipingOffset > (capsuleWidth / 2) {
                                        withAnimation {
                                            swipingOffset = capsuleWidth
                                            income = true
                                        }
                                    } else {
                                        withAnimation {
                                            swipingOffset = 0
                                        }
                                    }
                                }
                            }
                    )

                // number display and note view
                VStack(spacing: 8) {
                    NumberPadTextView(
                        price: $price,
                        isEditingDecimal: $isEditingDecimal,
                        decimalValuesAssigned: $decimalValuesAssigned,
                        fractionDigits: fractionDigits,
                        // Always named, so the number pad doesn't read the main currency from settings on each body (DIME-IOS-1D).
                        currencyCode: transactionCurrency,
                        expression: isCalculating ? $expression : nil,
                        calculatorButton: showCalculator ? NumberPadTextView.CalculatorButton(isShowingOperators: calculatorShown, action: toggleCalculator) : nil,
                        onCurrencyTap: {
                            showCurrencyPicker = true
                        }
                    )

                    if let convertedPreview {
                        Text(convertedPreview)
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }

                    NoteView(note: $note, focused: $textFieldFocused)

                    if let repeatNote {
                        Text(verbatim: repeatNote)
                            .font(.app(.footnote, weight: .medium))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundColor(Color.SubtitleText)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 24)
                            .accessibilityIdentifier("repeatNote")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .featureTipHost()
        } footer: {
            // The tokens keep their place under the suggestions, so the row is the same height either way and the
            // amount above it doesn't move, even when the tokens wrap onto more lines.
            dateCategoryLine
                .disabled(isDismissDragging)
                .opacity(showingNotePicker ? 0 : 1)
                .allowsHitTesting(!showingNotePicker)
                .accessibilityHidden(showingNotePicker)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    if showingNotePicker {
                        NoteSuggestions(
                            offer: offer,
                            transactions: suggestions,
                            showsHint: note.isEmpty && knownTags.isEmpty,
                            searchesPast: !isEditing,
                            mainCurrency: currency,
                            select: fillIn,
                            toggle: toggleTag,
                            startTag: startTag
                        )
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: showingNotePicker)
                .padding(.bottom, 4)
        } pad: { floats in
            NumberPad(
                price: $price,
                category: $category,
                isEditingDecimal: $isEditingDecimal,
                decimalValuesAssigned: $decimalValuesAssigned,
                showingNotePicker: showingNotePicker,
                fillsSheet: floats,
                fractionDigits: fractionDigits,
                expression: isCalculating ? $expression : nil,
                submit: submit,
                equals: useTotal
            )
            .disabled(isDismissDragging)
        } sideBarItems: {
            sideBarItems
        }
        .confirmationSheet(
            isPresented: $deleteMode,
            title: isTemplate ? "Delete Template?" : (toEdit?.isTransfer == true ? "Delete Transfer?" : (toEdit?.income == true ? "Delete Income?" : "Delete Expense?")),
            message: deleteMessage,
            destructiveTitle: deleteTitle,
            alternativeTitle: deletesFromRepeat ? "Delete and Keep Recurring" : nil,
            onAlternative: {
                deleteKeepsRepeat = true
                deleteConfirmed = true
            },
            onDismiss: {
                // One sheet at a time: this sheet only closes once the confirmation is gone, and the
                // delete waits for it to close (onDisappear). Closing both at once and deleting under them
                // left the edit sheet's presenter out of step, and it opened again, empty, then closed.
                if deleteConfirmed {
                    dismiss()
                } else {
                    toDelete = nil
                }
            }
        ) {
            deleteConfirmed = true
        }
        .sheet(isPresented: $showScopeSheet, onDismiss: {
            // Saved once this sheet is gone, since saving closes the one under it.
            if editScope != nil { submit() }
        }) {
            ConfirmationSheet(title: "Change Later Payments Too?", message: LocalizedStringKey(RepeatNote.asks)) {
                ConfirmationCancelButton("Change Later Payments") {
                    editScope = .following
                    showScopeSheet = false
                }

                ConfirmationCancelButton("Keep Later Payments") {
                    editScope = .onlyThis
                    showScopeSheet = false
                }
            }
        }
        .onDisappear {
            guard deleteConfirmed else { return }
            deleteConfirmed = false

            withAnimation {
                if let editedTemplate {
                    dataController.deleteQuickAddTemplate(editedTemplate)
                } else if let itemToDelete = toDelete, !itemToDelete.isGone {
                    if editsUpcoming, deleteKeepsRepeat {
                        dataController.skipNextPayment(of: itemToDelete)
                    } else if editsUpcoming {
                        dataController.stopRecurring(itemToDelete)
                    } else if deleteKeepsRepeat {
                        dataController.deleteKeepingRecurrence(itemToDelete)
                    } else {
                        // Deletes both legs of a transfer.
                        dataController.deleteTransaction(itemToDelete)
                    }
                }
            }
            toDelete = nil
            deleteKeepsRepeat = false
        }
        .onChange(of: income) { newValue in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            category = nil
            swipingOffset = newValue ? capsuleWidth : 0
        }
        .onChange(of: textFieldFocused) { isFocused in
            if isFocused {
                knownTags = NoteTags.all(in: moc)
            }
        }
        .onChange(of: isDragging) { _ in
            if !isDragging {
                if income {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        swipingOffset = capsuleWidth
                    }
                } else {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        swipingOffset = 0
                    }
                }
            }
        }
        .onAppear {
            #if DEBUG
            runScreenshotStep()
            UITestProbe.transactionSheetAppeared()
            #endif

            DispatchQueue.main.async {
                if let transaction = toEdit {
                    repeatType = Int(transaction.recurringType)
                    repeatCoefficient = Int(transaction.recurringCoefficient)
                    repeatEnd = transaction.recurrenceEnd
                    repeatRole = transaction.repeatRole(upcoming: editsUpcoming)
                    price = transaction.wrappedAmount

                    if transaction.wrappedAmount.truncatingRemainder(dividingBy: 1) > 0 && numberEntryType == 2 && fractionDigits > 0 {
                        isEditingDecimal = true
                        decimalValuesAssigned = AssignedDecimal(count: fractionDigits)
                    }

                    if transaction.wrappedDate > Date.now {
                        animateIcon = true
                    }
                }

                if let editedTemplate {
                    price = editedTemplate.wrappedAmount

                    if editedTemplate.wrappedAmount.truncatingRemainder(dividingBy: 1) > 0 && numberEntryType == 2 && fractionDigits > 0 {
                        isEditingDecimal = true
                        decimalValuesAssigned = AssignedDecimal(count: fractionDigits)
                    }
                }

                #if DEBUG
                if toEdit == nil && editedTemplate == nil && ProcessInfo.processInfo.arguments.contains("-screenshotAdd") {
                    price = DemoLocale.amount(5.8)
                    note = DemoLocale.text("Oat latte")
                    category = dataController.results(for: dataController.fetchRequestForCategoriesMigration(income: false)).first { $0.name == DemoLocale.text("Coffee") }

                    // `-screenshotAmount <amount>` types that amount instead, such as a long one.
                    let launchArguments = ProcessInfo.processInfo.arguments
                    if let index = launchArguments.firstIndex(of: "-screenshotAmount"), index + 1 < launchArguments.count, let typed = Double(launchArguments[index + 1]) {
                        price = typed
                    }

                    if price.truncatingRemainder(dividingBy: 1) > 0 && numberEntryType == 2 && fractionDigits > 0 {
                        isEditingDecimal = true
                        decimalValuesAssigned = AssignedDecimal(count: fractionDigits)
                    }
                }

                let arguments = ProcessInfo.processInfo.arguments

                // With -screenshotAdd and -screenshotKeyboard, `-screenshotSuggestions <text>` shows the note suggestions
                // for that text (none for an empty note), on an entry with nothing else filled in.
                if toEdit == nil && editedTemplate == nil, let index = arguments.firstIndex(of: "-screenshotSuggestions"), index + 1 < arguments.count {
                    price = 0
                    isEditingDecimal = false
                    decimalValuesAssigned = .none
                    category = nil
                    note = arguments[index + 1] == "none" ? "" : arguments[index + 1]
                }

                // With -screenshotAdd, `-screenshotCalculator closed|open|currency|total|whole` turns the calculator on with its
                // operators hidden, or open on 86.40 ÷ 3 (in euros for currency, worked out for total), or on a sum too long to fit
                // (long), for its screenshots.
                if toEdit == nil && editedTemplate == nil, let index = arguments.firstIndex(of: "-screenshotCalculator"), index + 1 < arguments.count {
                    let mode = arguments[index + 1]
                    showCalculator = true
                    calculatorShown = mode != "closed"

                    if mode == "currency" || mode == "total" {
                        selectedCurrency = "EUR"
                    }

                    if mode == "long" {
                        // A sum too long for the screen: 12345.67 × 12 + 9876.
                        var sum = CalculatorExpression(number: "12345.67")
                        sum.apply(.multiply)
                        sum.append(digit: 1, fractionDigits: fractionDigits)
                        sum.append(digit: 2, fractionDigits: fractionDigits)
                        sum.apply(.add)
                        for digit in [9, 8, 7, 6] {
                            sum.append(digit: digit, fractionDigits: fractionDigits)
                        }
                        expression = sum
                        syncPriceFromExpression()
                    } else if calculatorShown {
                        // `whole` is 5 × 3 after =.
                        var sum = CalculatorExpression(number: mode == "whole" ? "5" : "86.40")
                        sum.apply(mode == "whole" ? .multiply : .divide)
                        sum.append(digit: 3, fractionDigits: fractionDigits)
                        if mode == "total" || mode == "whole" {
                            sum.collapse(fractionDigits: fractionDigits)
                        }
                        expression = sum
                        syncPriceFromExpression()
                        note = DemoLocale.text("Dinner, split 3 ways")
                        category = dataController.results(for: dataController.fetchRequestForCategoriesMigration(income: false)).first { $0.name == DemoLocale.text("Food") }
                    }
                }
                #endif
            }
        }
        .diagnosedSheet("transactionCategory", isPresented: $showCategorySheet) {
            CategoryPickerSheet(category: $category, income: income, allowsNone: true)
        }
        .diagnosedSheet("transactionAccount", item: $accountPicker) { target in
            accountPickerSheet(for: target)
                .environmentObject(dataController)
        }
        .diagnosedSheet("transactionPhoto", isPresented: $showPicker) {
            if #available(iOS 16.0, *) {
                CustomRecurringView(
                    repeatType: $repeatType, repeatCoefficient: $repeatCoefficient, repeatEnd: $repeatEnd, start: date, showPicker: $showPicker
                )
                .presentationDetents([.height(356)])
                .presentationDragIndicator(.hidden)
            } else {
                CustomRecurringView(
                    repeatType: $repeatType, repeatCoefficient: $repeatCoefficient, repeatEnd: $repeatEnd, start: date, showPicker: $showPicker)
            }
        }
        .diagnosedSheet("transactionDate", isPresented: $showingDatePicker) {
            DateTimePickerSheet(date: $date)
        }
        .diagnosedSheet("transactionCurrency", isPresented: $showCurrencyPicker) {
            CurrencyPickerSheet(currencyCode: Binding(get: { transactionCurrency }, set: { code in
                currencyChosen = true
                selectCurrency(code)
            }), mainCurrency: currency)
        }
        // Until a currency is picked, a new entry is in the currency of the account it goes into.
        .onChange(of: account) { newAccount in
            guard !currencyChosen, toEdit == nil, editedTemplate == nil else { return }
            let code = newEntryCurrency.code(in: newAccount)
            if code != transactionCurrency {
                selectCurrency(code)
            }
        }
        .onChange(of: dateString) { _ in
            animateIcon = date > Date.now
        }
        .onChange(of: expression) { _ in
            syncPriceFromExpression()
        }
        // The note's keyboard is the one that covers the number pad, so its height is what the pad is sized to next time.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { notification in
            if textFieldFocused {
                KeyboardHeightCache.recordNoteKeyboard(height: notification.keyboardHeight)
            }
        }
        .onChange(of: price) { newValue in
            guard isCalculating, newValue != expressionPrice else { return }
            expression = CalculatorExpression(amount: newValue, fractionDigits: fractionDigits)
            expressionPrice = newValue
        }
        .onChange(of: dynamicTypeSize) { _ in
            if income {
                swipingOffset = capsuleWidth
            }
        }
    }

    #if DEBUG
    /// `-entryKind transfer` opens on a transfer, and `-entrySheet account` opens the account picker, for screenshots.
    func runScreenshotStep() {
        let arguments = ProcessInfo.processInfo.arguments

        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        if value(after: "-entryKind") == "transfer", allowsTransfer {
            kindSelection.wrappedValue = .transfer
            price = 250
        } else if arguments.contains("-entryKind") {
            price = 18.4
            note = "Groceries"
        }

        // `-entryRepeat monthly` shows a transfer or expense repeating every month.
        if value(after: "-entryRepeat") == "monthly" {
            repeatType = 3
            repeatCoefficient = 1
        }

        if value(after: "-entrySheet") == "account" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                accountPicker = isTransfer ? .to : .account
            }
        }
    }
    #endif

    /// Whether the edit changes what the transaction is filed under: its kind, category or accounts.
    func filingChanged(from transaction: Transaction) -> Bool {
        if isTransfer != transaction.isTransfer {
            return true
        }

        if isTransfer {
            let saved = transaction.transferAccounts
            return account != saved?.from || transferTo != saved?.to
        }

        return category != transaction.category || income != transaction.income || account != transaction.accountChoice
    }

    func repeatChanged(from transaction: Transaction) -> Bool {
        repeatType != Int(transaction.recurringType)
            || repeatCoefficient != Int(transaction.recurringCoefficient)
            || repeatEnd != transaction.recurrenceEnd
    }

    /// Whether to ask which payments an edit is for: others follow this one, and it changes something they would copy.
    /// A new repeat is about those anyway, as the note under the amount says.
    func asksForScope(of transaction: Transaction, currencyCode: String) -> Bool {
        guard editScope == nil, repeatRole.hasLaterPayments, !isTransfer, dataController.canSplitRecurrence(of: transaction),
              !repeatChanged(from: transaction) else {
            return false
        }

        return price != transaction.wrappedAmount
            || date != (openedDate ?? date)
            || note.trimmingCharacters(in: .whitespacesAndNewlines) != transaction.wrappedNote
            || filingChanged(from: transaction)
            || !CurrencyPreferences.isSameCurrency(transaction.currencyCode, as: currencyCode, mainCurrency: currency)
    }

    var hasUnsavedInput: Bool {
        // Once deleted, its fields read as empty, which would look like changes and lock the sheet while it closes.
        if toEdit?.isGone == true || editedTemplate?.isGone == true {
            return false
        }

        if let editedTemplate {
            return price != editedTemplate.wrappedAmount
                || note != editedTemplate.wrappedNote
                || category != editedTemplate.category
                || account != editedTemplate.accountChoice
                || income != editedTemplate.income
                || !CurrencyPreferences.isSameCurrency(editedTemplate.currencyCode, as: transactionCurrency, mainCurrency: currency)
        } else if let transaction = toEdit {
            return price != transaction.wrappedAmount
                || note != transaction.wrappedNote
                || date != (openedDate ?? date)
                || repeatChanged(from: transaction)
                || filingChanged(from: transaction)
                || !CurrencyPreferences.isSameCurrency(transaction.currencyCode, as: transactionCurrency, mainCurrency: currency)
        } else {
            return price > 0 || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Keeps the amount at the sum's total while the operators are showing, so saving, the converted amount and the
    /// unsaved-changes check all see it. A sum that can't be worked out leaves the amount as it was.
    func syncPriceFromExpression() {
        guard isCalculating, case .success(let total) = expression.total(fractionDigits: fractionDigits) else {
            return
        }

        expressionPrice = total
        if price != total {
            price = total
        }
    }

    func toggleCalculator() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        if calculatorShown {
            // Hiding the operators works the sum out first, so nothing typed is lost.
            switch expression.collapse(fractionDigits: fractionDigits) {
            case .success(let total):
                expressionPrice = total
                price = total
            case .failure(let failure):
                showCalculatorError(failure)
                return
            }

            withAnimation(calculatorAnimation) {
                calculatorShown = false
            }

            // Leave the pad the way an opened transaction leaves it, so typing carries on from the total.
            isEditingDecimal = false
            decimalValuesAssigned = .none
            if price.truncatingRemainder(dividingBy: 1) > 0 && numberEntryType == 2 && fractionDigits > 0 {
                isEditingDecimal = true
                decimalValuesAssigned = AssignedDecimal(count: fractionDigits)
            }
        } else {
            // Start the sum from exactly what the pad shows, such as "12." halfway through typing 12.50.
            let typed = AmountEntry.display(price, entryType: numberEntryType, isEditingDecimal: isEditingDecimal, assigned: decimalValuesAssigned.count, fractionDigits: fractionDigits)
            let hasEntry = price != 0 || (numberEntryType == 2 && isEditingDecimal)
            expression = hasEntry ? CalculatorExpression(number: typed) : CalculatorExpression()
            expressionPrice = price

            withAnimation(calculatorAnimation) {
                calculatorShown = true
            }
        }
    }

    /// The = key: the total takes the place of the sum.
    func useTotal() {
        if case .failure(let failure) = expression.collapse(fractionDigits: fractionDigits) {
            showCalculatorError(failure)
        }
    }

    /// Whether saving makes a new payment to `debt`, or changes where, how much, in what or when an edited one pays:
    /// the cases `saveTransfer` works the interest out for.
    func paymentChanges(to debt: Account, currency: String) -> Bool {
        guard let toEdit, toEdit.isTransfer, let payment = toEdit.income ? toEdit : toEdit.transferCounterpart else {
            return true
        }
        return payment.account != debt || payment.amount != price || payment.currencyCode != currency || payment.date != date
    }

    func showCalculatorError(_ failure: CalculatorExpression.Failure) {
        Toasts.shared.showProblem(failure.title, systemImage: failure.systemImage)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// Remembers the currency as the last used, unless it only came from an account with a currency of its own:
    /// the next entry in Main shouldn't start in a travel card's currency.
    func recordCurrency(_ code: String) {
        let main = currency.uppercased()
        let accountCurrency = account.currency(mainCurrency: main)
        if !currencyChosen, accountCurrency != main, code.uppercased() == accountCurrency {
            return
        }
        CurrencyPreferences.record(code, in: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    }

    func selectCurrency(_ code: String) {
        selectedCurrency = code

        let digits = CurrencyDigits.fractionDigits(for: code)

        if isCalculating {
            // The sum keeps what was typed; only its total is rounded to the new currency's digits.
            if case .success(let total) = expression.total(fractionDigits: digits) {
                expressionPrice = total
                price = total
            }

            dataController.ensureLatestExchangeRates()
            return
        }
        price = AmountEntry.truncated(price, fractionDigits: digits)

        if decimalValuesAssigned.count > digits {
            decimalValuesAssigned = AssignedDecimal(count: digits)
        }

        if digits == 0 {
            isEditingDecimal = false
        }

        dataController.ensureLatestExchangeRates()
    }

    /// The date, then what the entry is filed under: a category and, with accounts, an account; or for a
    /// transfer, the two accounts. Wraps onto more lines when it doesn't fit.
    @ViewBuilder var dateCategoryLine: some View {
        if #available(iOS 16.0, *) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    leadingToken
                    lineSeparator
                    filingTokens
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(spacing: 0) {
                    leadingToken
                    HStack(spacing: 8) {
                        filingTokens
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                VStack(spacing: 0) {
                    leadingToken
                    stackedFilingTokens
                }
            }
        } else {
            // With the account always shown, the line rarely fits side by side, and there's no ViewThatFits.
            VStack(spacing: 0) {
                leadingToken
                stackedFilingTokens
            }
        }
    }

    /// Side by side, separated by dots.
    @ViewBuilder var filingTokens: some View {
        if isTransfer {
            transferTokens
        } else {
            categoryToken
            lineSeparator
            accountToken
        }
    }

    /// One under the other, for when they don't fit side by side.
    @ViewBuilder var stackedFilingTokens: some View {
        if isTransfer {
            transferTokens
        } else {
            categoryToken
            accountToken
        }
    }

    var accountToken: some View {
        AccountToken(name: account.name, symbol: account.symbol) {
            UIApplication.shared.endEditing()
            accountPicker = .account
        }
    }

    /// "Main → Savings", each side tappable.
    var transferTokens: some View {
        HStack(spacing: 2) {
            // Keyed by account, so turning the transfer around slides each token, icon and name together,
            // to the other side, rather than changing what each side shows: names crossfade, icons don't.
            ForEach(transferTokenItems) { item in
                if let side = item.side {
                    transferToken(side)
                } else {
                    swapTransferButton
                }
            }
        }
    }

    private struct TransferTokenItem: Identifiable {
        let id: String
        /// Nil for the swap button between the two sides.
        let side: AccountPickerTarget?
    }

    private var transferTokenItems: [TransferTokenItem] {
        // Both sides the same account, or no destination yet: keyed by side, since the keys can't both be the account's.
        let keysByAccount = transferTo.map { $0 != account } ?? false

        return [
            TransferTokenItem(id: keysByAccount ? "account:" + account.key : "from", side: .from),
            TransferTokenItem(id: "swap", side: nil),
            TransferTokenItem(id: keysByAccount ? "account:" + (transferTo?.key ?? "") : "to", side: .to)
        ]
    }

    private func transferToken(_ side: AccountPickerTarget) -> some View {
        let choice = side == .from ? account : transferTo
        let name = choice?.name ?? String(localized: "Account")

        return AccountToken(name: name, symbol: choice?.symbol, isError: account == transferTo) {
            UIApplication.shared.endEditing()
            accountPicker = side
        }
        .accessibilityLabel(Text(side == .from ? LocalizedStringKey("From") : LocalizedStringKey("To")) + Text(", ") + Text(choice?.name ?? ""))
    }

    /// Turns the transfer around, so money can go either way with only two accounts.
    private var swapTransferButton: some View {
        Button {
            swapTransferSides()
        } label: {
            Image(systemName: "arrow.right")
                .font(.app(.subheadline, weight: .bold))
                .foregroundColor(Color.SubtitleText.opacity(0.6))
                .frame(width: 28, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(transferTo == nil)
        .accessibilityLabel(Text("Swap Accounts"))
    }

    @ViewBuilder
    func accountPickerSheet(for target: AccountPickerTarget) -> some View {
        switch target {
        case .account:
            AccountPickerSheet(title: "Account", selection: Binding(get: { account }, set: { account = $0 ?? .main }), showsBalances: true)
        case .from:
            // Picking where the transfer goes as where it comes from swaps the two, rather than being refused.
            AccountPickerSheet(title: "From", selection: Binding(get: { account }, set: { picked in
                let from = picked ?? .main
                if from == transferTo {
                    transferTo = account
                }
                account = from
            }), showsBalances: true)
        case .to:
            AccountPickerSheet(title: "To", selection: Binding(get: { transferTo }, set: { picked in
                if let picked, picked == account {
                    account = transferTo ?? firstAccount(otherThan: picked) ?? .main
                }
                transferTo = picked
            }), showsBalances: true)
        }
    }

    /// Where the transfer comes from becomes where it goes, and the other way round.
    func swapTransferSides() {
        guard let destination = transferTo else { return }

        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            transferTo = account
            account = destination
        }
    }

    /// Main or an account, whichever comes first that isn't `choice`.
    func firstAccount(otherThan choice: AccountChoice) -> AccountChoice? {
        ([.main] + accountObjects.map(AccountChoice.account)).first { $0 != choice }
    }

    /// The date, or on a template, which has no date, a label saying it's a Quick Add template.
    @ViewBuilder var leadingToken: some View {
        if isTemplate {
            templateToken
        } else {
            dateToken
        }
    }

    var templateToken: some View {
        HStack(spacing: 5) {
            Image(systemName: "bolt.fill")
                .font(.app(.subheadline, weight: .semibold))

            Text("Quick Add")
                .font(.app(.body, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundColor(Color.SubtitleText)
        .padding(.vertical, 11)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    var dateToken: some View {
        EntryDateToken(date: date, animateIcon: animateIcon) {
            UIApplication.shared.endEditing()
            showingDatePicker = true
        }
    }

    var lineSeparator: some View {
        Text("·")
            .font(.app(.body, weight: .semibold))
            .foregroundColor(Color.SubtitleText.opacity(0.5))
            .accessibilityHidden(true)
    }

    var categoryToken: some View {
        CategoryToken(category: category, isError: false, shake: false) {
            UIApplication.shared.endEditing()
            showCategorySheet = true
        }
    }

    func submit() {
        let generator = UINotificationFeedbackGenerator()

        // A sum still being typed is worked out first, so ✓ never needs = before it.
        if isCalculating {
            switch expression.collapse(fractionDigits: fractionDigits) {
            case .success(let total):
                expressionPrice = total
                price = total
            case .failure(let failure):
                showCalculatorError(failure)
                return
            }
        }

        if price == 0 {
            Toasts.shared.showProblem("Missing Amount", systemImage: "centsign.circle")
            generator.notificationOccurred(.error)
            return
        }

        // What this page edits, or the category picked on it, can be deleted while the page is open,
        // most often by a change synced from another device. Linking a deleted object throws
        // "Illegal attempt to establish a relationship ... between objects in different contexts".
        let targetContext: NSManagedObjectContext?

        if let edited = editedObject {
            targetContext = edited.isDeleted ? nil : edited.managedObjectContext
        } else {
            targetContext = moc
        }

        guard let saveContext = targetContext else {
            Toasts.shared.showProblem(isTemplate ? "Template Was Deleted" : "Expense Was Deleted", systemImage: "trash")
            generator.notificationOccurred(.error)
            return
        }

        // An account picked here can be deleted while the page is open, most often by a change synced from
        // another device. Linking a deleted account throws "Illegal attempt to establish a relationship ...
        // between objects in different contexts", so it's flagged and put back before anything is saved.
        if account.account?.isGone == true || (isTransfer && transferTo?.account?.isGone == true) {
            if account.account?.isGone == true {
                account = .main
            }

            if transferTo?.account?.isGone == true {
                transferTo = nil
            }

            Toasts.shared.showProblem("Account Was Deleted", systemImage: AccountSymbol.outline)
            generator.notificationOccurred(.error)
            return
        }

        if !isTransfer, let chosen = category, chosen.isDeleted || chosen.managedObjectContext !== saveContext {
            category = nil
            Toasts.shared.showProblem("Category Was Deleted", systemImage: "tray")
            generator.notificationOccurred(.error)
            return
        }

        let chosenCurrency = transactionCurrency

        if isTransfer {
            guard let destination = transferTo, destination != account else {
                Toasts.shared.showProblem("Pick Two Accounts", systemImage: "arrow.left.arrow.right")
                generator.notificationOccurred(.error)
                return
            }

            // Interest is only worked out for a new payment, or an edit that changes the payment itself: a note edit
            // on a debt whose history has no rate yet still saves.
            if let debt = destination.account, debt.isDebt, debt.interestRate > 0,
               paymentChanges(to: debt, currency: chosenCurrency),
               !dataController.canPricePayment(to: debt, currency: chosenCurrency, on: date) {
                dataController.refreshExchangeRates(force: true, including: [date])
                Toasts.shared.showProblem(String(localized: "No exchange rate yet"), systemImage: "arrow.triangle.2.circlepath")
                generator.notificationOccurred(.error)
                return
            }
            generator.notificationOccurred(.success)

            let edited = toEdit
            let changesUpcoming = editsUpcoming
            let from = account
            let amount = price
            let transferDate = date
            let transferNote = note
            let transferRepeatType = repeatType
            let transferRepeatCoefficient = repeatCoefficient
            let transferRepeatEnd = repeatEnd

            // Edits wait for the sheet to start closing, like other edits, so the list animates the change.
            DispatchQueue.main.asyncAfter(deadline: .now() + (edited == nil ? 0 : 0.3)) {
                // Sync can still delete the leg being edited during this delay.
                guard edited?.isGone != true else {
                    return
                }

                withAnimation(.easeInOut(duration: 0.5)) {
                    var leg = edited
                    if changesUpcoming, let edited {
                        leg = dataController.upcomingPaymentToChange(after: edited, repeats: transferRepeatType > 0)
                        guard leg != nil else { return }
                    }
                    _ = dataController.saveTransfer(editing: leg, from: from, to: destination, amount: amount, currencyCode: chosenCurrency, date: transferDate, note: transferNote, repeatType: transferRepeatType, repeatCoefficient: transferRepeatCoefficient, repeatEnd: transferRepeatEnd)
                }
            }

            recordCurrency(chosenCurrency)

            if !CurrencyPreferences.isSameCurrency(chosenCurrency, as: nil, mainCurrency: currency) {
                dataController.refreshExchangeRates()
            }

            dismiss()
            return
        }

        if let toEdit, asksForScope(of: toEdit, currencyCode: chosenCurrency) {
            hideKeyboard()
            showScopeSheet = true
            return
        }

        generator.notificationOccurred(.success)

        if let template {
            saveTemplate(template, currencyCode: chosenCurrency)
            dismiss()
            return
        }

        if let opened = toEdit {
            var editedTransaction = opened
            var savedRepeatType = repeatType

            if editsUpcoming {
                guard hasUnsavedInput else {
                    dismiss()
                    return
                }

                if repeatType == 0 {
                    withAnimation(.easeInOut(duration: 0.5)) { dataController.stopRecurring(opened) }
                    dismiss()
                    return
                }

                // The payment that's already logged stays as it is; the next one takes the changes and the repeat.
                guard let next = dataController.splitRecurrence(of: opened) else {
                    dismiss()
                    return
                }
                editedTransaction = next

                if editScope == .onlyThis {
                    // The one after it is added as it was, and carries on the repeat.
                    dataController.splitRecurrence(of: next)
                    savedRepeatType = 0
                }
            } else if editScope == .onlyThis {
                // The next one is added as this one was, and carries on the repeat.
                dataController.splitRecurrence(of: opened)
                savedRepeatType = 0
            }

            let saved = editedTransaction
            save(edit: saved, repeatType: savedRepeatType, currencyCode: chosenCurrency)
            dismiss()

            return
        }

        let transaction = Transaction(context: moc)

        transaction.note = note.trimmingCharacters(in: .whitespacesAndNewlines)

        transaction.income = income

        if let unwrappedCategory = category {
            transaction.category = unwrappedCategory
        }

        transaction.account = account.account

        // Spending from a goal is now and then; the next entry still opens on the usual account.
        if account.account?.isGoal != true {
            AccountPreferences.record(account)
        }

        transaction.amount = price

        transaction.currencyCode = chosenCurrency
        recordCurrency(chosenCurrency)

        transaction.date = date
        transaction.id = UUID()

        let calendar = Calendar(identifier: .gregorian)

        transaction.day = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: date) ?? Date.now

        let dateComponents = calendar.dateComponents([.month, .year], from: date)

        transaction.month = calendar.date(from: dateComponents) ?? Date.now

        // Occurrences already due, when it's backdated, which go under the same category.
        var occurrences: [Transaction] = []

        if repeatType > 0 {
            transaction.onceRecurring = true
            transaction.setRecurrence(type: repeatType, every: repeatCoefficient, end: repeatEnd)
            dataController.updateRecurringTransaction(transaction: transaction) { occurrences.append($0) }
        }

        dataController.save()

        if !income && !transaction.isInserted { ReviewEngagement.record(.expense) }

        // A note without a category gets one from Apple Intelligence, while its row glimmers.
        AutoCategorizer.shared.categoriseIfNeeded([transaction] + occurrences)

        if !CurrencyPreferences.isSameCurrency(chosenCurrency, as: nil, mainCurrency: currency) {
            dataController.refreshExchangeRates()
        }

        dismiss()
    }

    /// Writes this page to a saved transaction, once the sheet has started closing so the list animates the change.
    private func save(edit editedTransaction: Transaction, repeatType: Int, currencyCode chosenCurrency: String) {
        // A transfer edited into an expense or income keeps this leg and drops the other.
        if editedTransaction.isTransfer {
            dataController.endTransfer(keeping: editedTransaction)
        }

        editedTransaction.account = account.account

        editedTransaction.note = note.trimmingCharacters(in: .whitespacesAndNewlines)

        // Only a category changed on this page is saved, so one Apple Intelligence filed while the page
        // was open stays. Assigned even when nil, so an edit can remove the category.
        if category != openedCategory {
            editedTransaction.category = category

            // A category taken away on purpose stays away: Apple Intelligence never puts one back.
            if category == nil {
                dataController.autoCategoryQueue.keepUncategorised(editedTransaction)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // Sync can still delete it during this delay.
            guard !editedTransaction.isGone else {
                return
            }

            var occurrences: [Transaction] = []

            withAnimation(.easeInOut(duration: 0.5)) {
                editedTransaction.amount = price

                if !CurrencyPreferences.isSameCurrency(editedTransaction.currencyCode, as: chosenCurrency, mainCurrency: currency) {
                    editedTransaction.currencyCode = chosenCurrency
                }

                editedTransaction.date = date
                editedTransaction.income = income

                let calendar = Calendar(identifier: .gregorian)

                editedTransaction.day =
                calendar.date(bySettingHour: 0, minute: 0, second: 0, of: date) ?? Date.now

                let dateComponents = calendar.dateComponents([.month, .year], from: date)

                editedTransaction.month = calendar.date(from: dateComponents) ?? Date.now

                if repeatType > 0 {
                    editedTransaction.onceRecurring = true
                    editedTransaction.setRecurrence(type: repeatType, every: repeatCoefficient, end: repeatEnd)

                    dataController.updateRecurringTransaction(transaction: editedTransaction) { occurrences.append($0) }
                } else if editedTransaction.recurringType > 0 {
                    // Turned off here. One a repeat logged earlier stays marked as such.
                    editedTransaction.onceRecurring = false
                    editedTransaction.clearRecurrence()
                }

                dataController.save()

                if !CurrencyPreferences.isSameCurrency(chosenCurrency, as: nil, mainCurrency: currency) {
                    dataController.refreshExchangeRates()
                }
            }

            // Auto-Categorise: still without a category, and not because the user took it away.
            AutoCategorizer.shared.categoriseIfNeeded([editedTransaction] + occurrences)
        }
    }

    /// Saves the page to a Quick Add template. The note is kept as typed: a blank one shows the category's name instead.
    func saveTemplate(_ target: TemplateTarget, currencyCode: String) {
        let saved: TemplateTransaction

        switch target {
        case let .existing(existing):
            saved = existing
        case .new:
            guard dataController.canAddQuickAddTemplate else {
                return
            }

            // Worked out before inserting, or the new template counts itself.
            let order = dataController.nextQuickAddOrder
            saved = TemplateTransaction(context: moc)
            saved.id = UUID()
            saved.order = order
        }

        saved.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.amount = price
        saved.income = income
        saved.category = category
        saved.account = account.account
        saved.currencyCode = currencyCode
        saved.recurringType = 0
        saved.recurringCoefficient = 0

        recordCurrency(currencyCode)
        dataController.save()
        if case .new = target, !saved.isInserted { ReviewEngagement.record(.template) }
    }

    init(toEdit: Transaction? = nil, editsUpcoming: Bool = false) {
        if let transaction = toEdit {
            _note = State(initialValue: transaction.wrappedNote)

            if let unwrappedCategory = transaction.category {
                _category = State(initialValue: unwrappedCategory)
                _openedCategory = State(initialValue: unwrappedCategory)
            }

            if let accounts = transaction.transferAccounts {
                // A leg whose other half hasn't synced still opens with its own side filled in.
                _isTransfer = State(initialValue: true)
                _account = State(initialValue: accounts.from ?? .main)
                _transferTo = State(initialValue: accounts.to)
                _income = State(initialValue: false)
            } else {
                _account = State(initialValue: transaction.accountChoice)
                _income = State(initialValue: transaction.income)

                if transaction.income {
                    _swipingOffset = State(initialValue: 100)
                }
            }

            let upcoming = editsUpcoming && DataController.shared.canSplitRecurrence(of: transaction) && transaction.wrappedDate <= Date.now
            let opened = upcoming ? transaction.nextTransactionDate : transaction.date
            self.editsUpcoming = upcoming
            openedDate = opened
            _date = State(initialValue: opened ?? Date.now)
        } else {
            _account = State(initialValue: AccountPreferences.lastUsed(among: DataController.shared.accounts()))
        }
        self.toEdit = toEdit
        template = nil
    }

    init(category: Category? = nil) {
        if let unwrappedCategory = category {
            _income = State(initialValue: false)
            _category = State(initialValue: unwrappedCategory)
        }

        _account = State(initialValue: AccountPreferences.lastUsed(among: DataController.shared.accounts()))
        toEdit = nil
        template = nil
    }

    /// Opens on a transfer, such as money going into a goal or a payment towards a debt.
    init(transferFrom from: AccountChoice, to destination: AccountChoice) {
        _isTransfer = State(initialValue: true)
        _account = State(initialValue: from)
        _transferTo = State(initialValue: destination)
        toEdit = nil
        template = nil
    }

    /// Opens on an expense in an account, such as spending from a goal or a new charge on a debt.
    init(expenseIn choice: AccountChoice) {
        _account = State(initialValue: choice)
        toEdit = nil
        template = nil
    }

    init(template: TemplateTarget) {
        if case let .existing(existing) = template {
            _note = State(initialValue: existing.wrappedNote)
            _category = State(initialValue: existing.category)
            _income = State(initialValue: existing.income)
            _account = State(initialValue: existing.accountChoice)

            if existing.income {
                _swipingOffset = State(initialValue: 100)
            }
        } else {
            _account = State(initialValue: AccountPreferences.lastUsed(among: DataController.shared.accounts()))
        }

        toEdit = nil
        self.template = template
    }

    @ToolbarContentBuilder
    private var sideBarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                dismiss()
            } label: {
                Label("Close", systemImage: "xmark")
            }
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            if !isTemplate {
                RecurringToolbarMenu(
                    repeatType: $repeatType, repeatCoefficient: $repeatCoefficient, repeatEnd: $repeatEnd,
                    showPicker: $showPicker, accessibilityLabel: repeatButtonAccessibility)
            }

            if isEditing {
                Button(role: .destructive) {
                    toDelete = toEdit
                    deleteMode = true
                } label: {
                    Label("delete transaction", systemImage: "trash.fill")
                }
                .tint(Color.AlertRed)
            }
        }
    }
}

struct FilteredSearchNewTransactionView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    var searchQuery: String
    var category: Category?

    var body: some View {
        ScrollView(.horizontal) {
            if transactions.count > 0 && category != nil {
                HStack {
                    ForEach(filterOutDupes(day: transactions)) { transaction in
                        Text(transaction.wrappedNote)
                    }
                }
            }
        }
    }

    init(searchQuery: String, category: Category?) {
        let beginPredicate = NSPredicate(
            format: "%K BEGINSWITH[cd] %@", #keyPath(Transaction.note), searchQuery)
        let containPredicate = NSPredicate(
            format: "%K CONTAINS[cd] %@", #keyPath(Transaction.note), searchQuery)
        let compound = NSCompoundPredicate(orPredicateWithSubpredicates: [
            beginPredicate, containPredicate
        ])

        if let unwrappedCategory = category {
            let categoryPredicate = NSPredicate(
                format: "%K == %@", #keyPath(Transaction.category), unwrappedCategory)

            let andPredicate = NSCompoundPredicate(
                type: .and, subpredicates: [compound, categoryPredicate, TransferPredicate.excluded])

            _transactions = FetchRequest<Transaction>(
                sortDescriptors: [
                    SortDescriptor(\.date, order: .reverse)
                ], predicate: andPredicate)
        } else {
            _transactions = FetchRequest<Transaction>(
                sortDescriptors: [
                    SortDescriptor(\.date, order: .reverse)
                ], predicate: TransferPredicate.excluding(compound))
        }

        self.searchQuery = searchQuery
        self.category = category
    }

    func filterOutDupes(day: FetchedResults<Transaction>) -> [Transaction] {
        var seen = [Transaction]()
        let filtered = day.filter { entity -> Bool in
            if seen.contains(where: { $0.wrappedNote == entity.wrappedNote }) {
                return false
            } else {
                seen.append(entity)
                return true
            }
        }

        return filtered
    }
}

struct NumPadButton: ButtonStyle {
    public func makeBody(configuration: Self.Configuration) -> some View {
        return configuration.label
            .scaleEffect(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.3), value: configuration.isPressed)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

struct NoteView: View {
    @Binding var note: String
    @Binding var focused: Bool

    let characterLimit = 50

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "text.alignleft")
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText.opacity(0.6))
                .accessibilityHidden(true)

            // The invisible text sizes the field to its content so the icon and field stay centred as one group,
            // and the caret starts exactly where the prompt begins.
            Text(note.isEmpty ? String(localized: "Note") : note)
                .lineLimit(1)
                .padding(.trailing, 2)
                .opacity(0)
                .accessibilityHidden(true)
                .overlay(alignment: .leading) {
                    NoteField(text: $note, focused: $focused, characterLimit: characterLimit)
                        .onReceive(Just(note)) { _ in limitText(characterLimit) }
                }
        }
        .font(.app(.body, weight: .medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: UIScreen.main.bounds.width / 1.5)
        .padding(.horizontal, 44)
        .frame(height: 44)
        .contentShape(Rectangle())
        .onTapGesture {
            focused = true
        }
        .onAppear {
            #if DEBUG
            // `-screenshotKeyboard` opens the page with the note's keyboard up, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-screenshotKeyboard") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    focused = true
                }
            }
            #endif
        }
    }

    func limitText(_ upper: Int) {
        let limited = NoteTags.limited(note, to: upper)
        if limited != note {
            note = limited
        }
    }
}

private struct RecurringToolbarMenu: View {
    @Binding var repeatType: Int
    @Binding var repeatCoefficient: Int
    @Binding var repeatEnd: Date?
    @Binding var showPicker: Bool
    let accessibilityLabel: String

    private let presetKeys = ["none", "daily", "weekly", "monthly"]

    private var preset: Binding<Int?> {
        Binding {
            repeatType == 0 || (repeatCoefficient == 1 && repeatEnd == nil) ? repeatType : nil
        } set: { index in
            guard let index else { return }
            repeatType = index
            repeatCoefficient = 1
            repeatEnd = nil
        }
    }

    var body: some View {
        Menu {
            Picker(selection: preset) {
                ForEach(presetKeys.indices, id: \.self) { index in
                    Text(NSLocalizedString(presetKeys[index], comment: "").localizedCapitalized)
                        .tag(Optional(index))
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)

            Button {
                showPicker = true
            } label: {
                Text(NSLocalizedString("custom", comment: "").localizedCapitalized)
            }
        } label: {
            Label("Repeat", systemImage: "repeat")
        }
        .tint(repeatType > 0 ? Color.IncomeGreen : Color.PrimaryText)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A compact transaction type selector for the editor.
struct EntryKindMenu: View {
    @Binding var selection: EntryKind
    let options: [(value: EntryKind, title: LocalizedStringKey)]

    @State private var showMenu = false

    var selectedTitle: LocalizedStringKey {
        options.first { $0.value == selection }?.title ?? "Expense"
    }

    var body: some View {
        GlassCapsuleButton(selectedTitle, trailingSystemImage: "chevron.up.chevron.down", font: .app(.body, weight: .semibold)) {
            showMenu = true
        }
        .accessibilityLabel(Text("Type") + Text(", ") + Text(selectedTitle))
        .popover(present: $showMenu, attributes: {
            $0.position = .absolute(
                originAnchor: .bottom,
                popoverAnchor: .top
            )
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showMenu)
        }) {
            GlassPopoverMenu {
                ForEach(options.indices, id: \.self) { index in
                    GlassPopoverRow(options[index].title, isSelected: options[index].value == selection) {
                        if options[index].value != selection {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selection = options[index].value
                            }
                        }

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            showMenu = false
                        }
                    }
                }
            }
        }
    }
}

struct RecurringMenu: View {
    @Binding var repeatType: Int
    @Binding var repeatCoefficient: Int
    @Binding var repeatEnd: Date?
    @Binding var showPicker: Bool
    let accessibilityLabel: String

    @State private var showRecurring = false

    let presetKeys = ["none", "daily", "weekly", "monthly"]

    /// Every how many, when that's more than one, then the end date.
    var customDetail: LocalizedStringKey? {
        guard isCustom else { return nil }

        var parts: [String] = []

        if repeatCoefficient > 1 || repeatEnd != nil {
            let unit: String
            switch repeatType {
            case 1:
                unit = String(localized: "\(repeatCoefficient) days")
            case 2:
                unit = String(localized: "\(repeatCoefficient) weeks")
            default:
                unit = String(localized: "\(repeatCoefficient) months")
            }
            parts.append("\(repeatCoefficient) \(unit)")
        }

        if let repeatEnd {
            parts.append(CachedFormatter.date(template: "dMMMyy").string(from: repeatEnd))
        }

        let detail = parts.joined(separator: " · ")
        return LocalizedStringKey(detail)
    }

    var isCustom: Bool {
        repeatType > 0 && (repeatCoefficient > 1 || repeatEnd != nil)
    }

    func isPresetSelected(_ index: Int) -> Bool {
        index == 0 ? repeatType == 0 : repeatType == index && !isCustom
    }

    var body: some View {
        Button {
            showRecurring = true
        } label: {
            Image(systemName: "repeat")
                .font(.app(.body, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundColor(repeatType > 0 ? Color.IncomeGreen : Color.PrimaryText)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(
            in: Circle(),
            tint: repeatType > 0 ? Color.IncomeGreen.opacity(0.2) : Color.glassTint,
            fallback: repeatType > 0 ? Color.IncomeGreen.opacity(0.23) : Color.SecondaryBackground
        )
        .accessibilityLabel(accessibilityLabel)
        .popover(present: $showRecurring, attributes: {
            $0.position = .absolute(
                originAnchor: .bottomRight,
                popoverAnchor: .topRight
            )
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showRecurring)
        }) {
            GlassPopoverMenu {
                ForEach(presetKeys.indices, id: \.self) { index in
                    GlassPopoverRow(
                        LocalizedStringKey(NSLocalizedString(presetKeys[index], comment: "").localizedCapitalized),
                        isSelected: isPresetSelected(index)
                    ) {
                        selectPreset(index)
                    }
                }

                GlassPopoverRow(
                    LocalizedStringKey(NSLocalizedString("custom", comment: "").localizedCapitalized),
                    detail: customDetail,
                    isSelected: isCustom
                ) {
                    showRecurring = false

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showPicker = true
                    }
                }
            }
        }
    }

    func selectPreset(_ index: Int) {
        if isPresetSelected(index) {
            showRecurring = false
            return
        }

        withAnimation(.easeIn(duration: 0.15)) {
            repeatType = index
            repeatCoefficient = 1
            repeatEnd = nil
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            showRecurring = false
        }
    }
}

struct CustomRecurringView: View {
    @Binding var repeatType: Int
    @Binding var repeatCoefficient: Int
    @Binding var repeatEnd: Date?
    /// The day of the transaction, which is the first payment.
    let start: Date
    @Binding var showPicker: Bool

    @Environment(\.dismiss) var dismiss

    @State var holdingType = 0
    @State var holdingCoefficient = 0
    @State private var holdingEnd: Date?
    @State private var showEndPicker = false

    private var firstDay: Date { Calendar.current.startOfDay(for: start) }

    /// Far enough for a mortgage.
    private var endRange: ClosedRange<Date> {
        let latest = Calendar.current.date(byAdding: .year, value: 35, to: firstDay) ?? firstDay
        return firstDay ... latest
    }

    /// Twelve payments, to start picking from.
    private var suggestedEnd: Date {
        var day = firstDay
        for _ in 0 ..< 11 {
            day = Recurrence.date(after: day, type: holdingType, every: holdingCoefficient, monthDay: Calendar.current.component(.day, from: firstDay)) ?? day
        }
        return min(day, endRange.upperBound)
    }

    private var endDay: Binding<Date> {
        Binding {
            max(holdingEnd ?? suggestedEnd, firstDay)
        } set: { day in
            holdingEnd = Recurrence.end(on: day)
        }
    }

    private var endSummary: String {
        guard let holdingEnd, holdingType > 0 else { return "" }
        let payments = Recurrence.summary(from: firstDay, through: max(holdingEnd, firstDay), type: holdingType, every: holdingCoefficient)
        return String(localized: "\(payments.count) payments") + " · " + String(localized: "Last payment") + " " + Self.day(payments.last)
    }

    private static func day(_ date: Date) -> String {
        CachedFormatter.date(template: "dMMMyyyy").string(from: date)
    }

    private var endField: some View {
        HStack(spacing: 0) {
            Button {
                if holdingEnd == nil { holdingEnd = Recurrence.end(on: suggestedEnd) }
                showEndPicker = true
            } label: {
                Text(holdingEnd.map { Self.day($0) } ?? String(localized: "repeat-ends-never"))
                    .font(.app(.title3, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, holdingEnd == nil ? 0 : 44)
            .accessibilityLabel(Text("Ends"))
            .accessibilityValue(Text(verbatim: holdingEnd.map { Self.day($0) } ?? String(localized: "repeat-ends-never")))
            .accessibilityIdentifier("repeatEnd")

            if holdingEnd != nil {
                Button {
                    holdingEnd = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.app(.subheadline, weight: .semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundColor(Color.SubtitleText)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("repeat-ends-never"))
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 50)
        .glassField(in: Capsule(), isFocused: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                GlassIconButton(
                    systemName: "checkmark",
                    accessibilityLabel: "Save",
                    foreground: Color.LightIcon,
                    tint: Color.DarkBackground,
                    fallback: Color.DarkBackground,
                    action: save
                )
                .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: "Custom Interval")
            }

            Text("Repeats every")
                .font(.app(.body, weight: .medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .padding(.top, 20)
                .padding(.bottom, 10)
                .padding(.leading, 4)

            HStack(spacing: 10) {
                CustomRecurringStepper(
                    decrementImage: "minus",
                    decrementLabel: "Decrease interval",
                    canDecrement: holdingCoefficient > 1,
                    incrementImage: "plus",
                    incrementLabel: "Increase interval",
                    canIncrement: holdingCoefficient < 30,
                    decrement: { holdingCoefficient -= 1 },
                    increment: { holdingCoefficient += 1 }
                ) {
                    Text("\(holdingCoefficient)")
                        .font(.app(.title2, weight: .semibold))
                        .monospacedDigit()
                }

                CustomRecurringStepper(
                    decrementImage: "chevron.backward",
                    decrementLabel: "Previous unit",
                    canDecrement: holdingType > 1,
                    incrementImage: "chevron.forward",
                    incrementLabel: "Next unit",
                    canIncrement: holdingType < 3,
                    decrement: { holdingType -= 1 },
                    increment: { holdingType += 1 }
                ) {
                    Group {
                        // The catalog entry is the unit word ("day" / "days"): the stepper beside it has the count.
                        if holdingType == 1 {
                            Text(verbatim: String(localized: "\(holdingCoefficient) days"))
                        } else if holdingType == 2 {
                            Text(verbatim: String(localized: "\(holdingCoefficient) weeks"))
                        } else if holdingType == 3 {
                            Text(verbatim: String(localized: "\(holdingCoefficient) months"))
                        }
                    }
                    .font(.app(.title3, weight: .semibold))
                }
            }

            Text("Ends")
                .font(.app(.body, weight: .medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .padding(.top, 20)
                .padding(.bottom, 10)
                .padding(.leading, 4)

            endField

            Text(verbatim: endSummary)
                .font(.app(.subheadline, weight: .medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .diagnosedSheet("repeatEnd", isPresented: $showEndPicker) {
            DateTimePickerSheet(date: endDay, range: endRange, title: "Ends", showsTime: false)
        }
        .onAppear {
            holdingEnd = repeatEnd

            if repeatType > 0 {
                holdingType = repeatType
                holdingCoefficient = max(1, repeatCoefficient)
            } else {
                holdingType = 2
                holdingCoefficient = 2
            }
        }
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            SideBarConfirmItem(title: "Save", action: save)
        }
    }

    func save() {
        repeatType = holdingType
        repeatCoefficient = holdingCoefficient
        repeatEnd = holdingEnd.map { max($0, Recurrence.end(on: firstDay)) }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        dismiss()
    }
}

struct DateTimePickerSheet: View {
    @Binding var date: Date
    /// The dates that can be picked, or nil for any.
    var range: ClosedRange<Date>? = nil
    var title: LocalizedStringKey = "Date & Time"
    /// Off for a day alone.
    var showsTime = true

    @Environment(\.dismiss) var dismiss
    @State private var contentHeight: CGFloat = 0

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

            GlassDatePicker(selection: $date, in: range, showsTime: showsTime) {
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
                Color.clear.preference(key: SheetContentHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(SheetContentHeightKey.self) { height in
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

/// The page an amount is entered on: New Transaction's and the balance adjustment's. Top to bottom, a 44 pt header,
/// the amount and what goes under it, a line of tokens, then the number pad, with the same margins, keyboard handling,
/// swipe to close and iPhone Duo side bar, so the two pages can't drift apart.
struct EntrySheetLayout<Header: View, Display: View, Footer: View, Pad: View, SideBarItems: ToolbarContent>: View {
    @Binding var usesVerticalBar: Bool
    /// Whether there's input that a swipe down shouldn't throw away.
    let isLocked: Bool
    @Binding var isDismissDragging: Bool
    let onBackgroundTap: () -> Void
    let header: Header
    let display: Display
    let footer: Footer
    /// Given whether sheets float, which sizes the pad to the sheet rather than the keyboard.
    let pad: (Bool) -> Pad
    let sideBarItems: () -> SideBarItems

    /// The page's height without a keyboard, and the window size it was measured in. On the Duo the page is laid out
    /// 34 pt shorter while the note's keyboard is up, which lifted the number pad out from under the keyboard and
    /// everything above it with it. Keeping the taller height lets the keyboard cover the pad and leaves the rest where
    /// it was. It's measured again in a new window size, such as after rotating or unfolding.
    @State private var keyboardFreeHeight: (window: CGSize?, height: CGFloat)?

    init(
        usesVerticalBar: Binding<Bool>,
        isLocked: Bool,
        isDismissDragging: Binding<Bool>,
        onBackgroundTap: @escaping () -> Void = {},
        @ViewBuilder header: () -> Header,
        @ViewBuilder display: () -> Display,
        @ViewBuilder footer: () -> Footer,
        @ViewBuilder pad: @escaping (Bool) -> Pad,
        @ToolbarContentBuilder sideBarItems: @escaping () -> SideBarItems
    ) {
        _usesVerticalBar = usesVerticalBar
        self.isLocked = isLocked
        _isDismissDragging = isDismissDragging
        self.onBackgroundTap = onBackgroundTap
        self.header = header()
        self.display = display()
        self.footer = footer()
        self.pad = pad
        self.sideBarItems = sideBarItems
    }

    var body: some View {
        sideBarNavigation {
            GeometryReader { proxy in
                let sideOcclusion = proxy.sideOcclusionInsets
                let floats = KeyboardHeightCache.sheetsFloat

                VStack(spacing: 8) {
                    header
                        .padding(.top, 3)
                        .zIndex(1)

                    display
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    footer

                    pad(floats)
                }
                .padding(.vertical, 17)
                .padding(.leading, max(17, sideOcclusion.leading))
                .padding(.trailing, max(17, sideOcclusion.trailing))
                // A floating sheet's keyboard doesn't come up over the page, so there's no height to hold for it, and
                // holding one taller than the sheet cut off the number pad's bottom row.
                .frame(width: proxy.size.width, height: floats ? proxy.size.height : pageHeight(proposed: proxy.size.height), alignment: .top)
                .background(Color.PrimaryBackground)
                .onAppear {
                    recordPageHeight(proxy.size.height)
                }
                .onChange(of: proxy.size.height) { height in
                    recordPageHeight(height)
                }
                .onTapGesture(perform: onBackgroundTap)
            }
        }
        .readsVerticalBar($usesVerticalBar)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .ignoresSafeArea(.keyboard, edges: .all)
        .frame(maxHeight: .infinity)
        .background(Color.PrimaryBackground)
        .edgesIgnoringSafeArea(.all)
        .modifier(SwipeDownToDismiss(isLocked: isLocked, isDragging: $isDismissDragging))
        .interactiveDismissDisabled(isLocked)
        .modifier(TransactionSheetPresentation())
    }

    private func pageHeight(proposed: CGFloat) -> CGFloat {
        guard let held = keyboardFreeHeight, held.window == KeyboardHeightCache.windowSize else {
            return proposed
        }

        return max(held.height, proposed)
    }

    private func recordPageHeight(_ height: CGFloat) {
        let window = KeyboardHeightCache.windowSize

        if let held = keyboardFreeHeight, held.window == window {
            if height > held.height {
                keyboardFreeHeight = (window, height)
            }
        } else {
            keyboardFreeHeight = (window, height)
        }
    }

    @ViewBuilder
    private func sideBarNavigation<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if #available(iOS 16.0, *), usesVerticalBar {
            NavigationStack {
                content()
                    .ignoresSafeArea(.container, edges: .vertical)
                    // The page's own keyboard setting doesn't reach inside the stack, so repeat it here.
                    // Without this the page shrinks for the note keyboard instead of letting it cover the number pad.
                    .ignoresSafeArea(.keyboard, edges: .all)
                    .toolbar { sideBarItems() }
            }
            .ignoresSafeArea(.keyboard, edges: .all)
        } else {
            content()
        }
    }
}

/// An entry's date and time above its number pad, which opens the date picker. A date ahead shows a glimmer.
struct EntryDateToken: View {
    let date: Date
    var animateIcon = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if date > Date.now {
                    Group {
                        if #available(iOS 17.0, *) {
                            Image(systemName: "rays")
                                .symbolEffect(
                                    .variableColor.iterative.dimInactiveLayers.nonReversing,
                                    options: .repeating, value: animateIcon)
                        } else {
                            Image(systemName: "slowmo")
                        }
                    }
                    .font(.app(.subheadline, weight: .semibold))
                }

                Text(text)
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
        .accessibilityLabel(Text("Date") + Text(", ") + Text(text))
        .accessibilityAddTraits(.isButton)
    }

    private var text: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return String(format: NSLocalizedString("Today, %@", comment: ""), time)
        }
        return CachedFormatter.date(template: "EdMMM").string(from: date) + ", " + time
    }
}

struct TransactionSheetPresentation: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationBackground(Color.PrimaryBackground)
        } else if #available(iOS 16.0, *) {
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }
}

struct SwipeDownToDismiss: ViewModifier {
    let isLocked: Bool
    @Binding var isDragging: Bool

    @Environment(\.dismiss) private var dismiss
    @GestureState private var isSwipingDown = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .updating($isSwipingDown) { value, state, _ in
                        if !state {
                            state = isDownwardSwipe(value.translation)
                        }
                    }
                    .onEnded { value in
                        let passedThreshold = value.translation.height > 100 || value.predictedEndTranslation.height > 200

                        if !isLocked && isDownwardSwipe(value.translation) && passedThreshold {
                            dismiss()
                        }
                    }
            )
            .onChange(of: isSwipingDown) { swiping in
                if swiping {
                    isDragging = true
                } else {
                    DispatchQueue.main.async {
                        isDragging = false
                    }
                }
            }
    }

    private func isDownwardSwipe(_ translation: CGSize) -> Bool {
        translation.height > 0 && translation.height > abs(translation.width) * 1.5
    }
}

struct SheetContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct CustomRecurringStepper<Value: View>: View {
    let decrementImage: String
    let decrementLabel: LocalizedStringKey
    let canDecrement: Bool
    let incrementImage: String
    let incrementLabel: LocalizedStringKey
    let canIncrement: Bool
    let decrement: () -> Void
    let increment: () -> Void
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: 0) {
            stepButton(systemName: decrementImage, label: decrementLabel, enabled: canDecrement, action: decrement)

            value()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)

            stepButton(systemName: incrementImage, label: incrementLabel, enabled: canIncrement, action: increment)
        }
        .padding(.horizontal, 3)
        .frame(height: 50)
        .frame(maxWidth: .infinity)
        .glassField(in: Capsule(), isFocused: false)
    }

    func stepButton(systemName: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.app(.body, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.PrimaryText)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }
}

struct ButtonView: View {
    let number: Int
    let size: CGSize

    var body: some View {
        Text("\(number)")
            .font(.app(size: 34, weight: .regular))
            .frame(width: size.width * 0.3, height: size.height * 0.22)
            .background(Color.SecondaryBackground)
            .foregroundColor(Color.PrimaryText)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

#if DEBUG
/// For UI tests launched with `-uiTestProbe`: counts the times a transaction sheet has appeared, which HomeView
/// shows in a corner label, so a test can tell a sheet that opened again by itself from one that opened once.
final class UITestProbe: ObservableObject {
    static let shared = UITestProbe()
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("-uiTestProbe")

    @Published private(set) var transactionSheetAppearances = 0
    /// Taps a transaction row's tap gesture answered, so a test can tell a tap that never arrived from a sheet
    /// that didn't open for it.
    @Published private(set) var rowTaps = 0

    static func transactionSheetAppeared() {
        guard isEnabled else { return }
        shared.transactionSheetAppearances += 1
    }

    static func rowTapped() {
        guard isEnabled else { return }
        shared.rowTaps += 1
    }

    /// What a hold or drag on a reorderable card did, step by step, so a test can tell where one stopped.
    @Published private(set) var reorderTrace = ""

    static func reorder(_ event: String) {
        guard isEnabled else { return }
        shared.reorderTrace += (shared.reorderTrace.isEmpty ? "" : " ") + event
    }
}

struct UITestProbeLabel: View {
    @ObservedObject private var probe = UITestProbe.shared
    /// Whether the transaction sheet's item is set, where the label sits beside that sheet's presenter.
    var editPending: Bool?

    var body: some View {
        HStack(spacing: 2) {
            Text(verbatim: "\(probe.transactionSheetAppearances)")
                .accessibilityIdentifier("transactionSheetAppearances")
            Text(verbatim: "\(probe.rowTaps)")
                .accessibilityIdentifier("transactionRowTaps")
            Text(verbatim: probe.reorderTrace.isEmpty ? "-" : probe.reorderTrace)
                .accessibilityIdentifier("reorderTrace")
            if let editPending {
                Text(verbatim: editPending ? "set" : "none")
                    .accessibilityIdentifier("transactionToEdit")
            }
        }
        .font(.system(size: 9))
        .foregroundColor(.secondary)
        .allowsHitTesting(false)
    }
}
#endif
