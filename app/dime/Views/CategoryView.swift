//
//  CategoryView.swift
//  xpenz
//
//  Created by Rafael Soh on 10/5/22.
//

import Combine
import CoreHaptics
import SwiftUI
import UIKit

enum CategoryViewMode {
    case welcome, settings, transaction
}

struct CategoryView: View {
    var mode: CategoryViewMode
//    @Environment(\.colorScheme) var colorScheme
    @State var income = false
    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true

    @State var newCategory = false

    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", false)) private var expenseCategories: FetchedResults<Category>

    var body: some View {
        switch mode {
        case .settings:
            content
                .modifier(SettingsPageHeader(title: "Categories"))
        case .welcome, .transaction:
            if #available(iOS 16.0, *) {
                NavigationStack { content }
            } else {
                NavigationView { content }
                    .navigationViewStyle(.stack)
            }
        }
    }

    private var content: some View {
        CategoryListView(income: $income, mode: mode)
            .bottomBar {
                HStack(spacing: 12) {
                    if incomeTracking {
                        GlassSegmentedPicker(selection: $income, options: [
                            (value: false, title: "Expense"),
                            (value: true, title: "Income")
                        ])
                    }

                    Spacer(minLength: 0)

                    Button {
                        newCategory = true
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
                }
                .padding(.horizontal, .settingsPageInset)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
        .diagnosedSheet("newCategory", isPresented: $newCategory) {
            if #available(iOS 16.0, *) {
                NewCategoryAlert(income: $income, bottomSpacers: false)
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.hidden)
            } else {
                NewCategoryAlert(income: $income, bottomSpacers: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard, edges: .all)
        .background(Color.PrimaryBackground)
    }
}

struct CategoryListView: View {
    @Binding var income: Bool
    var mode: CategoryViewMode

    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
    @Environment(\.dismiss) var dismiss
    @Environment(\.managedObjectContext) var moc
    @ObservedObject var dataController = DataController.shared

    @AppStorage("categorySuggestions", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showSuggestions: Bool = true
    @State var suggestionsToast = false

    @FetchRequest private var categories: FetchedResults<Category>

    @State var isEditing = false

    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)]) private var allCategories: FetchedResults<Category>

    /// Onboarding goes on from categories to accounts.
    @State private var showsAccountsStep = false

    // delete mode
    @State private var toDelete: Category?
    var alertMessage: String {
        "Delete '" + (toDelete?.wrappedName ?? "") + "'?"
    }

    // edit mode
    @State private var toEdit: Category?

    var sectionHeader: LocalizedStringKey {
        if income {
            return "Income Categories"
        } else {
            return "Expense Categories"
        }
    }

    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    private var categoriesHeader: some View {
        HStack {
            Text(sectionHeader)

            Spacer()

            if categories.count > 1 {
                SectionHeaderButton(
                    title: isEditing ? "Done" : "Reorder",
                    systemImage: isEditing ? "checkmark" : "arrow.up.arrow.down",
                    color: isEditing ? Color.IncomeGreen : Color.SubtitleText
                ) {
                    withAnimation {
                        isEditing.toggle()
                    }
                }
            }
        }
        .font(.app(.subheadline, weight: .semibold))
        .frame(height: 32)
        .foregroundColor(Color.SubtitleText)
        .textCase(.uppercase)
        .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
    }

    private var emptyState: some View {
        EmptyStateView(systemImage: "square.grid.2x2", title: LocalizedStringKey(income ? "no_income_categories" : "no_expense_categories"))
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            switch mode {
            case .transaction:
                Button {
                    dismiss()
                } label: {
                    Label("Close", systemImage: "xmark")
                }
            case .welcome, .settings:
                EmptyView()
            }
        }

        ToolbarItemGroup(placement: .navigationBarTrailing) {
            switch mode {
            case .welcome:
                Button {
                    showsAccountsStep = true
                } label: {
                    Label("Continue", systemImage: "arrow.right")
                }
                .prominentToolbarButton(tint: Color.IncomeGreen, isProminent: !allCategories.isEmpty)
                .disabled(allCategories.isEmpty)
            case .settings, .transaction:
                EmptyView()
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack {
                if #available(iOS 16.0, *) {
                    List {
                        Section(header: categoriesHeader) {
                            if categories.isEmpty {
                                if showSuggestions {
                                    emptyState
                                        .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                                }
                            } else {
                                ForEach(categories) { category in
                                    HStack(spacing: 10) {
                                        Text(category.wrappedEmoji)
                                            .font(.app(.subheadline))
                                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                                            .font(.system(size: 15))
                                        Text(category.wrappedName)
                                            .font(.app(.body))
                                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                                            .font(.app(size: 18.5, weight: .regular))
                                            .lineLimit(1)
                                            .foregroundColor(toDelete == category ? Color.AlertRed : Color.PrimaryText)

                                        Spacer()

                                        if !income {
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(Color(hex: category.wrappedColour))
                                                .frame(width: 20, height: 20)
                                        }
                                    }
                                    .frame(minHeight: .settingsRowHeight)
                                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
                                    .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                                    .listRowSeparatorTint(Color.Outline)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        toEdit = category
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button {
                                            toDelete = category
                                        } label: {
                                            Image(systemName: "trash.fill")
                                        }
                                        .tint(Color.AlertRed)
                                    }
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            toEdit = category
                                        } label: {
                                            Image(systemName: "pencil")
                                        }
                                        .tint(Color("Yellow"))
                                    }
                                }
                                .onMove(perform: moveItem)
                            }

//                                .onDelete(perform: deleteItem)
                        }

                        SuggestedCategoriesView(income: income)
                    }
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.hidden)
                    .environment(\.editMode, .constant(self.isEditing ? EditMode.active : EditMode.inactive))
                    .environment(\.defaultMinListRowHeight, .settingsRowHeight)
                    .settingsListMargins()
                } else {
                    List {
                        Section(header: categoriesHeader) {
                            if categories.isEmpty {
                                if showSuggestions {
                                    emptyState
                                        .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                                }
                            } else {
                                ForEach(categories) { category in
                                    HStack(spacing: 10) {
                                        Text(category.wrappedEmoji)
                                            .font(.app(.subheadline))
                                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                                            .font(.system(size: 15))
                                        Text(category.wrappedName)
                                            .font(.app(.body))
                                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                                            .font(.app(size: 18.5, weight: .regular))
                                            .lineLimit(1)
                                            .foregroundColor(toDelete == category ? Color.AlertRed : Color.PrimaryText)

                                        Spacer()

                                        if !income {
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(Color(hex: category.wrappedColour))
                                                .frame(width: 20, height: 20)
                                        }
                                    }
                                    .frame(minHeight: .settingsRowHeight)
                                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
                                    .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                                    .listRowSeparatorTint(Color.Outline)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        toEdit = category
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button {
                                            toDelete = category
                                        } label: {
                                            Image(systemName: "trash.fill")
                                        }
                                        .tint(Color.AlertRed)
                                    }
                                    .swipeActions(edge: .leading) {
                                        Button {
                                            toEdit = category
                                        } label: {
                                            Image(systemName: "pencil")
                                        }
                                        .tint(Color("Yellow"))
                                    }
                                }
                                .onMove(perform: moveItem)
                            }

//                                .onDelete(perform: deleteItem)
                        }

                        SuggestedCategoriesView(income: income)
                    }
                    .environment(\.editMode, .constant(self.isEditing ? EditMode.active : EditMode.inactive))
                    .environment(\.defaultMinListRowHeight, .settingsRowHeight)
                    .settingsListMargins()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if categories.isEmpty && !showSuggestions {
                emptyState
                    .allowsHitTesting(false)
            }
        }
        .background(Color.PrimaryBackground)
        // In Settings the page header shows the title, and the bar only appears on the iPhone Duo for its back button.
        .navigationTitle(mode == .settings ? Text(verbatim: "") : Text("Categories"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .modifier(OnboardingAccountsStep(isPresented: $showsAccountsStep))
        #if DEBUG
        .onAppear {
            // `-onboarding accounts` goes on to onboarding's accounts step, for screenshots (see ContentView).
            let arguments = ProcessInfo.processInfo.arguments
            if mode == .welcome, let index = arguments.firstIndex(of: "-onboarding"), index + 1 < arguments.count, arguments[index + 1] == "accounts" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showsAccountsStep = true
                }
            }
        }
        #endif
        .tint(Color.PrimaryText)
        .diagnosedSheet("deleteCategory", item: $toDelete) { category in
            DeleteCategoryAlert(toDelete: category, deleted: .constant(false))
        }
        .diagnosedSheet("editCategory", item: $toEdit, onDismiss: {
            toEdit = nil
        }) { category in
            if #available(iOS 16.0, *) {
                EditCategoryAlert(toEdit: category, bottomSpacers: false)
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.hidden)
            } else {
                EditCategoryAlert(toEdit: category, bottomSpacers: true)
            }
        }
        .onChange(of: showSuggestions) { newValue in
            if !newValue {
                Toasts.shared.show(.done("Suggestions Hidden", systemImage: "eye.slash"))
            }
        }
    }

    private func moveItem(at sets: IndexSet, destination: Int) {
        let itemToMove = sets.first!

        if itemToMove < destination {
            var startIndex = itemToMove + 1
            let endIndex = destination - 1
            var startOrder = categories[itemToMove].order
            while startIndex <= endIndex {
                categories[startIndex].order = startOrder
                startOrder = startOrder + 1
                startIndex = startIndex + 1
            }
            categories[itemToMove].order = startOrder
        } else if destination < itemToMove {
            var startIndex = destination
            let endIndex = itemToMove - 1
            var startOrder = categories[destination].order + 1
            let newOrder = categories[destination].order
            while startIndex <= endIndex {
                categories[startIndex].order = startOrder
                startOrder = startOrder + 1
                startIndex = startIndex + 1
            }
            categories[itemToMove].order = newOrder
        }

        do {
            dataController.save()
        } catch {
            print(error.localizedDescription)
        }
    }

    init(income: Binding<Bool>, mode: CategoryViewMode) {
        _categories = FetchRequest<Category>(sortDescriptors: [
            SortDescriptor(\.order)
        ], predicate: NSPredicate(format: "income = %d", income.wrappedValue))

        _income = income
        self.mode = mode
    }
}

