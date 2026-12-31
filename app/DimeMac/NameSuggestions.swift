//
//  NameSuggestions.swift
//  DimeMac
//
//  What the iPhone shows above its keypad while a name is typed. Tags that start like the word being typed, or all of
//  them after a #, and a new one when there's none like it. In New Transaction also past transactions that match,
//  behind the same setting: picking one fills in its name, and its amount and category when those are still empty,
//  and keeps the tags already typed. The list hangs under the field in its own window, so nothing in the sheet moves.
//

import CoreData
import SwiftUI

extension View {
    /// Suggests tags and past names under a transaction's name field while `isActive`, the field having the keyboard.
    func nameSuggestions(for form: TransactionForm, isActive: Bool) -> some View {
        modifier(NameSuggestionsModifier(form: form, isActive: isActive))
    }
}

enum NameSuggestions {
    /// The iPhone's setting, off until it's turned on.
    static let key = "showTransactionRecommendations"
    static let limit = 6
    /// Fewer when they only start like an ordinary word, so past names keep most of the list.
    static let tagLimit = 3
}

private enum NameSuggestionRow: Identifiable, Equatable {
    case tag(NoteTag, isNew: Bool)
    case past(NameSuggestion)

    var id: AnyHashable {
        switch self {
        // The same row while its name is typed, rather than a new one for every letter.
        case let .tag(tag, isNew): return isNew ? "new" : tag.label
        case let .past(past): return past.id
        }
    }

    /// For VoiceOver, as an arrow key gets to it.
    var spoken: String {
        switch self {
        case let .tag(tag, isNew): return "\(isNew ? String(localized: "New tag") : String(localized: "Tag")), \(tag.name)"
        case let .past(past): return "\(past.name), \(MoneyText.string(past.amount, currencyCode: past.currency))"
        }
    }

    var identifier: String {
        switch self {
        case let .tag(tag, _): return "suggestion-\(tag.label)"
        case let .past(past): return "suggestion-\(past.name)"
        }
    }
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
    @Published var rows: [NameSuggestionRow] = []
    /// Moved to by the arrow keys. The pointer has a hover of its own: it may be resting where the list opens, and
    /// Return has to save what was typed.
    @Published var highlighted: AnyHashable?
    var onPick: (NameSuggestionRow) -> Void = { _ in }
    private var panel: FloatingPanel?
    /// The row the mouse went down on.
    private var pressed: AnyHashable?

    func show(_ rows: [NameSuggestionRow], under anchor: NSView) {
        guard !rows.isEmpty else { return close() }
        if !rows.contains(where: { $0.id == highlighted }) { highlighted = nil }
        self.rows = rows
        guard panel == nil else { return }
        panel = FloatingPanel.show(NameSuggestionRows(list: self), from: anchor, takesFocus: false) { [weak self] in
            self?.panel = nil
            self?.highlighted = nil
            self?.pressed = nil
        }
        panel?.passesClicksThrough = true
        panel?.handleEvent = { [weak self] event in self?.handle(event) ?? false }
    }

