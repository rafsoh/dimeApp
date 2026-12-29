//
//  GroupSheet.swift
//  DimeMac
//
//  New Group, and the pieces it shares with a group opened in Settings > Categories: what's been changed, and the
//  field that ticks its categories.
//

import CoreData
import SwiftUI

/// What's been typed and ticked for a group.
struct GroupDraft {
    var name = ""
    var colour = ""
    var members: Set<NSManagedObjectID> = []
    var problem: String?
    /// As it was opened, so a change made meanwhile on another device isn't undone by saving what wasn't touched.
    private var original: (name: String, colour: String, members: Set<NSManagedObjectID>) = ("", "", [])

    init() {}

    init(_ group: CategoryGroup, members: [Category]) {
        name = group.wrappedName
        colour = group.wrappedColour(members: members)
        self.members = Set(members.map(\.objectID))
        original = (name, colour, self.members)
    }

    /// Saves what changed. False when it can't be, with `problem` saying why.
    mutating func save(to group: CategoryGroup, editor: CategoryGroupEditor, data: DataController) -> Bool {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            problem = String(localized: "Enter a name.")
            return false
        }
        var changed = false
        if typed != original.name {
            try? editor.rename(group, to: typed)
            changed = true
        }
        if colour != original.colour {
            editor.recolour(group, to: colour)
            changed = true
        }
        if members != original.members {
            // Only what was ticked or unticked here changes; the rest stays as it is now.
            let now = Set(group.members(in: editor.context).map(\.objectID))
            let wanted = now.union(members.subtracting(original.members)).subtracting(original.members.subtracting(members))
            let categories = CategoryGroups.resolve(in: editor.context, income: group.income).flattenedCategories.filter { wanted.contains($0.objectID) }
            guard (try? editor.setMembers(categories, of: group)) != nil else {
                if changed { data.save() }
                problem = String(localized: "A group needs at least one category")
                return false
            }
            changed = true
        }
        if changed { data.save() }
        return true
    }
}

struct GroupSheet: View {
    let income: Bool
    /// Ticked to begin with.
    var starting: [Category] = []

    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GroupDraft()
    @FocusState private var nameFocused: Bool

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.members.isEmpty
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("New Group").dmText(.body, .semibold)
            GroupTile(colour: draft.colour, size: 64)
            VStack(spacing: 10) {
                FieldBox(isFocused: nameFocused) {
                    TextField("Name", text: $draft.name)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .accessibilityIdentifier("groupName")
                }
                GroupCategoriesField(members: $draft.members, income: income, group: nil)
            }
            // Income categories have no colour of their own, and neither do their groups.
            if !income { CategoryColours(selection: $draft.colour, used: []) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Add", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .help(draft.members.isEmpty ? String(localized: "A group needs at least one category") : "")
            }
        }
        .dmSheet(width: 400)
        .onAppear {
            draft.members = Set(starting.map(\.objectID))
            draft.colour = starting.first?.wrappedColour
                ?? (income ? data.getAllCategories(income: true).first?.wrappedColour : nil)
                ?? MacOnboardingCategories.palette[0]
            DispatchQueue.main.async { nameFocused = true }
        }
    }

    private func save() {
        guard canSave else { return }
        let context = data.container.viewContext
        let categories = CategoryGroups.resolve(in: context, income: income).flattenedCategories.filter { draft.members.contains($0.objectID) }
        // Fails only if every ticked category was deleted meanwhile, and then nothing is ticked any more.
        guard (try? CategoryGroupEditor(context: context).makeGroup(name: draft.name, colour: income ? nil : draft.colour, categories: categories)) != nil else {
            draft.members = []
            return
        }
        data.save()
        dismiss()
    }
}

/// The categories in a group, as a field that opens a list to tick. Says underneath when saving would remove another
/// group, because its last category is ticked here.
struct GroupCategoriesField: View {
    @Binding var members: Set<NSManagedObjectID>
    let income: Bool
    /// The group being edited, or nil for a new one.
    let group: CategoryGroup?
    @EnvironmentObject private var data: DataController
    @State private var showsList = false