struct NewCategoryAlert: View {
    @Binding var income: Bool
    let budgetMode: Bool
    let bottomSpacers: Bool

    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true

    @Environment(\.dismiss) var dismiss
    @Environment(\.managedObjectContext) var moc
    @Environment(\.colorScheme) var systemColorScheme
    @ObservedObject var dataController = DataController.shared

    // existing categories

    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", false)) private var expenseCategories: FetchedResults<Category>
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", true)) private var incomeCategories: FetchedResults<Category>
    @State private var availableColours: [String] = Color.colorArray

    // state
    @State private var newName = ""
    @State private var newEmoji = ""
    /// Whether the colours show in place of the keyboard.
    @State private var showingColourPicker = false
    @State private var selectedColour: String = "#FFFFFF"
    /// Which field has focus: the emoji, the name, or the colours, which show in place of the keyboard.
    /// Kept by hand rather than with SwiftUI's focus, which doesn't follow these UIKit fields: it fought the
    /// colours for focus and left no field focused.
    @State private var focusedField = CategoryEditorField.emoji
    /// Raised to bring the emoji keyboard back, such as after a missing emoji.
    @State private var emojiFocusRequest = 0
    /// Raised to bring the name's keyboard back, such as after a colour is picked.
    @State private var nameFocusRequest = 0

