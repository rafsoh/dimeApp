//
//  CategoriesSettings.swift
//  DimeMac
//
//  Settings > Categories: add, reorder and delete categories, and add suggested ones, as on the iPhone. A category
//  opens in place to change its name, emoji and colour.
//

import CoreData
import SwiftUI

struct CategoriesSettings: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @AppStorage("categorySuggestions", store: dimeDefaults) private var showsSuggestions = true
    @State private var income = false
    @TracksIncome private var tracksIncome
    @State private var showsNew = false
    /// The open one. What's typed is kept in `draft` until it closes.
    @State private var editing: Category?
    @State private var draft = CategoryDraft()
    @FocusState private var nameFocused: Bool
    @State private var deleting: Category?

    /// What the list draws. Groups can join as another case, with their categories under them.
    private enum Row: Identifiable {
        case category(Category)

        var id: NSManagedObjectID {
            switch self {
            case let .category(category): return category.objectID
            }
        }
    }

    var body: some View {
        let _ = model.revision
        let categories = data.getAllCategories(income: income)
        let rows = categories.map(Row.category)
        let suggestions = suggestions(for: categories)

        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if tracksIncome {
                    Segmented(options: [(false, "Expenses"), (true, "Income")], selection: Binding(get: { income }, set: { if close() { income = $0 } }))
                } else {
                    Text("Expenses").dmText(.body, .medium)
                }
                Spacer()
                Button {
                    if close() { showsNew = true }
                } label: {
                    HStack(spacing: 6) {
                        DimeIcon("plus", size: 14)
                        Text("New Category")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("newCategory")
            }
            .padding(.horizontal, DM.rowInset)

            // A List, for its own drag to reorder.
            ScrollViewReader { scroller in
                List {
                    ForEach(rows) { row in
                        switch row {
                        case let .category(category):
                            if editing == category {
                                openRow(category, in: categories)
                            } else {
                                CategoryListRow(category: category) { if close() { open(category) } }
                                    .contextMenu { menu(category, in: categories) }
                            }
                        }
                    }
                    .onMove { source, destination in
                        var ids = rows.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        data.reorderCategories(ids, income: income)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)

                    if !suggestions.isEmpty {
                        suggestionsHeader
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        if showsSuggestions {
                            ForEach(suggestions, id: \.self) { suggestion in suggestionRow(suggestion, existing: categories) }
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .environment(\.defaultMinListRowHeight, DM.row)
                // A List insets its rows by this much, whatever their own insets are.
                .padding(.horizontal, -8)
                .onChange(of: editing) { _, category in
                    guard let id = category?.objectID else { return }
                    DispatchQueue.main.async { withAnimation(DMMotion.open) { scroller.scrollTo(id) } }
                }
            }
        }
        .padding(.horizontal, 40 - DM.rowInset)
        .padding(.top, 12)
        .onDisappear { _ = close() }
        .sheet(isPresented: $showsNew) {
            CategorySheet(fixedIncome: tracksIncome ? nil : false, startsWithIncome: income, onSave: { income = $0.income }).environmentObject(data)
        }
        .sheet(item: $deleting) { category in
            DeleteCategorySheet(category: category).environmentObject(data)
        }
    }

    // MARK: Editing in place

    private func open(_ category: Category) {
        draft = CategoryDraft(category)
        withAnimation(DMMotion.open) { editing = category }
        DispatchQueue.main.async {
            nameFocused = true
            DispatchQueue.main.async { FieldEditor.settle() }
        }
    }

    /// Saves the open category and closes it. False when it can't be saved, and it stays open to say why.
    private func close() -> Bool {
        guard let category = editing else { return true }
        // Deleted meanwhile, say on the iPhone.
        let isGone = category.isDeleted || category.managedObjectContext == nil
        if !isGone, draft.isChanged(from: category),
           case let .failure(failure) = data.updateCategory(category, name: draft.name, emoji: draft.emoji, colour: draft.colour) {
            draft.problem = failure.message
            return false
        }
        withAnimation(DMMotion.open) { editing = nil }
        return true
    }

    private func openRow(_ category: Category, in categories: [Category]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                EmojiTileButton(emoji: $draft.emoji, size: DM.tile, colour: category.income ? DM.trackOnCard : Color(dimeColour: draft.colour).opacity(0.2))
                TextField("Name", text: $draft.name)
                    .textFieldStyle(.plain)
                    .dmText(.heading)
                    .focused($nameFocused)
                    // Clicked into again, after the emoji picker say.
                    .onChange(of: nameFocused) { _, isFocused in
                        if isFocused { DispatchQueue.main.async { FieldEditor.settle(movesCursor: false) } }
                    }
                    .onSubmit { _ = close() }
                    .accessibilityIdentifier("categoryName")
                IconButton(symbol: "trash", help: String(localized: "Delete…")) { deleting = category }
            }
            // Income categories have no colour of their own.
            if !category.income {
                CategoryColours(selection: $draft.colour, used: categories.filter { $0 != category }.map(\.wrappedColour))
                    .padding(.leading, DM.tile + 8)
            }
            if let problem = draft.problem {
                Text(problem).dmText(.detail).foregroundStyle(DM.over).padding(.leading, DM.tile + 12)
            }
        }
        .padding(DM.rowInset)
        .dmCard()
        // Room for the card's shadow, which the list would cut off.
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .onExitCommand { withAnimation(DMMotion.open) { editing = nil } }
        .onChange(of: draft.name) { draft.problem = nil }
        .onChange(of: draft.emoji) { draft.problem = nil }
    }

    @ViewBuilder private func menu(_ category: Category, in categories: [Category]) -> some View {
        let index = categories.firstIndex(of: category) ?? 0
        Button("Edit") { if close() { open(category) } }
        Divider()
        Button("Move Up") { move(index, to: index - 1, in: categories) }.disabled(index == 0)
        Button("Move Down") { move(index, to: index + 1, in: categories) }.disabled(index == categories.count - 1)
        Divider()
        Button("Delete…", role: .destructive) { deleting = category }
    }

    private func move(_ index: Int, to target: Int, in categories: [Category]) {
        guard categories.indices.contains(target) else { return }
        var ids = categories.map(\.objectID)
        ids.swapAt(index, target)
        data.reorderCategories(ids, income: income)
    }

    // MARK: Suggestions

    /// The iPhone's suggestions whose name and emoji aren't used yet.
    private func suggestions(for categories: [Category]) -> [SuggestedCategory] {
        let names = Set(categories.map(\.wrappedName))
        let emojis = Set(categories.map(\.wrappedEmoji))
        return (income ? SuggestedCategory.incomes : SuggestedCategory.expenses).filter {
            !names.contains($0.name) && !names.contains(localizedName($0)) && !emojis.contains($0.emoji)
        }
    }

    private func localizedName(_ suggestion: SuggestedCategory) -> String {
        NSLocalizedString(suggestion.name, comment: "category name")
    }

    private var suggestionsHeader: some View {
        HStack {
            Text("Suggested").dmText(.detail, .medium).foregroundStyle(DM.secondary)
            Spacer()
            Button(showsSuggestions ? "Hide" : "Show") { showsSuggestions.toggle() }
                .buttonStyle(.plain)
                .dmText(.detail)
                .foregroundStyle(DM.secondary)
                .accessibilityLabel(showsSuggestions ? Text("Hide Suggestions") : Text("Show Suggestions"))
        }
        .padding(.horizontal, DM.rowInset)
        .padding(.top, 12)
        .frame(height: 40)
    }

    private func suggestionRow(_ suggestion: SuggestedCategory, existing: [Category]) -> some View {
        Button {
            _ = data.addCategory(name: localizedName(suggestion), emoji: suggestion.emoji,
                                 colour: MacOnboardingCategories.nextColour(used: existing.map(\.wrappedColour)), income: income)
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: DM.radius, style: .continuous).fill(DM.track).frame(width: DM.tile, height: DM.tile)
                    .overlay(EmojiGlyph(emoji: suggestion.emoji, slot: 18))
                Text(localizedName(suggestion)).dmText(.body).lineLimit(1)
                Spacer(minLength: 12)
                DimeIcon("plus", size: 16).foregroundStyle(DM.secondary)
            }
            .padding(.horizontal, DM.rowInset)
            .frame(height: 36)
            .rowBackground()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Add \(localizedName(suggestion))"))
    }
}

