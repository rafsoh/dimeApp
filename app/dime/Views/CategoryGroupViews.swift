//
//  CategoryGroupViews.swift
//  dime
//
//  Groups in Settings › Categories: the folder icon, picking categories for a group (with the emoji that flies into
//  the Group button), naming a new group, and the group's own sheet. Rules: docs/category-groups.md.
//

import CoreData
import SwiftUI
import UIKit

// MARK: - Colour and icons

extension CategoryGroup {
    /// Expense groups use their colour, income groups the income green, as categories do.
    func tint(members: [Category]) -> Color {
        income ? Color.IncomeGreen : Color(hex: wrappedColour(members: members))
    }
}

/// A group in a row: a folder in the group's colour. Emojis are too small to read at this size.
struct GroupFolderIcon: View {
    let tint: Color

    var body: some View {
        Image(systemName: "folder.fill")
            .font(.app(.subheadline, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundColor(tint)
            .accessibilityHidden(true)
    }
}

/// A group at a large size: a tile that fills with its categories' emojis. One large; two side by side; three as
/// two and one; four as two by two; five or more as three and "+n".
struct GroupCollage: View {
    let emojis: [String]
    let tint: Color
    var size: CGFloat = 96

    private var cells: [String] {
        emojis.count <= 4 ? emojis : Array(emojis.prefix(3)) + ["+\(emojis.count - 3)"]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        let inset = size * 0.1
        let cell = (size - inset * 2) / (emojis.count == 1 ? 1 : 2)

        ZStack {
            shape.fill(tint.opacity(0.24))
            shape.strokeBorder(tint.opacity(0.32), lineWidth: 1)

            if emojis.count == 1, let emoji = emojis.first {
                Text(emoji).font(.system(size: cell * 0.62))
            } else {
                let rows = stride(from: 0, to: cells.count, by: 2).map { Array(cells[$0 ..< min($0 + 2, cells.count)]) }
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(rows[row].indices, id: \.self) { column in
                                let item = rows[row][column]
                                Group {
                                    if item.hasPrefix("+") {
                                        Text(verbatim: item)
                                            .font(.system(size: cell * 0.4, weight: .bold, design: .rounded))
                                            .foregroundColor(tint)
                                    } else {
                                        Text(item).font(.system(size: cell * 0.68))
                                    }
                                }
                                .frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Removing a group with a budget

/// Shown before a move takes the last categories out of a group that has a budget, as the group goes with it.
struct GroupRemovalWarning: Identifiable {
    let id = UUID()
    let groupName: String
    let proceed: () -> Void

    /// Nil when no group with a budget would go, so the move can go ahead.
    static func make(moving categories: [Category], into target: CategoryGroup?, editor: CategoryGroupEditor, proceed: @escaping () -> Void) -> GroupRemovalWarning? {
        let budgeted = editor.groupsEmptied(byMoving: categories, into: target).filter { $0.budget.map { !$0.isGone } ?? false }
        guard let first = budgeted.first else { return nil }
        return GroupRemovalWarning(groupName: first.wrappedName, proceed: proceed)
    }
}

extension View {
    /// Asks before a move removes a group and its budget.
    func groupRemovalWarning(_ warning: Binding<GroupRemovalWarning?>) -> some View {
        confirmationDialog(
            warning.wrappedValue.map { Text("Remove \($0.groupName) and its budget?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { warning.wrappedValue != nil }, set: { if !$0 { warning.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: warning.wrappedValue
        ) { pending in
            Button("Move and Remove", role: .destructive) { pending.proceed() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It would have no categories left, so it goes, with its budget. Your categories, transactions and other budgets stay as they are.")
        }
    }
}

// MARK: - Haptics

enum GroupHaptics {
    static func tick() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func land() { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
    static func fold() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func refuse() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

// MARK: - Picking categories

/// Picking categories, to make a group or to change one. Lives on the Categories page; the bottom bar shows
/// Cancel and Group while it's active.
struct GroupPicking: Equatable {
    /// The group being changed, or nil when making a new one.
    var target: NSManagedObjectID?
    var picked: [NSManagedObjectID]
    /// Set when Group is tapped: the ticked rows fold away before the name sheet.
    var folding = false
}

/// The page's coordinate space, shared by the rows and the bottom bar so an emoji can fly between them.
let categoryPageSpace = "categoryPage"

struct GroupButtonFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// An emoji on its way to the Group button, along an arc.
struct EmojiFlight: Identifiable, Equatable {
    let id = UUID()
    let emoji: String
    let from: CGPoint
    let to: CGPoint
}

private struct ArcEffect: GeometryEffect {
    var progress: CGFloat
    let from: CGPoint
    let to: CGPoint

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let t = progress
        let lift = min(140, abs(to.y - from.y) * 0.35 + 40)
        let control = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - lift)
        let x = (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * control.x + t * t * to.x
        let y = (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * control.y + t * t * to.y
        let scale = 1 - 0.55 * t
        let transform = CGAffineTransform(translationX: x - size.width / 2, y: y - size.height / 2)
            .translatedBy(x: size.width / 2, y: size.height / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        return ProjectionTransform(transform)
    }
}

private struct FlyingEmoji: View {
    let flight: EmojiFlight
    let landed: () -> Void
    @State private var progress: CGFloat = 0

    var body: some View {
        Text(flight.emoji)
            .font(.system(size: 26))
            .fixedSize()
            .modifier(ArcEffect(progress: progress, from: flight.from, to: flight.to))
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { progress = 1 }
                // Removed as it reaches the button, which bumps to take it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { landed() }
            }
    }
}

/// Emojis in flight, drawn over the whole page.
struct EmojiFlightLayer: View {
    @Binding var flights: [EmojiFlight]
    let landed: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(flights) { flight in
                FlyingEmoji(flight: flight) {
                    flights.removeAll { $0.id == flight.id }
                    landed()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A tick circle, as in Mail and Photos.
struct PickCircle: View {
    let picked: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.SubtitleText.opacity(0.5), lineWidth: 1.5)
                .opacity(picked ? 0 : 1)
            Circle()
                .fill(Color.PrimaryText)
                .opacity(picked ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Color.PrimaryBackground)
                .opacity(picked ? 1 : 0)
        }
        .frame(width: 24, height: 24)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: picked)
        .accessibilityHidden(true)
    }
}

/// Cancel and Group (or Done, when changing a group), in place of the page's usual bottom bar.
struct GroupPickingBar: View {
    let isUnderAddButton: Bool
    let count: Int
    let changingGroup: Bool
    /// Grows for a moment as each emoji lands.
    let bump: Int
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var swelling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Button(action: cancel) {
                Text("Cancel")
                    .font(.app(.body, weight: .medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .lineLimit(1)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 22)
                    .frame(height: 50)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: .glassTint)

            Button(action: confirm) {
                HStack(spacing: 9) {
                    Image(systemName: "folder.fill")
                        .font(.app(.body, weight: .semibold))
                        .scaleEffect(swelling ? 1.25 : 1)
                        .onChange(of: bump) { _ in
                            guard !reduceMotion else { return }
                            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { swelling = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { swelling = false }
                            }
                        }
                    Group {
                        if changingGroup {
                            Text("Done")
                        } else if count == 0 {
                            Text("Group")
                        } else {
                            Text("Group \(count)")
                        }
                    }
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(count == 0 ? Color.SubtitleText : Color.LightIcon)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
            }
            // The button is grey, not faded, until something is ticked: a faded one was too pale to read.
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: count == 0 ? .glassTint : Color.DarkBackground, fallback: count == 0 ? Color.SecondaryBackground : Color.DarkBackground)
            .disabled(count == 0)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: GroupButtonFrameKey.self, value: proxy.frame(in: .named(categoryPageSpace)))
            })
            .accessibilityLabel(changingGroup ? Text("Done") : Text("Make Group"))
            .accessibilityValue(Text("\(count) categories"))
        }
        .settingsBarInset(isUnderAddButton: isUnderAddButton)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

// MARK: - Naming a new group

struct NewGroupSheet: View {
    let categories: [Category]
    let income: Bool
    let bottomSpacers: Bool
    let create: (_ name: String, _ colour: String) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var colour: String
    @State private var showingColourPicker = false
    @State private var nameFocusRequest = 0
    @State private var nameFocused = true

    init(categories: [Category], income: Bool, bottomSpacers: Bool, create: @escaping (String, String) -> Void) {
        self.categories = categories
        self.income = income
        self.bottomSpacers = bottomSpacers
        self.create = create
        _colour = State(initialValue: categories.first?.colour ?? Color.colorArray[0])
    }

    private var tint: Color { income ? Color.IncomeGreen : Color(hex: colour) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") { dismiss() }
                Spacer()
            }
            .frame(height: 44)
            .overlay { CategoryEditorTitle(title: "New Group") }

            Spacer(minLength: 16)

            GroupCollage(emojis: categories.map(\.wrappedEmoji), tint: tint)
                .animation(.easeOut(duration: 0.15), value: colour)

            Text(ListFormatter.localizedString(byJoining: categories.map(\.wrappedName)))
                .font(.app(.footnote, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 8)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                if !income {
                    CategoryColourTile(selection: $colour, isActive: $showingColourPicker, used: []) {
                        nameFocusRequest += 1
                    }
                    .onChange(of: showingColourPicker) { showing in
                        if showing { nameFocused = false }
                    }
                }

                NormalTextField(text: $name, placeholder: String(localized: "Group Name"), autofocus: true, focusRequest: nameFocusRequest, onFocus: {
                    nameFocused = true
                }, action: confirm)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .glassField(in: Capsule(), isFocused: nameFocused)

                CategoryConfirmButton(systemImage: "checkmark", accessibilityLabel: "Make Group", action: confirm)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: bottomSpacers ? 350 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
    }

    private func confirm() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            GroupHaptics.refuse()
            Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")
            nameFocusRequest += 1
            return
        }
        create(trimmed, colour)
        dismiss()
    }
}

// MARK: - The group's sheet

/// Renames, recolours and changes a group: its categories as chips, each with a remove button, and Add to pick more.
struct GroupSheet: View {
    @ObservedObject var group: CategoryGroup
    let bottomSpacers: Bool
    /// Opens picking with this group's categories ticked.
    let addCategories: () -> Void
    let ungroup: () -> Void

    @Environment(\.dismiss) var dismiss
    @Environment(\.managedObjectContext) var moc
    @FetchRequest private var categories: FetchedResults<Category>
    @FetchRequest private var groups: FetchedResults<CategoryGroup>
    @FetchRequest(sortDescriptors: []) private var memberships: FetchedResults<GroupMembership>

    @State private var name: String
    @State private var colour: String
    @State private var showingColourPicker = false
    @State private var nameFocusRequest = 0
    @State private var nameFocused = false
    @State private var shake = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the person picked a colour. A group with none of its own shows its first category's, which isn't saved.
    @State private var colourPicked = false

    init(group: CategoryGroup, bottomSpacers: Bool, addCategories: @escaping () -> Void, ungroup: @escaping () -> Void) {
        self.group = group
        self.bottomSpacers = bottomSpacers
        self.addCategories = addCategories
        self.ungroup = ungroup
        let type = NSPredicate(format: "income = %d", group.income)
        _categories = FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: type)
        _groups = FetchRequest(sortDescriptors: [], predicate: type)
        _name = State(initialValue: group.wrappedName)
        _colour = State(initialValue: group.colour ?? "")
    }

    private var resolved: CategoryGroups.Resolved {
        CategoryGroups.resolve(groups: Array(groups), categories: Array(categories), memberships: Array(memberships))
    }

    private var editor: CategoryGroupEditor { CategoryGroupEditor(context: moc) }

    var body: some View {
        let resolved = resolved
        let members = resolved.members(of: group)
        let shownColour = colourPicked ? colour : group.wrappedColour(members: members)
        let tint = group.income ? Color.IncomeGreen : Color(hex: shownColour)
        // Deleted, or hidden because its categories went, on another device.
        let gone = group.isGone || !resolved.isVisible(group)

        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") { dismiss() }
                Spacer()
                Menu {
                    Button(role: .destructive) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ungroup() }
                    } label: {
                        Label("Ungroup", systemImage: "folder.badge.minus")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.app(.body, weight: .semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundColor(Color.PrimaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .glassBackground(in: Circle(), tint: .glassTint)
                .accessibilityLabel(Text("More"))
            }
            .frame(height: 44)
            .overlay {
                Text(name.isEmpty ? group.wrappedName : name)
                    .font(.app(.title3, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 60)
            }

            Spacer(minLength: 14)

            GroupCollage(emojis: members.map(\.wrappedEmoji), tint: tint)
                .modifier(ShakeEffect(shakes: CGFloat(shake)))
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: members.count)

            Spacer(minLength: 14)

            HStack(spacing: 10) {
                if !group.income {
                    CategoryColourTile(selection: Binding(get: { shownColour }, set: { colour = $0; colourPicked = true }), isActive: $showingColourPicker, used: []) {
                        nameFocusRequest += 1
                    }
                    .onChange(of: showingColourPicker) { showing in
                        if showing { nameFocused = false }
                    }
                }

                NormalTextField(text: $name, placeholder: String(localized: "Group Name"), focusRequest: nameFocusRequest, onFocus: {
                    nameFocused = true
                }, action: save)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .glassField(in: Capsule(), isFocused: nameFocused)

                CategoryConfirmButton(systemImage: "checkmark", accessibilityLabel: "Save", action: save)
            }

            Text("Categories")
                .font(.app(.footnote, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(Color.SubtitleText)
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 22)
                .padding(.bottom, 8)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)

            ScrollView(showsIndicators: false) {
                Group {
                    if #available(iOS 16.0, *) {
                        GroupChipFlow(spacing: 8) { chips(members) }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) { chips(members) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Room for the chips' glass edges, which the scroll view would clip.
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            .padding(.horizontal, -20)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: bottomSpacers ? 520 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .onChange(of: gone) { isGone in
            if isGone { dismiss() }
        }
        .onAppear {
            if gone { dismiss() }
        }
        .onDisappear {
            // A name or colour typed but not confirmed with the check is kept, as the person left it.
            saveNameAndColour()
        }
    }

    @ViewBuilder private func chips(_ members: [Category]) -> some View {
        ForEach(members, id: \.objectID) { category in
            MemberChip(category: category, isLast: members.count == 1) { remove(category, members: members) }
        }

        Button(action: addCategories) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.app(.subheadline, weight: .bold))
                Text("Add").font(.app(.body, weight: .semibold))
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundColor(Color.LightIcon)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(Color.DarkBackground))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Add Categories"))
    }

    private func remove(_ category: Category, members: [Category]) {
        do {
            try editor.remove(category, from: group)
            DataController.shared.save()
            GroupHaptics.tick()
        } catch {
            GroupHaptics.refuse()
            if !reduceMotion { withAnimation(.linear(duration: 0.4)) { shake += 1 } }
            Toasts.shared.showProblem("A group needs at least one category", systemImage: "folder")
        }
    }

    private func saveNameAndColour() {
        guard !group.isGone else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != group.name { try? editor.rename(group, to: trimmed) }
        if !group.income, colourPicked { editor.recolour(group, to: colour) }
        if moc.hasChanges { DataController.shared.save() }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            GroupHaptics.refuse()
            Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")
            nameFocusRequest += 1
            return
        }
        saveNameAndColour()
        GroupHaptics.success()
        dismiss()
    }
}

private struct MemberChip: View {
    let category: Category
    /// The group's only category: its × is dimmed, as a group can't be left empty.
    let isLast: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Text(category.wrappedEmoji).font(.app(.subheadline))
            Text(category.wrappedName)
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
                    .opacity(isLast ? 0.4 : 1)
                    .frame(width: 30, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.leading, 11)
        .padding(.trailing, 2)
        .frame(height: 38)
        .glassField(in: Capsule(), isFocused: false)
        // One element: its name, with Remove as an action, so activating the chip doesn't remove it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(category.wrappedName))
        .accessibilityAction(named: Text("Remove from Group"), remove)
    }
}

/// Wraps chips onto as many lines as they need, leading-aligned (and so right-aligned in Arabic, Hebrew and Urdu).
@available(iOS 16.0, *)
struct GroupChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size _: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(shakes * .pi * 4), y: 0))
    }
}