    @State var outcome = CategoryError.none

    var addButtonDisabled: Bool {
        return newName.trimmingCharacters(in: .whitespacesAndNewlines) == "" || newEmoji == ""
    }

    /// Colours other expense categories use, which the colours dim.
    var usedColours: [String] {
        expenseCategories.map(\.wrappedColour)
    }

//    @State var isFetching = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()
            }
            .frame(height: 44)
            .overlay {
                if budgetMode {
                    CategoryEditorTitle(title: "Expense Category")
                } else if !incomeTracking {
                    CategoryEditorTitle(title: income ? "Income Category" : "Expense Category")
                } else {
                    GlassSegmentedPicker(selection: $income, options: [
                        (value: false, title: "Expense"),
                        (value: true, title: "Income")
                    ])
                }
            }

            Spacer(minLength: 16)

            ZStack {
                EmojiTextField(text: $newEmoji, focusRequest: emojiFocusRequest) {
                    focusedField = .emoji
                }
                    .onChange(of: newEmoji) { value in
                        // Only the newest emoji stays. Written only when that changes anything, so the emoji
                        // keyboard isn't handed its own text back while it works.
                        let single = String(value.onlyEmoji().suffix(1))
                        if single != value {
                            newEmoji = single
                        }
                    }
                    .font(.system(size: 160))
                    .padding(8)
                    .frame(width: 96, height: 96, alignment: .center)

                if newEmoji == "" {
                    Image("emoji-happy")
                        .resizable()
                        .foregroundColor(Color.PrimaryText)
                        .frame(width: 38, height: 38, alignment: .center)
                        .allowsHitTesting(false)
                }
            }
            .glassField(in: RoundedRectangle(cornerRadius: 28, style: .continuous), isFocused: focusedField == .emoji)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                    if !income {
                        CategoryColourTile(selection: $selectedColour, isActive: $showingColourPicker, used: usedColours) {
                            nameFocusRequest += 1
                        }
                        .onChange(of: showingColourPicker) { showing in
                            if showing {
                                focusedField = .colour
                            }
                        }
                    }

                    NormalTextField(text: $newName, placeholder: "Category Name", focusRequest: nameFocusRequest, onFocus: {
                        focusedField = .name
                    }, action: verification)
                        .foregroundColor(Color.PrimaryText)
                        .padding(.horizontal, 18)
                        .frame(height: 50)
                        .glassField(in: Capsule(), isFocused: focusedField == .name)

                    CategoryConfirmButton(systemImage: "plus", accessibilityLabel: "Add Category", action: verification)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: bottomSpacers ? 350 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .onChange(of: income) { newValue in
            // Income categories have no colour, so the colours give way to the name's keyboard.
            if newValue, showingColourPicker {
                nameFocusRequest += 1
            }
        }
        #if DEBUG
        .onAppear {
            // Screenshots of focus moving away from the colours, removed before merging: `-categoryEditor colours`
            // shows the colours, and `name` or `emoji` then moves focus to that field, as tapping it does.
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-categoryEditor"), index + 1 < arguments.count else { return }
            let step = arguments[index + 1]

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                showingColourPicker = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                if step == "name" {
                    nameFocusRequest += 1
                } else if step == "emoji" {
                    emojiFocusRequest += 1
                }
            }
        }
        #endif
        .onAppear {
            if !income {
                expenseCategories.forEach { category in
                    if availableColours.contains(category.wrappedColour) {
                        availableColours.remove(at: availableColours.firstIndex(of: category.wrappedColour) ?? 0)
                    }
                }

                if availableColours.isEmpty {
                    selectedColour = Color.nextExpenseColour(used: expenseCategories.map(\.wrappedColour))
                } else {
                    selectedColour = availableColours[0]
                }
            }
        }
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
    }

    func verification() {
        let results = dataController.categoryCheck(name: newName, emoji: newEmoji, income: income)

        outcome = results.error

        if outcome != .none {
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)

            switch outcome {
            case .incomplete:
                Toasts.shared.showProblem("Incomplete Entry", systemImage: "questionmark.app")
            case .missingEmoji:
                Toasts.shared.showProblem("Missing Emoji", systemImage: "person.fill")

                emojiFocusRequest += 1
            case .missingName:
                Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")

                nameFocusRequest += 1
            case .duplicate:
                Toasts.shared.showProblem("Duplicate Found", systemImage: "externaldrive")
            case .duplicateEmoji:
                Toasts.shared.showProblem("Duplicate Emoji", systemImage: "person.fill")

                emojiFocusRequest += 1
            case .duplicateName:
                Toasts.shared.showProblem("Duplicate Name", systemImage: "character.cursor.ibeam")

                nameFocusRequest += 1
            default:
                return
            }

        } else {
            let addedName = newName

            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)

            if income {
                let category = Category(context: moc)
                category.name = newName.trimmingCharacters(in: .whitespaces).capitalized
                category.emoji = newEmoji
                category.dateCreated = Date.now
                category.id = UUID()
                category.colour = "IncomeGreen"
                category.order = results.order
                category.income = true
                dataController.save()

                newName = ""
                newEmoji = ""
            } else {
                let category = Category(context: moc)
                category.name = newName.trimmingCharacters(in: .whitespaces).capitalized
                category.emoji = newEmoji
                category.dateCreated = Date.now
                category.id = UUID()
                category.income = false

                category.colour = selectedColour
                category.order = results.order

                dataController.save()

                newName = ""
                newEmoji = ""

                availableColours = Color.colorArray
                expenseCategories.forEach { category in
                    if availableColours.contains(category.wrappedColour) {
                        availableColours.remove(at: availableColours.firstIndex(of: category.wrappedColour) ?? 0)
                    }
                }

                if availableColours.isEmpty {
                    selectedColour = Color.nextExpenseColour(used: expenseCategories.map(\.wrappedColour))
                } else {
                    selectedColour = availableColours[0]
                }
            }

            if budgetMode {
                dismiss()
                return
            } else {
                emojiFocusRequest += 1
                Toasts.shared.show(.done("Added \(addedName)"))
            }
        }
    }

