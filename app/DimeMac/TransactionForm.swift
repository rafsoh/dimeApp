//
//  TransactionForm.swift
//  DimeMac
//
//  Everything about entering or editing a transaction except how it looks: loading, the typed amount, its currency,
//  what can be saved, and saving with Undo. New Transaction and a row edited in place both save through this, so they
//  can't come to store different things.
//
//      @StateObject private var form = TransactionForm()
//      .onAppear { form.load(request, model: model, data: data) }
//      TextField("Name", text: $form.draft.name)
//      if form.save(undoManager: undoManager) { close() }
//

import CoreData
import SwiftUI

@MainActor
final class TransactionForm: ObservableObject {
    enum Kind: Hashable { case expense, income, transfer }

    /// What's been typed and picked so far. Bind fields to these.
    struct Draft: Equatable {
        var kind: Kind = .expense
        var amountText = ""
        /// Set only when a currency is picked here; see `currency` for the one in use.
        var chosenCurrency: String?
        var name = ""
        var categoryID: NSManagedObjectID?
        var accountKey = AccountChoice.main.key
        var toAccountKey = AccountChoice.main.key
        var date = Date()
        var repeatType = 0
        /// 2 for every other day, week or month.
        var repeatEvery = 1
        /// The last moment a repeat can log a payment, or nil when it goes on.
        var repeatEnd: Date?
    }

    @Published var draft = Draft() {
        didSet {
            // Income and expenses have different categories.
            guard draft.kind != oldValue.kind, let id = draft.categoryID else { return }
            if !categories.contains(where: { $0.objectID == id }) { draft.categoryID = nil }
        }
    }

    /// The draft as loaded, to tell what changed.
    private(set) var original = Draft()
    private(set) var editingID: NSManagedObjectID?
    /// Opened from Upcoming, on the payment after one that's logged already: saving leaves the logged one alone.
    private var isNextPayment = false
    /// Where it stands in its repeat, read when it opens.
    private var repeatRole = RepeatRole.none
    private weak var model: MacModel?
    private weak var data: DataController?

    var isLoaded: Bool { model != nil }

    /// Whether this can be changed here. A correction of a balance can't, or a transfer whose other side hasn't synced yet.
    static func canEdit(_ transaction: Transaction) -> Bool {
        guard transaction.isTransfer else { return true }
        guard let accounts = transaction.transferAccounts else { return false }
        return accounts.from != nil && accounts.to != nil
    }

    /// Starts from a request, for a new transaction or an existing one. Only the first call counts, so a view that
    /// appears again keeps what was typed; `discard()` starts over.
    func load(_ request: EditorRequest, model: MacModel, data: DataController) {
        guard !isLoaded else { return }
        self.model = model
        self.data = data
        editingID = request.editing
        var start = Draft()
        if editingID == nil {
            start.date = model.dateForNew()
            start.kind = request.transfer ? .transfer : (request.income ? .income : .expense)
            if request.repeats { start.repeatType = 3 }
            // In what the page is narrowed to, so it's there once it's saved.
            let choices = model.everydayChoices
            // The account last used, as on the iPhone.
            start.accountKey = AccountPreferences.lastUsed(among: data.accounts(of: .everyday)).key
            let filters = model.page == .log ? model.logFilters : (model.page == .insights ? model.insightsFilters : Filters())
            if filters.accounts.count == 1, let key = filters.accounts.first, choices.contains(where: { $0.key == key }) { start.accountKey = key }
            if filters.categories.count == 1, !request.transfer, case let .category(id)? = filters.categories.first,
               let category = try? data.container.viewContext.existingObject(with: id) as? Category, category.income || !request.income {
                start.categoryID = id
                start.kind = category.income ? .income : .expense
            }
            // Somewhere other than where it comes from.
            start.toAccountKey = choices.first { $0 != .main && $0.key != start.accountKey }?.key ?? AccountChoice.main.key
        } else if let editing {
            if let accounts = editing.transferAccounts {
                start.kind = .transfer
                start.accountKey = (accounts.from ?? .main).key
                start.toAccountKey = (accounts.to ?? .main).key
            } else {
                start.kind = editing.income ? .income : .expense
                start.accountKey = editing.accountChoice.key
            }
            start.amountText = AmountInput.sanitized(AmountInput.text(for: editing.wrappedAmount,
                                                                     currencyCode: editing.currencyCode ?? model.mainCurrency))
            start.name = editing.wrappedNote
            start.categoryID = editing.category?.objectID
            isNextPayment = request.upcoming && data.canSplitRecurrence(of: editing) && editing.wrappedDate <= .now
            repeatRole = editing.repeatRole(upcoming: isNextPayment)
            start.date = isNextPayment ? editing.nextTransactionDate : editing.wrappedDate
            start.repeatType = Int(editing.recurringType)
            start.repeatEvery = max(1, Int(editing.recurringCoefficient))
            start.repeatEnd = editing.recurrenceEnd
        }
        original = start
        draft = start
    }

