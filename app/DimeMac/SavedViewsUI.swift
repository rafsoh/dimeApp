//
//  SavedViewsUI.swift
//  DimeMac
//
//  Saved views in the sidebar, under the four pages; the panel that names one; and what an open view adds to its
//  page: its name with a switch between its list and its charts, Save View, Update View, and what shows when the
//  accounts or categories it was narrowed to are gone.
//

import SwiftUI

// MARK: - Sidebar

struct SavedViewsSection: View {
    @EnvironmentObject private var model: MacModel
    // Redrawn once the store is open, when there are amounts to show.
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager
    @State private var namesNew = false
    @State private var drag: Drag?
    @DMMetric private var rowHeight = DM.sidebarRow

    /// A view being dragged. It follows the pointer, and the others move aside to show where it will land.
    private struct Drag {
        let id: UUID
        var distance: CGFloat
        var destination: Int
        /// Let go, and sliding into its place.
        var isSettling = false
    }

    private static let settleTime = 0.16

    var body: some View {
        let views = model.savedViews.views
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Views").dmText(.detail, .medium).foregroundStyle(DM.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !views.isEmpty {
                    IconButton(symbol: "plus", help: String(localized: "New View"), isOn: namesNew) { startNew() }
                        .accessibilityIdentifier("newView")
                        .clickProbe("newView")
                        .floatingPanel(isPresented: $namesNew) { newPanel }
                }
            }
            .padding(.leading, DM.rowInset)
            .padding(.trailing, SavedViewRow.iconTrailing)
            .frame(height: DM.controlHeight)

            if views.isEmpty {
                EmptyViewsRow(action: startNew)
                    .floatingPanel(isPresented: $namesNew) { newPanel }
            } else {
                list(views)
            }
        }
    }

    private var newPanel: some View {
        SavedViewPanel(model: model, editing: nil, undoManager: undoManager) { namesNew = false }
    }

    private func startNew() {
        if model.startNewView() { namesNew = true }
    }

    private func list(_ views: [SavedView]) -> some View {
        let source = drag.flatMap { drag in views.firstIndex { $0.id == drag.id } }
        return VStack(spacing: 0) {
            ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                let isDragged = index == source
                SavedViewRow(view: view, isOn: model.openViewID == view.id, isDragged: isDragged, index: index, count: views.count)
                    .offset(y: isDragged ? drag?.distance ?? 0 : CGFloat(shift(of: index, source: source)) * rowHeight)
                    .animation(isDragged ? nil : DMMotion.open, value: shift(of: index, source: source))
                    .animation(.easeOut(duration: Self.settleTime), value: isDragged && drag?.isSettling == true)
                    .zIndex(isDragged ? 1 : 0)
                    // Ahead of the row's click, which still counts when the pointer hasn't moved.
                    .highPriorityGesture(dragging(view, in: views))
            }
        }
    }

    /// How many rows one moves by to make room for the one being dragged.
    private func shift(of index: Int, source: Int?) -> Int {
        guard let source, let destination = drag?.destination, index != source else { return 0 }
        if index > source, index <= destination { return -1 }
        if index < source, index >= destination { return 1 }
        return 0
    }

    private func dragging(_ view: SavedView, in views: [SavedView]) -> some Gesture {
        // Against the window: the row itself moves with the pointer.
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                guard drag?.isSettling != true, let source = views.firstIndex(where: { $0.id == view.id }) else { return }
                // Kept in the list, which is all it can be moved in.
                let distance = min(max(value.translation.height, -CGFloat(source) * rowHeight), CGFloat(views.count - 1 - source) * rowHeight)
                drag = Drag(id: view.id, distance: distance, destination: source + Int((distance / rowHeight).rounded()))
            }
            .onEnded { _ in
                guard let ended = drag, !ended.isSettling else { return }
                guard let source = views.firstIndex(where: { $0.id == ended.id }) else {
                    drag = nil
                    return
                }
                // It slides into its place first, so swapping in the saved order moves nothing.
                drag?.isSettling = true
                drag?.distance = CGFloat(ended.destination - source) * rowHeight
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleTime) {
                    var still = SwiftUI.Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        if let current = model.savedViews.views.first(where: { $0.id == ended.id }) {
                            model.move(current, to: ended.destination, undoManager: undoManager)
                        }
                        drag = nil
                    }
                }
            }
    }
}

