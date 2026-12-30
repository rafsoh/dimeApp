//
//  CategorySheet.swift
//  DimeMac
//
//  New Category and Edit Category, and the question asked before one is deleted. The same sheet opens from
//  onboarding, Settings, the transaction editor and the menu bar's quick add.
//

import CoreData
import SwiftUI

struct CategorySheet: View {
    /// The category being edited, or nil for a new one.
    var editing: Category?
    /// The kind a new one must be, or nil to let the person choose.
    var fixedIncome: Bool?
    /// The kind chosen to begin with, when the person can choose.
    var startsWithIncome = false
    /// Closes it where it isn't a sheet, as in the menu bar.
    var close: (() -> Void)?
    /// Called with the category once it's saved.
    var onSave: (Category) -> Void = { _ in }

    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var income = false
    @State private var colour = ""
    @State private var problem: String?
    @State private var confirmsDelete = false
    @FocusState private var nameFocused: Bool

    private var isIncome: Bool { editing?.income ?? fixedIncome ?? income }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !emoji.isEmpty
    }

    private var usedColours: [String] {
        data.getAllCategories(income: false).filter { $0 != editing }.map(\.wrappedColour)
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(editing == nil ? "New Category" : "Edit Category").dmText(.body, .semibold)
            EmojiTileButton(emoji: $emoji, size: 64, colour: isIncome || colour.isEmpty ? DM.track : Color(dimeColour: colour).opacity(0.2))
            VStack(spacing: 10) {
                if editing == nil && fixedIncome == nil {
                    Segmented(options: [(false, "Expense"), (true, "Income")], selection: $income, fills: true)
                }
                FieldBox(isFocused: nameFocused) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .accessibilityIdentifier("categoryName")
                }
            }
            // Income categories have no colour of their own. Where the kind can change, the space stays, so the
            // sheet keeps its height.
            if !(isIncome && (editing != nil || fixedIncome != nil)) {
                CategoryColours(selection: $colour, used: usedColours)
                    .opacity(isIncome ? 0 : 1)
                    .disabled(isIncome)
                    .accessibilityHidden(isIncome)
            }
            Text(problem ?? " ")
                .dmText(.detail)
                .foregroundStyle(DM.over)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if editing != nil {
                    Button("Delete") { confirmsDelete = true }.buttonStyle(SecondaryButtonStyle(destructive: true))
                }
                Spacer()
                Button("Cancel", action: finish).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add" : "Save", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .dmSheet(width: 400)
        .onAppear(perform: load)
        .onChange(of: name) { problem = nil }
        .onChange(of: emoji) { problem = nil }
        .onChange(of: income) { problem = nil }
        .sheet(isPresented: $confirmsDelete) {
            if let editing {
                DeleteCategorySheet(category: editing) { finish() }.environmentObject(data)
            }
        }
    }

    private func load() {
        if let editing {
            name = editing.wrappedName
            emoji = editing.wrappedEmoji
            colour = editing.wrappedColour
        } else {
            income = startsWithIncome
            colour = MacOnboardingCategories.nextColour(used: usedColours)
        }
        DispatchQueue.main.async { nameFocused = true }
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }

    private func save() {
        guard canSave else { return }
        let result: Result<Category, CategoryProblem>
        if let editing {
            // Deleted meanwhile, say on the iPhone.
            guard editing.managedObjectContext != nil, !editing.isDeleted else {
                problem = String(localized: "This category was deleted on another device.")
                return
            }
            result = data.updateCategory(editing, name: name, emoji: emoji, colour: colour)
        } else {
            result = data.addCategory(name: name, emoji: emoji, colour: colour, income: isIncome)
        }
        switch result {
        case let .success(category):
            onSave(category)
            finish()
        case let .failure(failure):
            problem = failure.message
        }
    }
}

/// The iPhone's 24 category colours, in two rows. Ones other categories use are dimmed and can't be picked, until all
/// are in use. A colour from elsewhere, such as an older version of Dime, gets its own swatch at the end.
struct CategoryColours: View {
    @Binding var selection: String
    let used: [String]