//    func GPTRecommendations(emoji: String, income: Bool) {
//        guard let url = URL(string: "https://api.openai.com/v1/completions") else {
//            return
//        }
//
//        var request = URLRequest(url: url)
//        request.httpMethod = "POST"
//
//        let parameters: [String:Any] = ["model":"text-davinci-003", "prompt":"What is the likely transaction category name for a \(income ? "income" : "expense") category with the emoji \(emoji)?", "temperature":0.9]
//
//        // Convert parameters into JSON data
//        let postData = try? JSONSerialization.data(withJSONObject: parameters)
//
//        request.httpBody = postData
//        request.addValue("Bearer \(Constants.openAPIKey)", forHTTPHeaderField: "Authorization")
//        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
//
//        isFetching = true
//
//        let task = URLSession.shared.dataTask(with: request) { (data, response, error) in
//            DispatchQueue.main.async {
//
//                if let data = data {
//                    let decoder = JSONDecoder()
//
//                    do {
//                        // Decode data using your model structure
//                        let result = try decoder.decode(OpenAICompletionsResponse.self, from: data)
//                        self.newName = result.choices.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
//                        isFetching = false
//                    } catch {
//                        print("Failed to decode JSON")
//                        isFetching = false
//                    }
//                } else if let error = error {
//                    print("HTTP Request Failed \(error.localizedDescription)")
//                    isFetching = false
//                }
//            }
//        }
//
//        task.resume()
//    }

    init(income: Binding<Bool>, bottomSpacers: Bool, budgetMode: Bool = false) {
        _income = income
        self.budgetMode = budgetMode
        self.bottomSpacers = bottomSpacers
    }
}

struct EditCategoryAlert: View {
    let toEdit: Category

    let bottomSpacers: Bool

    @Environment(\.dismiss) var dismiss
    @Environment(\.managedObjectContext) var moc
    @Environment(\.colorScheme) var systemColorScheme
    @ObservedObject var dataController = DataController.shared

    @Namespace var animation

    // existing categories

    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", false)) private var expenseCategories: FetchedResults<Category>

    // state
    @State private var newName = ""
    @State private var newEmoji = ""
    /// Whether the colours show in place of the keyboard.
    @State private var showingColourPicker = false
    @State private var selectedColour: String = "#FFFFFF"
    /// Which field has focus: the emoji, the name, or the colours, which show in place of the keyboard.
    /// Kept by hand rather than with SwiftUI's focus, which doesn't follow these UIKit fields: it fought the
    /// colours for focus and left no field focused.
    @State private var focusedField = CategoryEditorField.emoji
    /// Raised to bring the emoji keyboard back, such as after a missing emoji.
    @State private var emojiFocusRequest = 0
    /// Raised to bring the name's keyboard back, such as after a colour is picked.
    @State private var nameFocusRequest = 0

    @State var outcome = CategoryError.none

    // delete mode
    @State private var deleteMode = false
    @State private var toDelete: Category?
    var alertMessage: String {
        "Delete '" + (toDelete?.wrappedName ?? "") + "'?"
    }

