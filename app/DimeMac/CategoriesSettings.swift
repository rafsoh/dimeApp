//
//  CategoriesSettings.swift
//  DimeMac
//
//  Settings > Categories: add, edit, reorder and delete categories, and add suggested ones, as on the iPhone.
//

import CoreData
import SwiftUI

struct CategoriesSettings: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @AppStorage("categorySuggestions", store: dimeDefaults) private var showsSuggestions = true
    @State private var income = false
    @State private var showsNew = false
    @State private var editing: Category?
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

        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Segmented(options: [(false, "Expenses"), (true, "Income")], selection: $income)
                Spacer()
                Button {
                    showsNew = true
                } label: {
                    HStack(spacing: 5) {
                        DimeIcon("plus", size: 13)
                        Text("New Category")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("newCategory")
            }

            // A List, for its own drag to reorder.
            List {
                ForEach(rows) { row in
                    switch row {
                    case let .category(category): categoryRow(category, in: categories)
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
            .padding(6)
            .background(DM.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DM.line, lineWidth: 1))
        }
        .padding(.horizontal, 40)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .sheet(isPresented: $showsNew) {
            CategorySheet(startsWithIncome: income, onSave: { income = $0.income }).environmentObject(data)
        }
        .sheet(item: $editing) { category in
            CategorySheet(editing: category).environmentObject(data)
        }
        .sheet(item: $deleting) { category in
            DeleteCategorySheet(category: category).environmentObject(data)
        }
    }

    private func categoryRow(_ category: Category, in categories: [Category]) -> some View {
        let index = categories.firstIndex(of: category) ?? 0
        return HStack(spacing: 10) {
            EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour, size: 24)
            Text(category.wrappedName).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 12)
            Text(category.transactionCount == 1 ? String(localized: "1 transaction") : String(localized: "\(category.transactionCount) transactions"))
                .font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .rowBackground()
        .contentShape(Rectangle())
        .onTapGesture { editing = category }
        .contextMenu {
            Button("Edit…") { editing = category }
            Divider()
            Button("Move Up") { move(index, to: index - 1, in: categories) }.disabled(index == 0)
            Button("Move Down") { move(index, to: index + 1, in: categories) }.disabled(index == categories.count - 1)
            Divider()
            Button("Delete…", role: .destructive) { deleting = category }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("category-\(category.wrappedName)")
        .accessibilityAction { editing = category }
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
            Text("Suggested").font(.system(size: 12, weight: .medium)).foregroundStyle(DM.secondary)
            Spacer()
            Button(showsSuggestions ? "Hide" : "Show") { showsSuggestions.toggle() }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(DM.secondary)
                .accessibilityLabel(showsSuggestions ? Text("Hide Suggestions") : Text("Show Suggestions"))
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .frame(height: 40)
    }

    private func suggestionRow(_ suggestion: SuggestedCategory, existing: [Category]) -> some View {
        Button {
            _ = data.addCategory(name: localizedName(suggestion), emoji: suggestion.emoji,
                                 colour: MacOnboardingCategories.nextColour(used: existing.map(\.wrappedColour)), income: income)
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DM.track).frame(width: 24, height: 24)
                    .overlay(Text(suggestion.emoji).font(.system(size: 14)))
                Text(localizedName(suggestion)).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 12)
                DimeIcon("plus", size: 13).foregroundStyle(DM.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .rowBackground()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Add \(localizedName(suggestion))"))
    }
}
