//
//  CategoryGroupViews.swift
//  dime
//
//  Groups in Settings › Categories: the folder icon, picking categories for a group (with the emoji that flies into
//  the Group button), and the sheet that names and colours a group. Rules: docs/category-groups.md.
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

/// A group in a row: a folder in the group's colour.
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
}

/// Where the emojis, the Group button's folder and the page itself are on screen, so an emoji can fly between them.
/// Asks UIKit at the moment of the tap: SwiftUI's named spaces were off by the header's height inside a List.
final class FlightAnchors {
    static let page = "page" as NSString
    static let folder = "folder" as NSString

    private let views = NSMapTable<NSObject, UIView>.strongToWeakObjects()

    func set(_ view: UIView, for id: NSObject) {
        views.setObject(view, forKey: id)
    }

    /// The middle of what's marked with `id`, on the page.
    func point(of id: NSObject) -> CGPoint? {
        guard let view = views.object(forKey: id), let page = views.object(forKey: Self.page),
              let window = view.window, window === page.window else { return nil }
        return view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: page)
    }
}

/// Goes behind a view to mark where it is.
struct FlightAnchor: UIViewRepresentable {
    let id: NSObject
    let anchors: FlightAnchors

    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context _: Context) {
        anchors.set(view, for: id)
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
    let anchors: FlightAnchors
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
        .background(FlightAnchor(id: FlightAnchors.page, anchors: anchors))
        // Points from UIKit count from the left in every language.
        .environment(\.layoutDirection, .leftToRight)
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

/// Cancel and Group, in place of the page's usual bottom bar. With nothing ticked in a group that exists, Group turns
/// into Delete, as a group is never empty.
struct GroupPickingBar: View {
    let isUnderAddButton: Bool
    let count: Int
    let isUpdating: Bool
    let anchors: FlightAnchors
    /// Grows for a moment as each emoji lands.
    let bump: Int
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var swelling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDeleting: Bool { isUpdating && count == 0 }
    private var isDisabled: Bool { !isUpdating && count == 0 }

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
                    Image(systemName: isDeleting ? "trash.fill" : "folder.fill")
                        .font(.app(.body, weight: .semibold))
                        .background(FlightAnchor(id: FlightAnchors.folder, anchors: anchors))
                        .scaleEffect(swelling ? 1.25 : 1)
                        .onChange(of: bump) { _ in
                            guard !reduceMotion else { return }
                            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { swelling = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { swelling = false }
                            }
                        }
                    Group {
                        if isDeleting {
                            Text("Delete")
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
                .foregroundColor(isDeleting ? .white : isDisabled ? Color.SubtitleText : Color.LightIcon)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
            }
            // The button is grey, not faded, until something is ticked: a faded one was too pale to read.
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: isDeleting ? Color.AlertRed : isDisabled ? .glassTint : Color.DarkBackground, fallback: isDeleting ? Color.AlertRed : isDisabled ? Color.SecondaryBackground : Color.DarkBackground)
            .disabled(isDisabled)
            .accessibilityLabel(isDeleting ? Text("Delete Group") : isUpdating ? Text("Update Group") : Text("Make Group"))
            .accessibilityValue(Text("\(count) categories"))
        }
        .settingsBarInset(isUnderAddButton: isUnderAddButton)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

// MARK: - Naming and colouring a group

/// Names and colours a group, new or not. Laid out exactly as a category's sheet, with the folder where its emoji goes.
struct GroupEditorSheet: View {
    /// Nil for a new group.
    let group: CategoryGroup?
    let categories: [Category]
    let income: Bool
    let bottomSpacers: Bool
    /// Goes to ticking categories, with what's been typed. The colour is nil until one is picked here.
    let chooseCategories: (_ name: String, _ colour: String?) -> Void
    /// Called however the sheet closes, so a new group's name isn't lost by swiping it away to change the ticks.
    let keepDraft: (_ name: String, _ colour: String?) -> Void
    let save: (_ name: String, _ colour: String?) -> Void
    /// The close button: a new group is dropped, an existing one is left as it was.
    let close: () -> Void

    @Environment(\.dismiss) var dismiss
    @State private var name: String
    @State private var pickedColour: String?
    @State private var showingColourPicker = false
    @State private var nameFocusRequest = 0
    @State private var focusedField = CategoryEditorField.name

    init(group: CategoryGroup?, categories: [Category], income: Bool, name: String, colour: String? = nil, bottomSpacers: Bool,
         chooseCategories: @escaping (String, String?) -> Void = { _, _ in }, keepDraft: @escaping (String, String?) -> Void = { _, _ in }, save: @escaping (String, String?) -> Void, close: @escaping () -> Void = {}) {
        self.group = group
        self.categories = categories
        self.income = income
        self.bottomSpacers = bottomSpacers
        self.chooseCategories = chooseCategories
        self.keepDraft = keepDraft
        self.save = save
        self.close = close
        _name = State(initialValue: name)
        _pickedColour = State(initialValue: colour)
    }

    /// Without a colour of its own, a group has its first category's.
    private var colour: String {
        pickedColour ?? group?.wrappedColour(members: categories) ?? categories.first?.wrappedColour ?? Color.colorArray[0]
    }

    private var tint: Color { income ? Color.IncomeGreen : Color(hex: colour) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close", action: closeSheet)
                    .hiddenInSideBar()

                Spacer()

                GlassIconButton(systemName: "checklist", accessibilityLabel: "Choose Categories", action: choose)
                    .hiddenInSideBar()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: group == nil ? "New Group" : "Update Group")
            }

            Spacer(minLength: 16)

            Image(systemName: "folder.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundColor(tint)
                .animation(.easeOut(duration: 0.15), value: colour)
                .frame(width: 96, height: 96)
                .glassField(in: RoundedRectangle(cornerRadius: 28, style: .continuous), isFocused: false)
                .accessibilityHidden(true)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                if !income {
                    CategoryColourTile(selection: Binding(get: { colour }, set: { pickedColour = $0 }), isActive: $showingColourPicker, used: []) {
                        nameFocusRequest += 1
                    }
                    .onChange(of: showingColourPicker) { showing in
                        if showing { focusedField = .colour }
                    }
                }

                NormalTextField(text: $name, placeholder: String(localized: "Group Name"), autofocus: true, focusRequest: nameFocusRequest, onFocus: {
                    focusedField = .name
                }, action: confirm)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .glassField(in: Capsule(), isFocused: focusedField == .name)

                CategoryConfirmButton(systemImage: group == nil ? "plus" : "checkmark", accessibilityLabel: group == nil ? "Make Group" : "Save", action: confirm)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxHeight: bottomSpacers ? 350 : .infinity, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .sheetBackground()
        .onDisappear { keepDraft(name, pickedColour) }
        .sideBarSheet {
            SideBarCloseItem(action: closeSheet)
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: choose) {
                    Label("Choose Categories", systemImage: "checklist")
                }
            }
        }
    }

    private func closeSheet() {
        close()
        dismiss()
    }

    private func choose() {
        chooseCategories(name.trimmingCharacters(in: .whitespacesAndNewlines), pickedColour)
        dismiss()
    }

    private func confirm() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            GroupHaptics.refuse()
            Toasts.shared.showProblem("Missing Name", systemImage: "character.cursor.ibeam")
            nameFocusRequest += 1
            return
        }
        save(trimmed, pickedColour)
        dismiss()
    }
}