/// Where the views will be, before there are any.
private struct EmptyViewsRow: View {
    let action: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DM.sidebarRow

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                DimeIcon("plus", size: 16)
                Text("New View").dmText(.body, .medium).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? DM.ink : DM.secondary)
            .padding(.horizontal, DM.rowInset)
            .frame(height: height)
            .background(DM.selection.opacity(isHovered ? 0.5 : 0), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help("Keep the Log or Insights with the filters and dates you use often")
        .accessibilityIdentifier("newView")
        .clickProbe("newView")
    }
}

/// A view: its emoji, its name and what it adds up to, in the same places as a page's icon and name. Its menu takes
/// the amount's place under the pointer.
private struct SavedViewRow: View {
    /// An icon button's own space around its icon is 6 pt, so this puts the icon where a row's text ends.
    static let iconTrailing = DM.rowInset - (DM.controlHeight - 16) / 2

    let view: SavedView
    let isOn: Bool
    let isDragged: Bool
    let index: Int
    let count: Int
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @State private var isHovered = false
    @State private var isEditing = false
    @State private var anchor: NSView?
    @DMMetric private var height = DM.sidebarRow

    private var amount: String? {
        model.amount(of: view).map { MoneyText.string($0.amount, currencyCode: model.mainCurrency, sign: $0.isIncome ? .income : .none, showCents: false) }
    }