    var body: some View {
        let palette = MacOnboardingCategories.palette
        let canReuse = Set(palette).isSubset(of: Set(used))
        let colours = selection.isEmpty || palette.contains(selection) ? palette : palette + [selection]
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 4), count: 12), alignment: .leading, spacing: 4) {
            ForEach(colours, id: \.self) { colour in
                let isOn = colour == selection
                let isAvailable = canReuse || isOn || !used.contains(colour)
                Button { selection = colour } label: {
                    Circle()
                        .fill(Color(dimeColour: colour))
                        .frame(width: 18, height: 18)
                        .frame(width: 26, height: 26)
                        .overlay(Circle().strokeBorder(isOn ? DM.ink : .clear, lineWidth: 2))
                        .opacity(isAvailable ? 1 : 0.2)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!isAvailable)
                .help(isAvailable ? "" : String(localized: "Another category uses this colour"))
                .accessibilityLabel(Text("Colour \((colours.firstIndex(of: colour) ?? 0) + 1)"))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Asked before a category is deleted, everywhere it can be. With transactions in it, they either move to another
/// category of the same kind (or to none), or go with it, as on the iPhone.
struct DeleteCategorySheet: View {
    @ObservedObject var category: Category
    var onDelete: () -> Void = {}

    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss
    @State private var deletesTransactions = false
    @State private var destination: NSManagedObjectID?

    var body: some View {
        // Still drawn for a moment after it's deleted, while the sheet closes.
        let isGone = category.isDeleted || category.managedObjectContext == nil
        let count = isGone ? 0 : category.transactionCount
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isGone ? "" : String(localized: "Delete ‘\(category.wrappedName)’?")).dmText(.heading)
                Text(isGone ? "" : message(count)).dmText(.body).foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if count > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        RadioButton(title: String(localized: "Move to"), isOn: !deletesTransactions) { deletesTransactions = false }
                        MenuField(options: [(NSManagedObjectID?.none, String(localized: "No Category"))] + others.map {
                            (Optional($0.objectID), $0.wrappedName)
                        }, selection: Binding(get: { destination }, set: { destination = $0; deletesTransactions = false }),
                        emojis: Dictionary(others.map { (Optional($0.objectID), $0.wrappedEmoji) }, uniquingKeysWith: { first, _ in first }))
                    }
                    RadioButton(title: count == 1 ? String(localized: "Delete it") : String(localized: "Delete them"), isOn: deletesTransactions) {
                        deletesTransactions = true
                    }
                }
                if (category.transactions as? Set<Transaction> ?? []).contains(where: { !$0.isGone && $0.recurringType > 0 }) {
                    Text(verbatim: deletesTransactions ? RepeatNote.repeatsStop : RepeatNote.repeatsContinue)
                        .dmText(.detail).foregroundStyle(DM.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Delete Category", action: delete).buttonStyle(SecondaryButtonStyle(destructive: true))
            }
        }
        .dmSheet(width: 380)
    }

    private var others: [Category] {
        category.isDeleted ? [] : data.getAllCategories(income: category.income).filter { $0 != category }
    }

    private func message(_ count: Int) -> String {
        let transactions: String
        switch count {
        case 0: transactions = String(localized: "This can’t be undone.")
        case 1: transactions = String(localized: "It has 1 transaction. What should happen to it?")
        default: transactions = String(localized: "It has \(count) transactions. What should happen to them?")
        }
        var parts: [String] = []
        if category.budget != nil { parts.append(String(localized: "Its budget is deleted too.")) }
        // A group is never empty, so its last category takes it along.
        if let group = CategoryGroupEditor(context: data.container.viewContext).groupEmptied(byTaking: category) {
            parts.append(group.budget == nil ? String(localized: "It’s the last category in \(group.wrappedName), so the group goes too.")
                : String(localized: "It’s the last category in \(group.wrappedName), so the group and its budget go too."))
        }
        return (parts + [transactions]).joined(separator: " ")
    }

    private func delete() {
        let target = destination.flatMap { try? data.container.viewContext.existingObject(with: $0) as? Category }
        _ = CategoryGroupEditor(context: data.container.viewContext).categoryWillBeDeleted(category)
        data.deleteCategory(category, fate: deletesTransactions ? .delete : .move(to: target))
        dismiss()
        onDelete()
    }
}

extension CategoryProblem {
    var message: String {
        switch reason {
        case .duplicate: return String(localized: "You already have this category.")
        case .duplicateEmoji: return String(localized: "Another category uses this emoji.")
        case .duplicateName: return String(localized: "Another category has this name.")
        case .missingEmoji: return String(localized: "Choose an emoji.")
        default: return String(localized: "Enter a name.")
        }
    }
}