    /// Colours other expense categories use, which the colours dim.
    var usedColours: [String] {
        var colours = expenseCategories.map(\.wrappedColour)
        if let own = colours.firstIndex(of: toEdit.wrappedColour) {
            colours.remove(at: own)
        }
        return colours
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()

                GlassIconButton(
                    systemName: "trash.fill",
                    accessibilityLabel: "Delete",
                    foreground: Color.AlertRed,
                    tint: Color.AlertRed.opacity(0.2),
                    fallback: Color.AlertRed.opacity(0.23)
                ) {
                    toDelete = toEdit
                }
                .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: toEdit.income ? "Income" : "Expense")
            }

            Spacer(minLength: 16)

            ZStack {
                EmojiTextField(text: $newEmoji, focusRequest: emojiFocusRequest) {
                    focusedField = .emoji
                }
                    .onChange(of: newEmoji) { value in
                        // Only the newest emoji stays. Written only when that changes anything, so the emoji
                        // keyboard isn't handed its own text back while it works.
                        let single = String(value.onlyEmoji().suffix(1))
                        if single != value {
                            newEmoji = single
                        }
                    }
                    .font(.system(size: 160))
                    .padding(8)
                    .frame(width: 96, height: 96, alignment: .center)

                if newEmoji == "" {
                    Image("emoji-happy")
                        .resizable()
                        .foregroundColor(Color.PrimaryText)
                        .frame(width: 38, height: 38, alignment: .center)
                        .allowsHitTesting(false)
                }
            }
            .glassField(in: RoundedRectangle(cornerRadius: 28, style: .continuous), isFocused: focusedField == .emoji)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                    if !toEdit.income {
                        CategoryColourTile(selection: $selectedColour, isActive: $showingColourPicker, used: usedColours) {
                            nameFocusRequest += 1
                        }
                        .onChange(of: showingColourPicker) { showing in
                            if showing {
                                focusedField = .colour
                            }
                        }
                    }

                    NormalTextField(text: $newName, placeholder: "Category Name", focusRequest: nameFocusRequest, onFocus: {
                        focusedField = .name
                    }, action: verification)
                        .foregroundColor(Color.PrimaryText)
                        .padding(.horizontal, 18)
                        .frame(height: 50)
                        .glassField(in: Capsule(), isFocused: focusedField == .name)

                    CategoryConfirmButton(systemImage: "checkmark", accessibilityLabel: "Save Category", action: verification)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: bottomSpacers ? 350 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .diagnosedSheet("deleteCategories", item: $toDelete, onDismiss: {
            toDelete = nil
        }) { category in
            DeleteCategoryAlert(toDelete: category, deleted: $deleteMode)
        }
        .onChange(of: deleteMode) { _ in
            dismiss()
        }
        .onAppear {
            newName = toEdit.wrappedName
            newEmoji = toEdit.wrappedEmoji
            selectedColour = toEdit.wrappedColour
        }
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    toDelete = toEdit
                } label: {
                    Label("Delete", systemImage: "trash.fill")
                }
                .tint(Color.AlertRed)
            }
        }
    }

    func verification() {
        let results = dataController.categoryCheckEdit(name: newName, emoji: newEmoji, toEdit: toEdit)

        outcome = results.error

        if outcome != .none {
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)

            switch outcome {
            case .incomplete:
                Toasts.shared.showProblem("Incomplete Entry", systemImage: "questionmark.app")
            case .missingEmoji:
                Toasts.shared.showProblem("Missing Emoji", systemImage: "person.fill")

                emojiFocusRequest += 1
            case .missingName:
                Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")

                nameFocusRequest += 1
            case .duplicate:
                Toasts.shared.showProblem("Duplicate Found", systemImage: "externaldrive")
            case .duplicateEmoji:
                Toasts.shared.showProblem("Duplicate Emoji", systemImage: "person.fill")

                emojiFocusRequest += 1
            case .duplicateName:
                Toasts.shared.showProblem("Duplicate Name", systemImage: "character.cursor.ibeam")

                nameFocusRequest += 1
            default:
                return
            }

        } else {
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)

            if toEdit.income {
                toEdit.name = newName.trimmingCharacters(in: .whitespaces).capitalized
                toEdit.emoji = newEmoji

                dataController.save()
            } else {
                toEdit.name = newName.trimmingCharacters(in: .whitespaces).capitalized
                toEdit.emoji = newEmoji
                toEdit.colour = selectedColour

                dataController.save()
            }

            Toasts.shared.show(.done("Edited \(newName)"))

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                dismiss()
            }
        }
    }
}

/// Confirms deleting a category. When it has transactions, also asks whether to move them
/// (to another category of the same kind, or to No Category) or delete them with it.
struct DeleteCategoryAlert: View {
    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) var dismiss
    let toDelete: Category
    /// Set when the category is deleted, so a sheet that presented this one can close too.
    @Binding var deleted: Bool

    @FetchRequest private var categories: FetchedResults<Category>
    /// Where transactions go when moved; kept while Delete is picked so switching back restores it.
    @State private var moveTarget: Category?
    @State private var deleting: Bool

    init(toDelete: Category, deleted: Binding<Bool>) {
        self.toDelete = toDelete
        _deleted = deleted
        _moveTarget = State(initialValue: nil)
        _deleting = State(initialValue: false)
        _categories = FetchRequest(
            sortDescriptors: [SortDescriptor(\.order)],
            predicate: NSPredicate(format: "income = %d AND SELF != %@", toDelete.income, toDelete)
        )
    }

    var body: some View {
        let name = toDelete.wrappedName
        let count = toDelete.transactionCount

        if count == 0 {
            ConfirmationSheet(title: "Delete '\(name)'?", message: "This action cannot be undone.") {
                ConfirmationDestructiveButton(action: confirm)
                ConfirmationCancelButton { dismiss() }
            }
        } else {
            ConfirmationSheet(title: "Delete '\(name)'?", message: message(name: name, count: count)) {
                VStack(spacing: 0) {
                    moveRow

                    Divider()
                        .padding(.leading, 34)

                    FateRow(title: rowTitle(count: count), selected: deleting, destructive: true) {
                        deleting = true
                    }
                }
                .settingsSectionRows()
                .padding(.bottom, 14)

                ConfirmationDestructiveButton("Delete Category", action: confirm)
                ConfirmationCancelButton { dismiss() }
            }
            .animation(.easeOut(duration: 0.2), value: deleting)
        }
    }

    private func message(name: String, count: Int) -> LocalizedStringKey {
        if count == 1 {
            return "\(name) has 1 transaction. What should happen to it?"
        }
        return "\(name) has \(count) transactions. What should happen to them?"
    }

    private func rowTitle(count: Int) -> LocalizedStringKey {
        count == 1 ? "Delete it" : "Delete them"
    }

    private var fate: DeleteCategoryFate {
        deleting ? .delete : .move(to: moveTarget)
    }

    private func move(to category: Category?) {
        moveTarget = category
        deleting = false
    }

    private var moveRow: some View {
        let moving = !deleting
        let destination = moveTarget

        return HStack(spacing: 12) {
            FateRow(title: "Move to", selected: moving, destructive: false) {
                deleting = false
            }

            Menu {
                Button {
                    move(to: nil)
                } label: {
                    if moving && destination == nil {
                        Label("No Category", systemImage: "checkmark")
                    } else {
                        Label("No Category", systemImage: Uncategorised.symbol(income: toDelete.income))
                    }
                }

                if !categories.isEmpty {
                    Section(toDelete.income ? "Income Categories" : "Expense Categories") {
                        ForEach(categories, id: \.self) { category in
                            Button {
                                move(to: category)
                            } label: {
                                if moving && destination == category {
                                    Label(category.fullName, systemImage: "checkmark")
                                } else {
                                    Text(category.fullName)
                                }
                            }
                        }
                    }
                }
            } label: {
                MoveDestinationChip(category: destination, income: toDelete.income)
                    .opacity(moving ? 1 : 0.4)
            }
            // Offered the row's spare width first; "Move to" keeps its natural width (see FateRow).
            .layoutPriority(1)
            .accessibilityLabel(Text("Move to"))
            .accessibilityValue(Text(destination?.wrappedName ?? Uncategorised.name))
        }
    }

    private func confirm() {
        let chosen = fate
        let category = toDelete

        deleted = true
        dismiss()

        // Wait for the sheet to close so the row's removal animates on the page underneath.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation {
                dataController.deleteCategory(category, fate: chosen)
            }
        }
    }
}