    func close() { panel?.close() }

    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown: return handleKey(event)
        case .leftMouseDown, .leftMouseUp: return handleClick(event)
        default: return false
        }
    }

    /// Clicks are taken here, as Dime's menus take theirs, not left to the rows' buttons: the list never has the
    /// keyboard, and on some Macs a click on a button in it did nothing. The buttons are still what VoiceOver presses.
    private func handleClick(_ event: NSEvent) -> Bool {
        guard let panel, panel.owns(event) else {
            pressed = nil
            return false
        }
        let index = Int(((panel.frame.height - event.locationInWindow.y - DMFloating.inset) / DMFloating.rowHeight).rounded(.down))
        let row = rows.indices.contains(index) ? rows[index] : nil
        if event.type == .leftMouseDown {
            pressed = row?.id
        } else {
            // As with a button, letting go somewhere else does nothing.
            if let row, row.id == pressed { onPick(row) }
            pressed = nil
        }
        return true
    }

    private func handleKey(_ event: NSEvent) -> Bool {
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
            .announcement: row.spoken,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private struct NameSuggestionsModifier: ViewModifier {
    @ObservedObject var form: TransactionForm
    let isActive: Bool
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @AppStorage(NameSuggestions.key, store: dimeDefaults) private var isOn = false
    @StateObject private var list = NameSuggestionList()
    @State private var anchor: NSView?
    /// The name just picked, which doesn't bring the list back.
    @State private var picked: String?

    func body(content: Content) -> some View {
        content
            .background(MenuAnchor(view: $anchor))
            .onChange(of: form.draft.name) { update() }
            .onChange(of: isActive) { _, active in
                if !active {
                    list.close()
                } else if ["#", "＃"].contains(NoteTags.lastWord(of: form.draft.name)) {
                    // From the Tag button, which types it before the field has the keyboard.
                    update()
                }
            }
            .onDisappear { list.close() }
    }

    private func update() {
        let name = form.draft.name
        guard isActive, let anchor, name != picked else { return list.close() }
        picked = nil
        list.onPick = pick
        list.show(tags(for: name) + past(for: name), under: anchor)
    }

    private func tags(for name: String) -> [NameSuggestionRow] {
        let word = NoteTags.lastWord(of: name)
        guard !word.isEmpty else { return [] }
        let offer = NoteTags.offer(for: name, from: model.tags)
        // One typed in full has nothing left to pick.
        let known = offer.tags.filter { !offer.applied.contains($0) }
            .prefix(NoteTags.startsTag(word) ? NameSuggestions.limit : NameSuggestions.tagLimit)
            .map { NameSuggestionRow.tag($0, isNew: false) }
        guard let new = offer.new, !new.name.isEmpty else { return known }
        return known + [.tag(new, isNew: true)]
    }

    private func past(for name: String) -> [NameSuggestionRow] {
        let query = NoteTags.removing(from: name).trimmingCharacters(in: .whitespaces)
        guard isOn, form.editingID == nil, form.draft.kind != .transfer, !query.isEmpty, !NoteTags.startsTag(NoteTags.lastWord(of: name)) else { return [] }
        let category = form.categories.first { $0.objectID == form.draft.categoryID }
        return data.getSuggestedNotes(searchQuery: query, category: category, income: form.draft.kind == .income)
            .prefix(NameSuggestions.limit)
            .map { transaction in
                .past(NameSuggestion(id: transaction.objectID, name: transaction.noteWithoutTags, amount: transaction.wrappedAmount,
                                     currency: (transaction.currencyCode ?? CurrencyConverter.currentMainCurrency()).uppercased(),
                                     categoryID: transaction.category?.objectID, emoji: transaction.category?.wrappedEmoji))
            }
    }

    private func pick(_ row: NameSuggestionRow) {
        let typed = form.draft.name
        let name: String
        switch row {
        case let .tag(tag, _): name = NoteTags.adding(tag, to: typed)
        // Its own tags don't come along: last year's trip isn't this one.
        case let .past(past): name = ([past.name] + NoteTags.tags(in: typed).map(\.label)).joined(separator: " ")
        }
        picked = name
        list.close()
        form.draft.name = name
        #if DEBUG
        ClickProbe.notePick(from: typed, to: name) { form.draft.name }
        #endif
        FieldEditor.settle { isActive }
        guard case let .past(past) = row else { return }
        if form.draft.amountText.isEmpty {
            form.pickCurrency(past.currency)
            form.draft.amountText = AmountInput.sanitized(AmountInput.text(for: past.amount, currencyCode: past.currency))
        }
        if form.draft.categoryID == nil { form.draft.categoryID = past.categoryID }
    }
}

private struct NameSuggestionRows: View {
    @ObservedObject var list: NameSuggestionList
    @State private var hovered: AnyHashable?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(list.rows) { row in
                Button { list.onPick(row) } label: {
                    HStack(spacing: 8) {
                        switch row {
                        // A new one looks like any other, as on the iPhone. Only VoiceOver says it's new.
                        case let .tag(tag, _):
                            DimeIcon("number").foregroundStyle(DM.tagText)
                            Text(verbatim: tag.name).dmText(.body, .medium).foregroundStyle(DM.tagText).lineLimit(1)
                            Spacer(minLength: 12)
                        case let .past(past):
                            if let emoji = past.emoji { EmojiGlyph(emoji: emoji) } else { DimeIcon("tag").foregroundStyle(DM.secondary) }
                            Text(verbatim: past.name).dmText(.body).foregroundStyle(DM.ink).lineLimit(1)
                            Spacer(minLength: 12)
                            Text(verbatim: MoneyText.string(past.amount, currencyCode: past.currency))
                                .dmText(.body).foregroundStyle(DM.secondary).monospacedDigit().fixedSize()
                        }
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
                .accessibilityLabel(Text(verbatim: row.spoken))
                .accessibilityIdentifier(row.identifier)
                .clickProbe("suggestion")
            }
        }
        .padding(DMFloating.inset)
        .frame(width: 320)
    }
}