    var body: some View {
        let amount = amount
        let showsMenu = (isHovered || isEditing) && !isDragged
        ZStack(alignment: .trailing) {
            Button { model.open(view) } label: {
                HStack(spacing: 8) {
                    EmojiGlyph(emoji: view.emoji)
                    Text(verbatim: view.name).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(verbatim: amount ?? "").dmText(.detail).foregroundStyle(DM.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        // Always room for the menu's icon, so the name doesn't change length under the pointer.
                        .frame(minWidth: 16, alignment: .trailing)
                        .opacity(showsMenu ? 0 : 1)
                }
                .padding(.horizontal, DM.rowInset)
                .frame(height: height)
                .background(DM.selection.opacity(isOn || isDragged ? 1 : (showsMenu ? 0.5 : 0)), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(view.name)
            .accessibilityLabel(Text(verbatim: view.name))
            .accessibilityValue(Text(verbatim: amount ?? ""))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("savedView")
            .clickProbe("savedView")

            IconButton(symbol: "ellipsis", help: String(localized: "More")) {
                if let anchor { popUpMenu(entries, below: anchor) }
            }
            .background(MenuAnchor(view: $anchor))
            .clickProbe("savedViewMenu")
            .padding(.trailing, Self.iconTrailing)
            .opacity(showsMenu ? 1 : 0)
            .allowsHitTesting(showsMenu)
            // The row's right-click menu has the same for VoiceOver.
            .accessibilityHidden(true)
        }
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: showsMenu)
        .contextMenu { contextMenu }
        .floatingPanel(isPresented: $isEditing) {
            SavedViewPanel(model: model, editing: view, undoManager: undoManager) { isEditing = false }
        }
    }

    private var otherPage: MacPage {
        if isOn { return model.page == .insights ? .log : .insights }
        return view.page == .insights ? .log : .insights
    }

    private var otherPageTitle: String {
        String(localized: "Open in \(otherPage.title)")
    }

    private var entries: [MenuEntry] {
        [
            MenuEntry(title: String(localized: "Edit View")) { edit() },
            MenuEntry(title: otherPageTitle) { model.open(view, on: otherPage) },
            MenuEntry(title: String(localized: "Duplicate")) { model.duplicate(view, undoManager: undoManager) },
            .separator,
            MenuEntry(title: String(localized: "Delete")) { model.delete(view, undoManager: undoManager) },
        ]
    }

    @ViewBuilder private var contextMenu: some View {
        Button("Edit View") { edit() }
        Button(otherPageTitle) { model.open(view, on: otherPage) }
        Button("Duplicate") { model.duplicate(view, undoManager: undoManager) }
        Divider()
        Button("Move Up") { model.move(view, to: index - 1, undoManager: undoManager) }.disabled(index == 0)
        Button("Move Down") { model.move(view, to: index + 1, undoManager: undoManager) }.disabled(index >= count - 1)
        Divider()
        Button("Delete", role: .destructive) { model.delete(view, undoManager: undoManager) }
    }

    private func edit() {
        // After the menu that asked for it has gone.
        DispatchQueue.main.async { isEditing = true }
    }
}

// MARK: - Naming

/// A view's emoji, name and dates, for a new one or one that's there. The emoji picker takes the panel's place while
/// it's needed, because only one panel is open at a time.
struct SavedViewPanel: View {
    let model: MacModel
    let editing: SavedView?
    let undoManager: UndoManager?
    let onDone: () -> Void
    @State private var name: String
    @State private var emoji: String
    @State private var isFixed: Bool
    @State private var picksEmoji = false
    @State private var isEmojiHovered = false
    @FocusState private var nameFocused: Bool
    @DMMetric private var height = DM.controlHeight

    /// Read once, so a change of period under the panel doesn't change what it offers.
    private let span: Span
    private let period: String

    private static let longestName = 40

    init(model: MacModel, editing: SavedView?, undoManager: UndoManager?, onDone: @escaping () -> Void) {
        self.model = model
        self.editing = editing
        self.undoManager = undoManager
        self.onDone = onDone
        if let editing {
            span = Span(rawValue: editing.span) ?? .month
            period = model.periodLabel(model.fixedPeriod(for: editing), span: span)
            _name = State(initialValue: editing.name)
            _emoji = State(initialValue: editing.emoji)
            _isFixed = State(initialValue: editing.firstDay != nil)
        } else {
            let suggested = model.suggestedView()
            span = model.span
            period = model.periodLabel(model.interval())
            _name = State(initialValue: suggested.name)
            _emoji = State(initialValue: suggested.emoji)
            _isFixed = State(initialValue: !model.isCurrentPeriod)
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if picksEmoji {
            EmojiPicker { picked in
                emoji = picked
                picksEmoji = false
            }
        } else {
            form
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { picksEmoji = true } label: {
                    EmojiGlyph(emoji: emoji, slot: 20)
                        .frame(width: height, height: height)
                        .background(isEmojiHovered ? DM.fillHoverOnCard : DM.fillOnCard, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { isEmojiHovered = $0 }
                .animation(DMMotion.hover, value: isEmojiHovered)
                .help("Choose Emoji")
                .accessibilityLabel(Text("Emoji, \(emoji)"))
                .clickProbe("viewEmoji")
                FieldBox(isFocused: nameFocused) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .onSubmit(save)
                        .onChange(of: name) { if name.count > Self.longestName { name = String(name.prefix(Self.longestName)) } }
                        .accessibilityIdentifier("viewName")
                }
            }

            Text("Dates").dmText(.detail, .medium).foregroundStyle(DM.secondary)
                .padding(.top, 16)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            if span == .custom {
                Text(verbatim: period).dmText(.body).lineLimit(1).frame(height: DM.controlHeight)
            } else {
                RadioButton(title: model.followingTitle(span), isOn: !isFixed) { isFixed = false }
                RadioButton(title: String(localized: "Only \(period)"), isOn: isFixed) { isFixed = true }
                    .clickProbe("viewFixed")
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: onDone).buttonStyle(SecondaryButtonStyle())
                Button("Save", action: save).buttonStyle(PrimaryButtonStyle())
                    .disabled(trimmedName.isEmpty)
                    .clickProbe("saveViewDone")
            }
            .padding(.top, 16)
        }
        .padding(DM.panelInset)
        .frame(minWidth: 280, alignment: .leading)
        .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return NSSound.beep() }
        if let editing {
            // As it is now: something else about it can have changed on another Mac meanwhile.
            if let current = model.savedViews.views.first(where: { $0.id == editing.id }) {
                model.edit(current, name: trimmedName, emoji: emoji, fixed: span == .custom ? nil : isFixed, undoManager: undoManager)
            }
        } else {
            model.saveView(name: trimmedName, emoji: emoji, fixed: isFixed, undoManager: undoManager)
        }
        onDone()
    }
}

// MARK: - On the page

/// The page's title: its own name, or the open view's with a switch between its list and its charts.
struct ViewTitle: View {
    let page: MacPage
    @EnvironmentObject private var model: MacModel