/// One choice in the delete sheet: a selection mark and a title, filling the row so the whole row is tappable.
struct FateRow: View {
    let title: LocalizedStringKey
    let selected: Bool
    let destructive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(.title3, design: .rounded))
                    .foregroundColor(selected ? (destructive ? Color.AlertRed : Color.PrimaryText) : Color.SubtitleText.opacity(0.5))
                    .frame(width: 22)

                Text(title)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    // Titles are short; the chip beside "Move to" is what gives way when space runs out.
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The chip showing where transactions will move, styled like the import flow's category chip.
private struct MoveDestinationChip: View {
    let category: Category?
    let income: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let category {
                Text(category.wrappedEmoji)
                    .font(.system(.footnote, design: .rounded))

                Text(category.wrappedName)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(Color(hex: category.wrappedColour))
                    .lineLimit(1)
            } else {
                Image(systemName: Uncategorised.symbol(income: income))
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .foregroundColor(Color(hex: Uncategorised.colour))

                Text("No Category")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .foregroundColor(Color.SubtitleText)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background {
            if let category {
                Capsule().fill(Color(hex: category.wrappedColour).opacity(0.18))
            }
        }
        .glassBackground(in: Capsule(), tint: .glassTint)
        .contentShape(Capsule())
        .frame(maxWidth: 220, alignment: .trailing)
    }
}

struct SuggestedCategoriesView: View {
    let income: Bool
    @FetchRequest private var categories: FetchedResults<Category>

