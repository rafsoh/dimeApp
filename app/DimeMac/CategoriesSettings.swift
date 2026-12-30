//
//  CategoriesSettings.swift
//  DimeMac
//
//  Settings > Categories: add, reorder and delete categories, and add suggested ones, as on the iPhone. A category
//  opens in place to change its name, emoji and colour. A group sits in the same list with its categories under it,
//  and opens in place too, to change its name, colour and categories.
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
    /// The row whose name has the cursor.
    @FocusState private var focusedName: NSManagedObjectID?
    @State private var deleting: Category?
    /// The open group, instead of a category.
    @State private var editingGroup: CategoryGroup?
    @State private var groupDraft = GroupDraft()
    @State private var newGroup: NewGroupRequest?
    @State private var question: Question?
    @State private var drag: Drag?
    @State private var viewport = Viewport()
    @DMMetric private var rowHeight = DM.row

    /// What the list draws: each group, with its categories under it.
    private enum Row: Identifiable {
        case category(Category, of: CategoryGroup?)
        case group(CategoryGroup, members: [Category])

        var id: NSManagedObjectID {
            switch self {
            case let .category(category, _): return category.objectID
            case let .group(group, _): return group.objectID
            }
        }

        var line: CategoryGroups.ListRow<NSManagedObjectID> {
            switch self {
            case let .category(category, group): return group.map { .member(category.objectID, of: $0.objectID) } ?? .category(category.objectID)
            case let .group(group, _): return .group(group.objectID)
            }
        }
    }

    private struct NewGroupRequest: Identifiable {
        let id = UUID()
        var categories: [Category] = []
    }

    /// Asked before a change that removes a group.
    private struct Question {
        let title: String
        let message: String
        let action: String
        let perform: () -> Void
    }

    private var editor: CategoryGroupEditor { CategoryGroupEditor(context: data.container.viewContext) }

    var body: some View {
        let _ = model.revision
        let resolved = CategoryGroups.resolve(in: data.container.viewContext, income: income)
        let categories = resolved.flattenedCategories
        let rows = resolved.rows.flatMap { row -> [Row] in
            switch row {
            case let .category(category): return [.category(category, of: nil)]
            case let .group(group, members): return [.group(group, members: members)] + members.map { .category($0, of: group) }
            }
        }
        let suggestions = suggestions(for: categories)

        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if tracksIncome {
                    Segmented(options: [(false, "Expenses"), (true, "Income")], selection: Binding(get: { income }, set: { if close() { income = $0 } }))
                } else {
                    Text("Expenses").dmText(.body, .medium)
                }
                Spacer()
                if !categories.isEmpty {
                    Button {
                        if close() { newGroup = NewGroupRequest() }
                    } label: {
                        HStack(spacing: 6) {
                            DimeIcon("folder", size: 14)
                            Text("New Group")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("newGroup")
                }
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
            .padding(.horizontal, 40)

            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 0) {
                        list(rows, categories: categories, groups: resolved.groups, scroller: scroller)

                        if !suggestions.isEmpty {
                            suggestionsHeader
                            if showsSuggestions {
                                ForEach(suggestions, id: \.self) { suggestion in
                                    suggestionRow(suggestion, existing: categories).frame(minHeight: DM.row)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                    // Inside the list, so it doesn't cut off an open row's shadow.
                    .padding(.horizontal, 40 - DM.rowInset)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(.top, 12)
        .background(WindowStaysPut())
        .onDisappear { _ = close() }
        // Quitting keeps what was typed, as closing the window does.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in _ = close() }
        .sheet(isPresented: $showsNew) {
            CategorySheet(fixedIncome: tracksIncome ? nil : false, startsWithIncome: income, onSave: { income = $0.income }).environmentObject(data)
        }
        .sheet(item: $deleting) { category in
            DeleteCategorySheet(category: category).environmentObject(data)
        }
        .sheet(item: $newGroup) { request in
            GroupSheet(income: income, starting: request.categories).environmentObject(data)
        }
        .confirmationDialog(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { question in
            Button(question.action, role: .destructive) { question.perform() }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(question.message)
        }
    }

    // MARK: Moving

    /// A row being dragged. It follows the pointer, and the others move aside to show where it will land.
    private struct Drag {
        let id: NSManagedObjectID
        /// How far the pointer has moved, and the gap between rows that it's nearest to.
        var distance: CGFloat
        var destination: Int
        /// Let go, and sliding into its place.
        var isSettling = false
    }

    /// What's on screen, in the list's own coordinates. Kept out of the view's state, so scrolling redraws nothing.
    private final class Viewport {
        var visible: CGRect = .null
    }

    private static let listSpace = "categoryRows"
    private static let settleTime = 0.16
    private static let settle = Animation.easeOut(duration: settleTime)

    /// The rows, with a drag of their own: a List's wouldn't start in this window. They're all the same height while
    /// one is dragged, because nothing can be dragged while one is open.
    private func list(_ rows: [Row], categories: [Category], groups: [CategoryGroup], scroller: ScrollViewProxy) -> some View {
        let lines = rows.map(\.line)
        let source = drag.flatMap { drag in rows.firstIndex { $0.id == drag.id } }
        // The list as it would be if the row were dropped now.
        let landing = source.map { CategoryGroups.moving(lines, from: $0, to: drag?.destination ?? $0) } ?? lines
        let places = Dictionary(landing.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let isDragged = source.map { index == $0 || row.line.parent == rows[$0].id } ?? false
                // A category is dragged alone, and a group ends where the next row isn't in it.
                let isLast = index + 1 == rows.count || rows[index + 1].line.parent == nil || (index == source && row.line.category != nil)
                let place = places[row.id] ?? index
                listRow(row, isIndented: landing[place].parent != nil, rows: rows, categories: categories, groups: groups, scroller: scroller)
                    .background(isDragged ? DM.hover : Color.clear, in: draggedShape(isFirst: index == source, isLast: isLast))
                    .offset(y: isDragged ? drag?.distance ?? 0 : CGFloat(place - index) * rowHeight)
                    .animation(isDragged ? nil : DMMotion.open, value: place)
                    .animation(Self.settle, value: isDragged && drag?.isSettling == true)
                    .zIndex(isDragged ? 1 : 0)
                    // Ahead of the row's click, which still counts when the pointer hasn't moved.
                    .highPriorityGesture(dragging(row, rows: rows, scroller: scroller), including: editing == nil && editingGroup == nil ? .all : .subviews)
            }
        }
        .coordinateSpace(name: Self.listSpace)
        .onGeometryChange(for: CGRect.self) { $0.bounds(of: .scrollView) ?? .null } action: { viewport.visible = $0 }
    }

    /// A dragged group and its categories read as one piece: only the first and last rows are rounded.
    private func draggedShape(isFirst: Bool, isLast: Bool) -> UnevenRoundedRectangle {
        let top = isFirst ? DM.radius : 0
        let bottom = isLast ? DM.radius : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
    }

    @ViewBuilder private func listRow(_ row: Row, isIndented: Bool, rows: [Row], categories: [Category], groups: [CategoryGroup], scroller: ScrollViewProxy) -> some View {
        switch row {
        case let .category(category, group):
            let isOpen = editing == category
            OpeningRow(isOpen: isOpen, item: category, covers: true) { scroller.scrollTo(row.id, anchor: $0) } row: {
                CategoryListRow(category: category, group: group, isIndented: isIndented) { if close() { open(category) } }
                    .contextMenu { menu(category, in: group, rows: rows, groups: groups) }
                    .opacity(isOpen ? 0 : 1)
                    .animation(DMMotion.hover, value: isOpen)
            } detail: { category in
                // While it closes it shows what was saved: the draft may be the next row's already.
                openRow(category, draft: isOpen ? $draft : .constant(CategoryDraft(category)), in: categories)
                    .padding(.leading, group == nil ? 0 : GroupIndent.width)
            }
        case let .group(group, members):
            let isOpen = editingGroup == group
            OpeningRow(isOpen: isOpen, item: group, covers: true) { scroller.scrollTo(row.id, anchor: $0) } row: {
                GroupListRow(group: group, members: members) { if close() { open(group) } }
                    .contextMenu { menu(group, rows: rows) }
                    .opacity(isOpen ? 0 : 1)
                    .animation(DMMotion.hover, value: isOpen)
            } detail: { group in
                openGroupRow(group, draft: isOpen ? $groupDraft : .constant(GroupDraft(group, members: members)))
            }
        }
    }

    private func dragging(_ row: Row, rows: [Row], scroller: ScrollViewProxy) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.listSpace))
            .onChanged { value in
                guard drag?.isSettling != true, let source = rows.firstIndex(where: { $0.id == row.id }) else { return }
                let destination: Int
                if case let .group(_, members) = row {
                    // A group goes where the whole block is, not the pointer, which is only on its first row.
                    let place = min(max(source + Int((value.translation.height / rowHeight).rounded()), 0), rows.count - members.count - 1)
                    destination = place > source ? place + members.count + 1 : place
                } else {
                    destination = min(max(Int((value.location.y / rowHeight).rounded()), 0), rows.count)
                }
                drag = Drag(id: row.id, distance: value.translation.height, destination: destination)
                // Near the top or bottom edge, bring the next row into view.
                if value.location.y < viewport.visible.minY + rowHeight, destination > 0 {
                    scroller.scrollTo(rows[destination - 1].id)
                } else if value.location.y > viewport.visible.maxY - rowHeight, destination < rows.count {
                    scroller.scrollTo(rows[destination].id)
                }
            }
            .onEnded { _ in
                guard let ended = drag, !ended.isSettling else { return }
                // The rows can have changed since the last move, if something synced.
                guard let source = rows.firstIndex(where: { $0.id == ended.id }), ended.destination <= rows.count else {
                    drag = nil
                    return
                }
                let lines = rows.map(\.line)
                let landing = CategoryGroups.moving(lines, from: source, to: ended.destination)
                let place = landing.firstIndex { $0.id == ended.id } ?? source
                // It slides into its place first. Every row is then where the saved list puts it, so swapping one for
                // the other moves nothing.
                drag?.isSettling = true
                drag?.distance = CGFloat(place - source) * rowHeight
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleTime) {
                    var still = SwiftUI.Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        apply(landing, over: lines, moved: lines[source].category)
                        if question == nil { drag = nil }
                    }
                    // Waiting for an answer: the row goes back until then.
                    if drag != nil { withAnimation(DMMotion.open) { drag = nil } }
                }
            }
    }

    /// Saves a new order, and the move into or out of a group that came with it. Asks first when that would leave a
    /// group with no categories, because the group then goes.
    private func apply(_ lines: [CategoryGroups.ListRow<NSManagedObjectID>], over old: [CategoryGroups.ListRow<NSManagedObjectID>], moved id: NSManagedObjectID?) {
        guard lines != old else { return }
        let context = data.container.viewContext
        let order = lines.compactMap(\.category)
        guard let id, let category = try? context.existingObject(with: id) as? Category,
              let before = old.first(where: { $0.category == id }), let after = lines.first(where: { $0.category == id }),
              before.parent != after.parent else {
            data.reorderCategories(order, income: income)
            return
        }

        let target = after.parent.flatMap { try? context.existingObject(with: $0) as? CategoryGroup }
        if let target {
            move(category, to: target, order: order)
        } else if let group = editor.groupEmptied(byTaking: category) {
            askToUngroup(group) { data.reorderCategories(order, income: income) }
        } else if let group = before.parent.flatMap({ try? context.existingObject(with: $0) as? CategoryGroup }) {
            try? editor.remove(category, from: group)
            data.reorderCategories(order, income: income)
        }
    }

    private func move(_ category: Category, to group: CategoryGroup, order: [NSManagedObjectID]? = nil) {
        let perform = {
            // Gone meanwhile, say on the iPhone, while the question was up.
            guard !category.isGone, !group.isGone, (try? editor.move(category, to: group)) != nil else { return }
            if let order { data.reorderCategories(order, income: income) } else { data.save() }
        }
        if let emptied = editor.groupsEmptied(byMoving: [category], into: group).first {
            let warning = GroupRemovalWarning([emptied])
            question = Question(title: warning?.title ?? "", message: warning?.message ?? "",
                                action: String(localized: "Move and Remove"), perform: perform)
        } else {
            perform()
        }
    }

    private func askToUngroup(_ group: CategoryGroup, then: @escaping () -> Void = {}) {
        question = Question(title: String(localized: "Ungroup \(group.wrappedName)?"),
                            message: group.budget == nil ? String(localized: "Its categories stay, with all their transactions and budgets.")
                                : String(localized: "Its categories stay, with all their transactions and budgets. Only the group's own budget is removed."),
                            action: String(localized: "Ungroup")) {
            guard !group.isGone else { return }
            if editingGroup == group { editingGroup = nil }
            editor.ungroup(group)
            data.save()
            then()
        }
    }

    // MARK: Editing in place

    private func open(_ category: Category) {
        draft = CategoryDraft(category)
        editing = category
        DispatchQueue.main.async {
            focusedName = category.objectID
            FieldEditor.settle { focusedName == category.objectID }
        }
    }

    private func open(_ group: CategoryGroup) {
        // Read now: saving what was open before can have changed them, or removed the group.
        let members = group.isGone ? [] : group.members(in: data.container.viewContext)
        guard !members.isEmpty else { return }
        groupDraft = GroupDraft(group, members: members)
        editingGroup = group
        DispatchQueue.main.async {
            focusedName = group.objectID
            FieldEditor.settle { focusedName == group.objectID }
        }
    }

    /// Saves the open category or group and closes it. False when it can't be saved, and it stays open to say why.
    private func close(removingGroups: Bool = false) -> Bool {
        if let group = editingGroup {
            if !group.isGone, !removingGroups, let warning = GroupRemovalWarning(groupDraft.emptied(joining: group, editor: editor)) {
                question = Question(title: warning.title, message: warning.message, action: String(localized: "Move and Remove")) {
                    _ = close(removingGroups: true)
                }
                return false
            }
            if !group.isGone, !groupDraft.save(to: group, editor: editor, data: data) { return false }
            editingGroup = nil
            return true
        }
        guard let category = editing else { return true }
        // Deleted meanwhile, say on the iPhone.
        let isGone = category.isDeleted || category.managedObjectContext == nil
        if !isGone, draft.isChanged(from: category),
           case let .failure(failure) = data.updateCategory(category, name: draft.name, emoji: draft.emoji, colour: draft.colour) {
            draft.problem = failure.message
            return false
        }
        editing = nil
        return true
    }

    private func openRow(_ category: Category, draft: Binding<CategoryDraft>, in categories: [Category]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                EmojiTileButton(emoji: draft.emoji, size: DM.tile, colour: category.income ? DM.trackOnCard : Color(dimeColour: draft.wrappedValue.colour).opacity(0.2))
                TextField("Name", text: draft.name)
                    .textFieldStyle(.plain)
                    .lineSpacing(0)
                    .dmText(.body, .medium)
                    .focused($focusedName, equals: category.objectID)
                    // Clicked into again, after the emoji picker say.
                    .onChange(of: focusedName == category.objectID) { _, isFocused in
                        if isFocused { FieldEditor.settle(movesCursor: false) { focusedName == category.objectID } }
                    }
                    .onSubmit { _ = close() }
                    .accessibilityIdentifier("categoryName")
                IconButton(symbol: "trash", help: String(localized: "Delete")) { deleting = category }
            }
            // As tall as the row was, so its picture and name stay where they were.
            .frame(height: rowHeight)
            // Income categories have no colour of their own.
            if !category.income {
                CategoryColours(selection: draft.colour, used: categories.filter { $0 != category }.map(\.wrappedColour))
                    .padding(.leading, DM.tile + 8)
            }
            if let problem = draft.wrappedValue.problem {
                Text(problem).dmText(.detail).foregroundStyle(DM.over).padding(.leading, DM.tile + 12)
            }
        }
        .padding([.horizontal, .bottom], DM.rowInset)
        .onExitCommand { editing = nil }
        .onChange(of: draft.wrappedValue.name) { draft.wrappedValue.problem = nil }
        .onChange(of: draft.wrappedValue.emoji) { draft.wrappedValue.problem = nil }
    }

    private func openGroupRow(_ group: CategoryGroup, draft: Binding<GroupDraft>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                GroupTile(colour: group.income ? nil : draft.wrappedValue.colour)
                TextField("Name", text: draft.name)
                    .textFieldStyle(.plain)
                    .lineSpacing(0)
                    .dmText(.body, .medium)
                    .focused($focusedName, equals: group.objectID)
                    .onChange(of: focusedName == group.objectID) { _, isFocused in
                        if isFocused { FieldEditor.settle(movesCursor: false) { focusedName == group.objectID } }
                    }
                    .onSubmit { _ = close() }
                    .accessibilityIdentifier("groupName")
                Button("Ungroup") { askToUngroup(group) }.buttonStyle(SecondaryButtonStyle())
            }
            .frame(height: rowHeight)
            VStack(alignment: .leading, spacing: 12) {
                if !group.income { CategoryColours(selection: draft.colour, used: []) }
                GroupCategoriesField(members: draft.members, income: group.income, group: group)
                    .padding(.leading, 4)
                if let problem = draft.wrappedValue.problem {
                    Text(problem).dmText(.detail).foregroundStyle(DM.over).padding(.leading, 4)
                }
            }
            .padding(.leading, DM.tile + 8)
        }
        .padding([.horizontal, .bottom], DM.rowInset)
        .onExitCommand { editingGroup = nil }
        .onChange(of: draft.wrappedValue.name) { draft.wrappedValue.problem = nil }
        .onChange(of: draft.wrappedValue.members) { draft.wrappedValue.problem = nil }
    }

    @ViewBuilder private func menu(_ category: Category, in group: CategoryGroup?, rows: [Row], groups: [CategoryGroup]) -> some View {
        Button("Edit") { if close() { open(category) } }
        Divider()
        stepButtons(category.objectID, rows: rows)
        Divider()
        let others = groups.filter { $0 != group }
        if others.isEmpty {
            Button("New Group with \(category.wrappedName)") { if close() { newGroup = NewGroupRequest(categories: [category]) } }
        } else {
            Menu("Move to Group") {
                ForEach(others, id: \.objectID) { other in
                    Button(other.wrappedName) { if close() { move(category, to: other) } }
                }
                Divider()
                Button("New Group with \(category.wrappedName)") { if close() { newGroup = NewGroupRequest(categories: [category]) } }
            }
        }
        if let group {
            Button("Remove from \(group.wrappedName)") {
                guard close() else { return }
                if editor.groupEmptied(byTaking: category) != nil {
                    askToUngroup(group)
                } else {
                    try? editor.remove(category, from: group)
                    data.save()
                }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { deleting = category }
    }

    @ViewBuilder private func menu(_ group: CategoryGroup, rows: [Row]) -> some View {
        Button("Edit") { if close() { open(group) } }
        Divider()
        stepButtons(group.objectID, rows: rows)
        Divider()
        Button("Ungroup", role: .destructive) { askToUngroup(group) }
    }

    @ViewBuilder private func stepButtons(_ id: NSManagedObjectID, rows: [Row]) -> some View {
        let lines = rows.map(\.line)
        let index = rows.firstIndex { $0.id == id } ?? 0
        let up = CategoryGroups.stepping(lines, at: index, by: -1)
        let down = CategoryGroups.stepping(lines, at: index, by: 1)
        Button("Move Up") { if let up { apply(up, over: lines, moved: nil) } }.disabled(up == nil)
        Button("Move Down") { if let down { apply(down, over: lines, moved: nil) } }.disabled(down == nil)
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

private extension CategoryGroups.ListRow {
    /// The category or group on this line, wherever it sits.
    var id: ID {
        switch self {
        case let .category(id), let .group(id), let .member(id, _): return id
        }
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

/// The Settings window moves when its background is dragged, and can take a drag that starts on a row. While this is on
/// screen only the top edge moves the window.
private struct WindowStaysPut: NSViewRepresentable {
    final class Holder: NSView {
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow !== window { window?.isMovableByWindowBackground = true }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SettingsWindowConfigurator, which sets it when the window opens.
            DispatchQueue.main.async { [weak self] in self?.window?.isMovableByWindowBackground = false }
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) {}
}

/// How far a category in a group sits from the edge: its tile starts under the group's name.
enum GroupIndent {
    static let width = DM.tile + 12
}

private struct CategoryListRow: View {
    @ObservedObject var category: Category
    /// The group it's under, if any.
    let group: CategoryGroup?
    /// Under a group's name, or about to be: a row being dragged shows where it would land.
    let isIndented: Bool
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
        .padding(.leading, isIndented ? GroupIndent.width : 0)
        .animation(DMMotion.open, value: isIndented)
        .padding(.horizontal, DM.rowInset)
        .frame(height: height)
        .background(isHovered ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityHint(group.map { Text("In \($0.wrappedName)") } ?? Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("category-\(category.wrappedName)")
        .clickProbe("categoryRow")
        .accessibilityAction { onOpen() }
    }
}

private struct GroupListRow: View {
    @ObservedObject var group: CategoryGroup
    let members: [Category]
    let onOpen: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        HStack(spacing: 12) {
            GroupTile(colour: group.wrappedColour(members: members))
            Text(group.wrappedName).dmText(.body, .medium).lineLimit(1)
                .accessibilityLabel(Text("\(group.wrappedName), group"))
            Spacer(minLength: 12)
            // As on a category's row, the handle takes this text's place on hover.
            Text("\(members.count) categories")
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
        .accessibilityIdentifier("group-\(group.wrappedName)")
        .accessibilityAction { onOpen() }
    }
}