/// What's been changed about the open category.
private struct CategoryDraft {
    var name = ""
    var emoji = ""
    var colour = ""
    var problem: String?

    init() {}

    init(_ category: Category) {
        name = category.wrappedName
        emoji = category.wrappedEmoji
        colour = category.wrappedColour
    }

    func isChanged(from category: Category) -> Bool {
        name != category.wrappedName || emoji != category.wrappedEmoji || colour != category.wrappedColour
    }
}

private struct CategoryListRow: View {
    @ObservedObject var category: Category
    let onOpen: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        HStack(spacing: 12) {
            EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour)
            Text(category.wrappedName).dmText(.body, .medium).lineLimit(1)
            Spacer(minLength: 12)
            // The handle takes the count's place while the pointer is over the row, so nothing moves.
            Text(category.transactionCount == 1 ? String(localized: "1 transaction") : String(localized: "\(category.transactionCount) transactions"))
                .dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
                .opacity(isHovered ? 0 : 1)
                .overlay(alignment: .trailing) {
                    Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .medium)).foregroundStyle(DM.secondary)
                        .opacity(isHovered ? 1 : 0)
                        .help("Drag to reorder")
                }
        }
        .padding(.horizontal, DM.rowInset)
        .frame(height: height)
        .background(isHovered ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("category-\(category.wrappedName)")
        .accessibilityAction { onOpen() }
    }
}