    @AppStorage("categorySuggestions", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showSuggestions: Bool = true

    @Environment(\.managedObjectContext) var moc
    @ObservedObject var dataController = DataController.shared

    var nameArray: [String] {
        var emptyArray = [String]()

        categories.forEach { category in
            emptyArray.append(category.wrappedName)
        }

        return emptyArray
    }

    var emojiArray: [String] {
        var emptyArray = [String]()

        categories.forEach { category in
            emptyArray.append(category.wrappedEmoji)
        }

        return emptyArray
    }

    var suggestions: [SuggestedCategory] {
        var holding = [SuggestedCategory]()

        if income {
            SuggestedCategory.incomes.forEach { category in
                if !nameArray.contains(category.name) && !emojiArray.contains(category.emoji) {
                    holding.append(category)
                }
            }
        } else {
            SuggestedCategory.expenses.forEach { category in
                if !nameArray.contains(category.name) && !emojiArray.contains(category.emoji) {
                    holding.append(category)
                }
            }
        }

        return holding
    }

    @State private var availableColours: [String] = Color.colorArray
    @State private var selectedColour = "1"

    var body: some View {
        if !suggestions.isEmpty {
            Section(header: suggestionsHeader) {
                if showSuggestions {
                    suggestionRows
                }
            }
            .onAppear {
                if !income {
                    categories.forEach { category in
                        if availableColours.contains(category.wrappedColour) {
                            availableColours.remove(at: availableColours.firstIndex(of: category.wrappedColour) ?? 0)
                        }
                    }

                    if availableColours.isEmpty {
                        selectedColour = Color.nextExpenseColour(used: categories.map(\.wrappedColour))
                    } else {
                        selectedColour = availableColours[0]
                    }
                }
            }
        }
    }

    private var suggestionsHeader: some View {
        HStack {
            Text("Suggested")

            Spacer()

            SectionHeaderButton(
                title: showSuggestions ? "Hide Suggestions" : "Show Suggestions",
                systemImage: showSuggestions ? "eye.slash" : "eye"
            ) {
                withAnimation {
                    showSuggestions.toggle()
                }
            }
        }
        .font(.app(.subheadline, weight: .semibold))
        .frame(height: 32)
        .foregroundColor(Color.SubtitleText)
        .textCase(.uppercase)
        .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
    }

    private var suggestionRows: some View {
                ForEach(suggestions, id: \.self) { category in
                    HStack(spacing: 8) {
                        Text(category.emoji)
//                            .font(.system(size: 15))
                            .font(.app(.subheadline))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        Text(LocalizedStringKey(category.name))
                            .font(.app(.body))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                            .font(.app(size: 18.5, weight: .regular))
                            .lineLimit(1)

                        Spacer()

                        Image(systemName: "plus")
                            .font(.app(.body, weight: .semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundColor(Color.SubtitleText)
                            .accessibilityLabel("Add")
                    }
                    .foregroundColor(Color.PrimaryText)
                    .frame(minHeight: .settingsRowHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: .settingsRowInset, bottom: 0, trailing: .settingsRowInset))
                    .listRowBackground(Rectangle().fill(Color.SettingsBackground))
                    .listRowSeparatorTint(Color.Outline)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // double check

                        let (outcome, _) = dataController.categoryCheck(name: category.name, emoji: category.emoji, income: income)

                        if outcome != .none {
                            return
                        }

                        let impactMed = UIImpactFeedbackGenerator(style: .light)
                        impactMed.impactOccurred()

                        if !income {
                            let suggestedCategory = Category(context: moc)
                            suggestedCategory.name = NSLocalizedString(category.name, comment: "category name")
                            suggestedCategory.emoji = category.emoji
                            suggestedCategory.dateCreated = Date.now
                            suggestedCategory.id = UUID()
                            suggestedCategory.colour = selectedColour
                            suggestedCategory.order = (categories.last?.order ?? 0) + 1
                            suggestedCategory.income = false
                            dataController.save()

                            availableColours = Color.colorArray
                            categories.forEach { category in
                                if availableColours.contains(category.wrappedColour) {
                                    availableColours.remove(at: availableColours.firstIndex(of: category.wrappedColour) ?? 0)
                                }
                            }

                            if availableColours.isEmpty {
                                selectedColour = Color.nextExpenseColour(used: categories.map(\.wrappedColour))
                            } else {
                                selectedColour = availableColours[0]
                            }
                        } else {
                            let suggestedCategory = Category(context: moc)
                            suggestedCategory.name = NSLocalizedString(category.name, comment: "category name")
                            suggestedCategory.emoji = category.emoji
                            suggestedCategory.dateCreated = Date.now
                            suggestedCategory.id = UUID()
                            suggestedCategory.colour = "#76FBB0"
                            suggestedCategory.order = (categories.last?.order ?? 0) + 1
                            suggestedCategory.income = true
                            dataController.save()
                        }
                    }
                }
    }

    init(income: Bool) {
        _categories = FetchRequest<Category>(sortDescriptors: [
            SortDescriptor(\.order)
        ], predicate: NSPredicate(format: "income = %d", income))

        self.income = income
    }
}

struct CategoryEditorTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.app(.title3, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundColor(Color.PrimaryText)
    }
}

struct CategoryColourSwatch: View {
    let colour: String
    let isActive: Bool

    var body: some View {
        Circle()
            .fill(Color(hex: colour))
            .frame(width: 28, height: 28)
            .frame(width: 50, height: 50)
            .glassField(in: Circle(), isFocused: isActive)
            .contentShape(Circle())
            .accessibilityLabel("Colour")
    }
}

struct CategoryConfirmButton: View {
    let systemImage: String
    let accessibilityLabel: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.app(.title3, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.LightIcon)
                .frame(width: 50, height: 50)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Circle(), tint: Color.DarkBackground, fallback: Color.DarkBackground)
        .accessibilityLabel(accessibilityLabel)
    }
}

class UIEmojiTextField: UITextField {
    override func caretRect(for _: UITextPosition) -> CGRect {
        return CGRect.zero
    }
}

struct EmojiTextField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    /// Each change brings the emoji keyboard back to this field, such as after a missing emoji.
    var focusRequest = 0
    /// Called when the field takes focus, so the editor can show which field has it.
    var onFocus: (() -> Void)?

    func makeUIView(context: Context) -> UIEmojiTextField {
        let emojiTextField = UIEmojiTextField()
        emojiTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        emojiTextField.placeholder = placeholder
        emojiTextField.text = text
        emojiTextField.delegate = context.coordinator
        emojiTextField.font = UIFont(name: "HelveticaNeue", size: 50)
        emojiTextField.textAlignment = .center
        emojiTextField.endFloatingCursor()
        emojiTextField.keyboardType = .emoji ?? .default
        emojiTextField.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        // Once the field is in the sheet: before that it can't take focus.
        DispatchQueue.main.async {
            emojiTextField.becomeFirstResponder()
        }
        return emojiTextField
    }

    // Setting the text resets the field's input. The emoji keyboard (and its search) then starts over, and
    // doing that on every update hung the main thread inside the keyboard. Only real changes are written,
    // and never while the keyboard is still composing.
    func updateUIView(_ uiView: UIEmojiTextField, context: Context) {
        context.coordinator.parent = self

        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            if !uiView.isFirstResponder {
                DispatchQueue.main.async {
                    uiView.becomeFirstResponder()
                }
            }
        }

        guard uiView.markedTextRange == nil, uiView.text != text else {
            return
        }

        uiView.text = text
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    class Coordinator: NSObject, UITextFieldDelegate {
        var parent: EmojiTextField
        var focusRequest: Int

        init(parent: EmojiTextField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func textFieldDidBeginEditing(_: UITextField) {
            parent.onFocus?()
        }

        // Edits only. Selection changes, which the keyboard makes constantly, used to write the text back too.
        @objc func textChanged(_ textField: UITextField) {
            guard textField.markedTextRange == nil else {
                return
            }

            let newText = textField.text ?? ""

            if parent.text != newText {
                parent.text = newText
            }
        }

        // Text committed from a composing keyboard arrives here at the latest.
        func textFieldDidEndEditing(_ textField: UITextField) {
            textChanged(textField)
        }
    }
}