    var body: some View {
        if let view = model.openView {
            HStack(spacing: 12) {
                // As long as it is, up to what the bar's controls leave. In a wide window that keeps the period's kinds in it.
                AtMost(width: model.isPageNarrow ? 340 : min(340, model.pageWidth - 780)) {
                    Text(verbatim: view.name).dmText(.title).foregroundStyle(DM.ink).lineLimit(1).truncationMode(.tail)
                        .help(view.name)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("viewTitle")
                }
                // Its menu in the sidebar, which is there whenever the page is this small, has the same.
                if !model.isPageTiny { ViewSwitch(page: page) }
            }
        } else {
            PageTitle(title: page == .log ? "Log" : "Insights")
        }
    }
}

/// One view at its own width, or less when it's longer than `width` or there's no room. A frame would take all of `width`.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = min(max(width, 40), proposal.width ?? .infinity)
        return subviews.first?.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A view as a list or as charts: `Segmented`, with the two pages' icons.
private struct ViewSwitch: View {
    let page: MacPage
    @EnvironmentObject private var model: MacModel
    @Environment(\.colorScheme) private var scheme
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 0) {
            ForEach([MacPage.log, .insights]) { option in
                let isOn = option == page
                Button { model.show(viewOn: option) } label: {
                    DimeIcon(option.symbol, size: 16)
                        .foregroundStyle(isOn ? DM.ink : DM.secondary)
                        .frame(width: 32, height: height - 4)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(scheme == .dark ? DM.selectionOnCard : DM.card)
                                    .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(option.title)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .clickProbe("viewAs-\(option.rawValue)")
            }
        }
        .padding(2)
        .background(DM.track, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("viewSwitch")
    }
}

/// At the end of the row of filters: keeps them as a view.
struct SaveViewButton: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @State private var namesView = false

    var body: some View {
        Button("Save View") { namesView = true }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("saveView")
            .clickProbe("saveView")
            .floatingPanel(isPresented: $namesView, alignsTrailing: true) {
                SavedViewPanel(model: model, editing: nil, undoManager: undoManager) { namesView = false }
            }
    }
}

/// In its place while an open view's filters or dates aren't the saved ones.
struct UpdateViewButton: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Button("Update View") { model.updateView(undoManager: undoManager) }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(!model.canSaveView)
            .accessibilityIdentifier("updateView")
            .clickProbe("updateView")
    }
}

/// Instead of the page, for a view whose accounts or categories were all deleted.
struct BrokenViewState: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        EmptyState(symbol: "line.3.horizontal.decrease", title: String(localized: "This view has lost its filters"),
                   message: String(localized: "The accounts or categories it showed were deleted.")) {
            Button("Edit Filters") { model.asksForFilters = true }.buttonStyle(PrimaryButtonStyle())
            Button("Delete View") { if let view = model.openView { model.delete(view, undoManager: undoManager) } }
                .buttonStyle(SecondaryButtonStyle(destructive: true))
        }
    }
}