    var body: some View {
        let resolved = CategoryGroups.resolve(in: data.container.viewContext, income: income)
        let all = resolved.flattenedCategories
        let ticked = all.filter { members.contains($0.objectID) }
        VStack(alignment: .leading, spacing: 6) {
            Button { showsList.toggle() } label: {
                FieldBox(isFocused: showsList) {
                    Text(verbatim: ticked.isEmpty ? String(localized: "Choose categories") : ListFormatter.localizedString(byJoining: ticked.map(\.wrappedName)))
                        .foregroundStyle(ticked.isEmpty ? DM.secondary : DM.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    DimeIcon("updown", size: 12).foregroundStyle(DM.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Categories")
            .accessibilityValue(ListFormatter.localizedString(byJoining: ticked.map(\.wrappedName)))
            .accessibilityIdentifier("groupCategories")
            .floatingPanel(isPresented: $showsList) {
                GroupCategoriesList(members: $members, categories: all, group: group, groupNames: names(in: resolved))
            }
            ForEach(emptied(by: ticked), id: \.objectID) { other in
                Text(other.budget == nil ? String(localized: "‘\(other.wrappedName)’ would have no categories left, so it goes.")
                    : String(localized: "‘\(other.wrappedName)’ would have no categories left, so it goes, with its budget."))
                    .dmText(.detail)
                    .foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func emptied(by ticked: [Category]) -> [CategoryGroup] {
        CategoryGroupEditor(context: data.container.viewContext).groupsEmptied(byMoving: ticked, into: group)
    }

    /// The other group each category is in now.
    private func names(in resolved: CategoryGroups.Resolved) -> [NSManagedObjectID: String] {
        var names: [NSManagedObjectID: String] = [:]
        for other in resolved.groups where other != group {
            for category in resolved.members(of: other) { names[category.objectID] = other.wrappedName }
        }
        return names
    }
}

private struct GroupCategoriesList: View {
    @Binding var members: Set<NSManagedObjectID>
    let categories: [Category]
    let group: CategoryGroup?
    let groupNames: [NSManagedObjectID: String]

    /// The panel keeps the view it opened with, so what's ticked while it's open is tracked here too.
    @State private var picked: Set<NSManagedObjectID>?
    private var current: Set<NSManagedObjectID> { picked ?? members }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(categories, id: \.objectID) { category in
                    let isOn = current.contains(category.objectID)
                    GroupCategoryRow(category: category, isOn: isOn, otherGroup: groupNames[category.objectID]) { toggle(category.objectID) }
                        // An existing group keeps its last one. A new one can start again.
                        .disabled(group != nil && isOn && current.count == 1)
                        .help(group != nil && isOn && current.count == 1 ? String(localized: "A group needs at least one category") : "")
                }
            }
            .padding(DMFloating.inset)
        }
        .frame(width: 280)
        .frame(maxHeight: DMFloating.maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ id: NSManagedObjectID) {
        var ids = current
        if ids.remove(id) == nil { ids.insert(id) }
        picked = ids
        members = ids
    }
}

private struct GroupCategoryRow: View {
    let category: Category
    let isOn: Bool
    /// The group it would leave.
    let otherGroup: String?
    let action: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DMFloating.rowHeight

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                DimeIcon("checkmark", size: 12).opacity(isOn ? 1 : 0).frame(width: 12).accessibilityHidden(true)
                EmojiGlyph(emoji: category.wrappedEmoji)
                Text(verbatim: category.wrappedName).dmText(.body).lineLimit(1)
                Spacer(minLength: 8)
                if let otherGroup {
                    Text(verbatim: otherGroup).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
                        .accessibilityLabel(Text("In \(otherGroup)"))
                }
            }
            .foregroundStyle(DM.ink)
            .padding(.horizontal, 6)
            .frame(height: height)
            .background(isHovered ? DMFloating.highlight : .clear, in: RoundedRectangle(cornerRadius: DMFloating.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("tick-\(category.wrappedName)")
    }
}