extension UIKeyboardType {
    static let emoji = UIKeyboardType(rawValue: 124)
}

struct NormalTextField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    /// Brings up the keyboard as soon as the field appears.
    var autofocus = false
    /// Each change brings the keyboard back to this field, such as after an account icon is picked.
    var focusRequest = 0
    /// Called when the field takes focus, so the editor can show which field has it.
    var onFocus: (() -> Void)?
    var action: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField(frame: .zero)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.placeholder = placeholder
        textField.autocapitalizationType = .words
        textField.text = text
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)

        textField.font = UIFont.roundedSpecial(ofStyle: .title2, weight: .medium, size: 17)
//
//        UIFont.rounded(ofSize: 20, weight: .medium)

        if autofocus {
            DispatchQueue.main.async {
                textField.becomeFirstResponder()
            }
        }

        return textField
    }

    // As with the emoji field: only real changes are written, and not while the keyboard is composing.
    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self

        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            if !uiView.isFirstResponder {
                DispatchQueue.main.async {
                    uiView.becomeFirstResponder()
                }
            }
        }

        guard uiView.markedTextRange == nil, uiView.text != text else {
            return
        }

        uiView.text = text
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NormalTextField
        var focusRequest: Int

        init(parent: NormalTextField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func textFieldDidBeginEditing(_: UITextField) {
            parent.onFocus?()
        }

        @objc func textChanged(_ textField: UITextField) {
            guard textField.markedTextRange == nil else {
                return
            }

            let newText = textField.text ?? ""

            if parent.text != newText {
                parent.text = newText
            }
        }

        // Text committed from a composing keyboard arrives here at the latest.
        func textFieldDidEndEditing(_ textField: UITextField) {
            textChanged(textField)
        }

        func textFieldShouldReturn(_: UITextField) -> Bool {
            parent.action()

            return true
        }
    }
}

/// The field of a category editor that has focus. The colours count as one: they show in place of the keyboard.
enum CategoryEditorField {
    case emoji, name, colour
}

/// The category's colour, beside its name. Tapping it swaps the keyboard for every colour, the way the account
/// editor's icon tile brings up the icons.
struct CategoryColourTile: View {
    @Binding var selection: String
    @Binding var isActive: Bool
    /// Colours other expense categories use.
    let used: [String]
    /// Called a moment after a colour is picked, to bring the name's keyboard back.
    let onPicked: () -> Void

    var body: some View {
        Button {
            isActive = true
        } label: {
            CategoryColourSwatch(colour: selection, isActive: isActive)
                .animation(.easeOut(duration: 0.15), value: selection)
        }
        .buttonStyle(.plain)
        .background {
            // Takes focus from the emoji or the name, which swaps their keyboard for the colours.
            PickerKeyboard(isActive: $isActive, selection: selection, onPick: { picked in
                selection = picked
                // There's one colour to pick, so once the choice has shown the colours give way to the name's
                // keyboard, as the account editor's icons do.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if isActive {
                        onPicked()
                    }
                }
            }) { selection, pick in
                CategoryColourGrid(selection: selection, used: used, onPick: pick)
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }
}

/// Every category colour, to pick one. Colours other categories use are dimmed and can't be picked, until
/// every colour is in use.
struct CategoryColourGrid: View {
    let selection: String
    let used: [String]
    let onPick: (String) -> Void

    private var canReuseColours: Bool {
        Set(Color.colorArray).isSubset(of: Set(used))
    }

    var body: some View {
        PickerKeyGrid(items: Color.colorArray) { colour in
            let isSelected = colour == selection
            let isAvailable = canReuseColours || isSelected || !used.contains(colour)

            Button {
                onPick(colour)
            } label: {
                ZStack {
                    Circle()
                        .fill(Color(hex: colour))

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(Color(hex: colour).luminance() > 0.6 ? Color.black : Color.white)
                    }
                }
                .frame(width: 46, height: 46)
                .opacity(isAvailable ? 1 : 0.2)
                .contentShape(Circle())
            }
            .buttonStyle(PickerKeyButtonStyle())
            .disabled(!isAvailable)
            .accessibilityLabel(Text("Colour"))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
    }
}

struct OpenAICompletionsResponse: Decodable {
    let id: String
    let choices: [OpenAICompletionsOptions]
}

struct OpenAICompletionsOptions: Decodable {
    let text: String
}

extension View {
    /// A List uses a side safe area, like the iPhone Duo's vertical bar, in place of its margin rather than adding
    /// to it, so its sections run up to the bar. Widen the safe area by the page inset so they clear it like other pages.
    @ViewBuilder func settingsListMargins() -> some View {
        if #available(iOS 17.0, *) {
            GeometryReader { proxy in
                self
                    .safeAreaPadding(.leading, proxy.safeAreaInsets.leading > 0 ? .settingsPageInset : 0)
                    .safeAreaPadding(.trailing, proxy.safeAreaInsets.trailing > 0 ? .settingsPageInset : 0)
                    .contentMargins(.leading, .settingsPageInset, for: .scrollContent)
            }
        } else {
            self
        }
    }
}
