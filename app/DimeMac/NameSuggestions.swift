//
//  NameSuggestions.swift
//  DimeMac
//
//  Past transactions that match the name being typed in New Transaction, as the iPhone shows above its keypad: the
//  same matches, behind the same setting. Picking one fills in its name, and its amount and category when those are
//  still empty. The list hangs under the field in its own window, so nothing in the sheet moves.
//

import CoreData
import SwiftUI

extension View {
    /// Suggests past names under a new transaction's name field while `isActive`, the field having the keyboard.
    func nameSuggestions(for form: TransactionForm, isActive: Bool) -> some View {
        modifier(NameSuggestionsModifier(form: form, isActive: isActive))
    }
}

enum NameSuggestions {
    /// The iPhone's setting, off until it's turned on.
    static let key = "showTransactionRecommendations"
    static let limit = 6
}

private struct NameSuggestion: Identifiable, Equatable {
    let id: NSManagedObjectID
    let name: String
    let amount: Double
    let currency: String
    let categoryID: NSManagedObjectID?
    let emoji: String?
}

@MainActor
private final class NameSuggestionList: ObservableObject {
    @Published var rows: [NameSuggestion] = []
    /// Moved to by the arrow keys. The pointer has a hover of its own: it may be resting where the list opens, and
    /// Return has to save what was typed.
    @Published var highlighted: NSManagedObjectID?
    var onPick: (NameSuggestion) -> Void = { _ in }
    private var panel: FloatingPanel?

    func show(_ rows: [NameSuggestion], under anchor: NSView) {
        guard !rows.isEmpty else { return close() }
        if !rows.contains(where: { $0.id == highlighted }) { highlighted = nil }
        self.rows = rows
        guard panel == nil else { return }
        panel = FloatingPanel.show(NameSuggestionRows(list: self), from: anchor, takesFocus: false) { [weak self] in
            self?.panel = nil
            self?.highlighted = nil
        }
        panel?.passesClicksThrough = true
        panel?.handleEvent = { [weak self] event in self?.handle(event) ?? false }
    }

    func close() { panel?.close() }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        // The arrows and Return belong to text being composed, in Japanese say.
        if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        switch event.keyCode {
        case 125: move(by: 1)
        case 126: move(by: -1)
        case 36, 76:
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let row = rows.first(where: { $0.id == highlighted }) else {
                close()
                return false
            }
            onPick(row)
        default: return false
        }
        return true
    }

    private func move(by step: Int) {
        let current = rows.firstIndex { $0.id == highlighted }
        // Up from the first goes back to the field.
        if step < 0, current == nil || current == 0 {
            highlighted = nil
            return
        }
        let row = rows[min((current ?? -1) + step, rows.count - 1)]
        highlighted = row.id
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "\(row.name), \(MoneyText.string(row.amount, currencyCode: row.currency))",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private struct NameSuggestionsModifier: ViewModifier {
    @ObservedObject var form: TransactionForm
    let isActive: Bool
    @EnvironmentObject private var data: DataController
    @AppStorage(NameSuggestions.key, store: dimeDefaults) private var isOn = false
    @StateObject private var list = NameSuggestionList()
    @State private var anchor: NSView?
    /// The name just picked, which doesn't bring the list back.
    @State private var picked: String?

    func body(content: Content) -> some View {
        content
            .background(MenuAnchor(view: $anchor))
            .onChange(of: form.draft.name) { update() }
            .onChange(of: isActive) { _, active in if !active { list.close() } }
            .onDisappear { list.close() }
    }

    private func update() {
        let name = form.draft.name
        let query = name.trimmingCharacters(in: .whitespaces)
        guard isOn, isActive, let anchor, form.editingID == nil, form.draft.kind != .transfer, !query.isEmpty, name != picked else {
            return list.close()
        }
        picked = nil
        let category = form.categories.first { $0.objectID == form.draft.categoryID }
        let rows = data.getSuggestedNotes(searchQuery: query, category: category, income: form.draft.kind == .income)
            .prefix(NameSuggestions.limit)
            .map { transaction in
                NameSuggestion(id: transaction.objectID, name: transaction.noteWithoutTags, amount: transaction.wrappedAmount,
                               currency: (transaction.currencyCode ?? CurrencyConverter.currentMainCurrency()).uppercased(),
                               categoryID: transaction.category?.objectID, emoji: transaction.category?.wrappedEmoji)
            }
        list.onPick = pick
        list.show(Array(rows), under: anchor)
    }

    private func pick(_ row: NameSuggestion) {
        picked = row.name
        list.close()
        form.draft.name = row.name
        if form.draft.amountText.isEmpty {
            form.pickCurrency(row.currency)
            form.draft.amountText = AmountInput.sanitized(AmountInput.text(for: row.amount, currencyCode: row.currency))
        }
        if form.draft.categoryID == nil { form.draft.categoryID = row.categoryID }
    }
}

private struct NameSuggestionRows: View {
    @ObservedObject var list: NameSuggestionList
    @State private var hovered: NSManagedObjectID?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(list.rows) { row in
                Button { list.onPick(row) } label: {
                    HStack(spacing: 8) {
                        if let emoji = row.emoji { EmojiGlyph(emoji: emoji) } else { DimeIcon("tag").foregroundStyle(DM.secondary) }
                        Text(verbatim: row.name).dmText(.body).foregroundStyle(DM.ink).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(verbatim: MoneyText.string(row.amount, currencyCode: row.currency))
                            .dmText(.body).foregroundStyle(DM.secondary).monospacedDigit().fixedSize()
                    }
                    .padding(.horizontal, DMFloating.textInset - DMFloating.inset)
                    .frame(height: DMFloating.rowHeight)
                    .background(row.id == list.highlighted || row.id == hovered ? DMFloating.highlight : .clear,
                                in: RoundedRectangle(cornerRadius: DMFloating.rowRadius, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
                }
                .accessibilityIdentifier("suggestion-\(row.name)")
            }
        }
        .padding(DMFloating.inset)
        .frame(width: 320)
    }
}