    /// Types the # that starts a tag, unless there's one waiting for its name.
    func startTag() {
        guard !NoteTags.startsTag(NoteTags.lastWord(of: draft.name)) else { return }
        draft.name += (draft.name.isEmpty || draft.name.last?.isWhitespace == true ? "" : " ") + "#"
    }

    /// Drops every change, for Esc on a row edited in place.
    func discard() { draft = original }

    /// After adding one, an empty form for the next, with the same kind and accounts.
    func startAnother() {
        var next = original
        next.kind = draft.kind
        next.accountKey = draft.accountKey
        next.toAccountKey = draft.toAccountKey
        // One picked here stays, for a pile of receipts from the same day.
        next.date = draft.date == original.date ? model?.dateForNew() ?? .now : draft.date
        // Income and expenses have different categories.
        if next.kind != original.kind { next.categoryID = nil }
        original = next
        draft = next
    }

    var hasChanges: Bool { draft != original }

    private var changesRepeat: Bool {
        draft.repeatType != original.repeatType || draft.repeatEvery != original.repeatEvery || draft.repeatEnd != original.repeatEnd
    }

    /// What saving does to the other payments of a repeat.
    var repeatNote: String? {
        guard editingID != nil else { return nil }
        return RepeatNote.editing(repeatRole, repeats: draft.repeatType > 0, asksOnSave: !changesRepeat && draft.kind != .transfer && original.kind != .transfer)
    }

    // MARK: What's shown

    var editing: Transaction? { model?.transaction(with: editingID) }

    private var mainCurrency: String { model?.mainCurrency ?? CurrencyConverter.currentMainCurrency() }

    /// The amount's currency: the one picked here, otherwise what the transaction was logged in, otherwise what the
    /// iPhone would start with for this account. A transfer is in the currency of where it comes from.
    var currency: String {
        if let chosen = draft.chosenCurrency { return chosen }
        if let editing {
            let stored = editing.currencyCode ?? ""
            return (stored.isEmpty ? mainCurrency : stored).uppercased()
        }
        guard let model, let data else { return mainCurrency.uppercased() }
        return data.currencyForNewEntry(in: model.choice(forKey: draft.accountKey))
    }

    func pickCurrency(_ code: String) {
        if code != currency { draft.chosenCurrency = code }
    }

    /// Listed first in the currency list.
    var suggestedCurrencies: [String] {
        guard let model else { return [mainCurrency] }
        return [model.currency(of: model.choice(forKey: draft.accountKey)), mainCurrency]
    }

    /// The amount as it would be saved, or nil when there isn't one. Untouched, it's exactly what's stored.
    var amount: Double? {
        guard let typed = AmountSum.value(draft.amountText, currencyCode: currency) else { return nil }
        let value = TransactionEditRules.amount(typed: typed, stored: editing?.wrappedAmount, isUnchanged: !changesAmount, currencyCode: currency)
        return value > 0 ? value : nil
    }

    private var changesAmount: Bool {
        draft.amountText != original.amountText
            || !CurrencyPreferences.isSameCurrency(editing?.currencyCode, as: currency, mainCurrency: mainCurrency)
    }

    /// What goes beside the amount: a sum's total, then what it comes to in the account's currency.
    var amountPreview: String? {
        let parts = [AmountSum.preview(draft.amountText, currencyCode: currency), conversionPreview].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    /// "≈ $21.60", or nil when the amount is already in the account's currency.
    var conversionPreview: String? {
        guard let model else { return nil }
        let landing = model.choice(forKey: draft.kind == .transfer ? draft.toAccountKey : draft.accountKey)
        return model.conversionPreview(amount, currencyCode: currency, landingIn: landing, on: draft.date)
    }

    var categories: [Category] { data?.getAllCategories(income: draft.kind == .income) ?? [] }

    /// The accounts to pick from. A goal or debt payment keeps its own in the list, so saving never moves it.
    var accounts: [AccountChoice] {
        var choices = model?.everydayChoices ?? []
        guard let editing else { return choices }
        let own = editing.transferAccounts.map { [$0.from, $0.to].compactMap { $0 } } ?? [editing.accountChoice]
        for choice in own where !choices.contains(where: { $0.key == choice.key }) { choices.append(choice) }
        return choices
    }

    var canSave: Bool {
        guard amount != nil else { return false }
        return draft.kind != .transfer || draft.accountKey != draft.toAccountKey
    }

    // MARK: Saving

    /// Saves, as one step in the Edit menu. True when the form is finished with: saved, nothing to save, or the
    /// transaction was deleted meanwhile. False when it can't be saved yet.
    @discardableResult
    func save(undoManager: UndoManager?) -> Bool {
        guard let model, let data else { return false }
        if editingID != nil {
            // Deleted meanwhile, say on the iPhone: saving would bring it back as a new transaction.
            guard let editing else { return true }
            guard hasChanges else { return true }
            guard canSave, let amount else { return false }
            if draft.kind == .transfer {
                guard saveTransfer(of: editing, amount: amount, model: model, data: data, undoManager: undoManager) else { return false }
                MacCurrency.publishIfUnset(data)
                return true
            }
            saveEdit(of: editing, amount: amount, model: model, data: data, undoManager: undoManager)
        } else {
            guard canSave, let amount else { return false }
            saveNew(amount: amount, model: model, data: data, undoManager: undoManager)
            model.celebrate()
        }
        MacCurrency.publishIfUnset(data)
        return true
    }

    /// Saves what can be when it's closed by a click elsewhere: an amount, account or date that can't be goes back to what it was.
    func saveWhatCanBe(undoManager: UndoManager?) {
        if save(undoManager: undoManager) { return }
        draft.amountText = original.amountText
        if save(undoManager: undoManager) { return }
        (draft.chosenCurrency, draft.accountKey, draft.toAccountKey, draft.date) = (nil, original.accountKey, original.toAccountKey, original.date)
        save(undoManager: undoManager)
    }

    /// Changes both sides of a transfer, by the iPhone's own rules. False while there's no exchange rate to work a
    /// debt's interest out with.
    private func saveTransfer(of editing: Transaction, amount: Double, model: MacModel, data: DataController, undoManager: UndoManager?) -> Bool {
        let currency = currency
        let to = model.choice(forKey: draft.toAccountKey)
        let changesPayment = changesAmount || draft.toAccountKey != original.toAccountKey || draft.date != original.date
        if let debt = to.account, debt.isDebt, debt.interestRate > 0, changesPayment, !data.canPricePayment(to: debt, currency: currency, on: draft.date) {
            data.refreshExchangeRates(force: true, including: [draft.date])
            return false
        }
        let before = TransferState(editing, data: data)
        var inserted: [Transaction] = []
        data.saveTransfer(editing: editing, from: model.choice(forKey: draft.accountKey), to: to, amount: amount, currencyCode: currency,
                          date: draft.date, note: draft.name.trimmingCharacters(in: .whitespacesAndNewlines), repeatType: draft.repeatType, repeatCoefficient: draft.repeatEvery, repeatEnd: draft.repeatEnd) { inserted.append($0) }
        model.editedTransfer(editing, before: before, inserted: inserted, undoManager: undoManager)
        model.refreshRatesIfForeign(currency)
        return true
    }

    /// Writes only what was changed here, so a change that synced in from the iPhone while this was open survives.
    private func saveEdit(of editing: Transaction, amount: Double, model: MacModel, data: DataController, undoManager: UndoManager?) {
        if isNextPayment, draft.repeatType == 0 {
            model.stopRecurring(editing, undoManager: undoManager, isAsked: false)
            return
        }
        let opened = editing
        var editing = editing
        let before = ObjectSnapshot(opened)
        var inserted: [Transaction] = []
        var repeatType = draft.repeatType
        // A new repeat is about the later payments anyway, as the note says.
        let changesLater = changesRepeat || !repeatRole.hasLaterPayments || !data.canSplitRecurrence(of: opened) || model.asksToChangeLater([opened])
        if isNextPayment {
            guard let next = data.splitRecurrence(of: opened) else { return }
            inserted.append(next)
            editing = next
        }
        if !changesLater {
            // The one after it is added as it was, and carries on the repeat.
            if let next = data.splitRecurrence(of: editing) { inserted.append(next) }
            repeatType = 0
        }
        let category = category
        if changesAmount { editing.amount = amount }
        editing.currencyCode = TransactionEditRules.currency(stored: editing.currencyCode, chosen: draft.chosenCurrency, mainCurrency: mainCurrency)
        if draft.name != original.name { editing.note = draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if draft.kind != original.kind { editing.income = draft.kind == .income }
        if draft.categoryID != original.categoryID {
            editing.category = category
            // One taken away on purpose stays away: Auto-Categorise never puts one back.
            if draft.categoryID == nil { data.autoCategoryQueue.keepUncategorised(editing) }
        }
        if draft.accountKey != original.accountKey { editing.account = model.choice(forKey: draft.accountKey).account }
        if draft.date != original.date { data.setDate(draft.date, on: editing) }
        // As on the iPhone: a repeat set here schedules the next ones, and Never stops it.
        if changesRepeat { editing.setRecurrence(type: repeatType, every: draft.repeatEvery, end: draft.repeatEnd) }
        if changesRepeat || draft.date != original.date {
            if repeatType > 0 {
                editing.onceRecurring = true
                _ = data.updateRecurringTransaction(transaction: editing) { inserted.append($0) }
            } else if draft.repeatType != original.repeatType {
                editing.onceRecurring = false
            }
        }
        data.save()
        // Still without a category, and not because it was taken away.
        data.autoCategoryQueue.add([editing] + inserted.filter { $0 != editing })
        model.edited(opened, before: before, inserted: inserted, undoManager: undoManager)
        model.refreshRatesIfForeign(editing.currencyCode)
    }

    private func saveNew(amount: Double, model: MacModel, data: DataController, undoManager: UndoManager?) {
        let currency = currency
        let account = model.choice(forKey: draft.accountKey)
        // Picking a tag leaves a space after it.
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Repeats already due, logged along with a backdated one. Undo takes them away too.
        var repeats: [Transaction] = []
        if draft.kind == .transfer {
            let legs = data.saveTransfer(from: account, to: model.choice(forKey: draft.toAccountKey), amount: amount,
                                         currencyCode: currency, date: draft.date, note: name,
                                         repeatType: draft.repeatType, repeatCoefficient: draft.repeatEvery, repeatEnd: draft.repeatEnd) { repeats.append($0) }
            data.save()
            model.show(legs.outgoing)
            // Deleting one leg takes the other with it.
            model.added([legs.outgoing] + repeats.filter { !$0.income }, undoManager: undoManager, actionName: String(localized: "New Transfer"))
        } else {
            let isIncome = draft.kind == .income
            let transaction = data.newTransaction(note: name, category: category, income: isIncome, amount: amount,
                                                  currencyCode: currency, account: account.account, date: draft.date,
                                                  repeatType: draft.repeatType, repeatCoefficient: draft.repeatEvery, repeatEnd: draft.repeatEnd, delay: false) { repeats.append($0) }
            AccountPreferences.record(account)
            model.show(transaction)
            model.added([transaction] + repeats, undoManager: undoManager, actionName: isIncome ? String(localized: "New Income") : String(localized: "New Expense"))
        }
        model.didUseCurrency(currency, wasChosen: draft.chosenCurrency != nil, account: account)
    }

    private var category: Category? {
        draft.categoryID.flatMap { try? data?.container.viewContext.existingObject(with: $0) as? Category }
    }
}

extension View {
    /// What every amount field bound to a form needs: only an amount or a sum, in the currency's decimals, with rates ready.
    func amountField(of form: TransactionForm) -> some View {
        modifier(FormAmountField(form: form))
    }
}

private struct FormAmountField: ViewModifier {
    @ObservedObject var form: TransactionForm

    func body(content: Content) -> some View {
        content
            .sanitizingSum($form.draft.amountText, currencyCode: form.currency, stored: form.original.amountText)
            // Opening a saved one isn't a change of currency.
            .fittingAmount($form.draft.amountText, to: form.currency) { form.editingID != nil && form.draft.chosenCurrency == nil }
            .onChange(of: form.currency) { _, code in form.currencyChanged(to: code) }
    }
}

extension TransactionForm {
    fileprivate func currencyChanged(to code: String) {
        if code != mainCurrency.uppercased() { data?.ensureLatestExchangeRates() }
    }
}
