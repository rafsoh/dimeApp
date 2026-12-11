//
//  Reordering.swift
//  dime
//
//  Hold a card, then drag it to a new spot: the budgets, goals and debts on the Plan tab and the Quick Add
//  templates. The cards around it make room as it moves, and it settles into its new spot when let go.
//
//  SwiftUI's own drag and drop can't take the shadow off the lifted card, and lifts a picture of the card as the
//  button draws it while pressed: slightly shrunk, inside square corners. So the drag and the card's menu are
//  UIKit interactions on the scroll view the cards are in, which draw the lifted card afresh, clipped to its
//  corners, with no shadow. The cards themselves stay SwiftUI buttons; taps and scrolling are untouched.
//

import CoreData
import SwiftUI
import UIKit

/// The cards a page can reorder and the one being dragged. A page keeps one, lays its cards out in
/// `arranged(_:in:)`, marks each with `reorderCell` and its scroll content with `reorderContainer`.
final class ReorderState: ObservableObject {
    struct Session: Equatable {
        /// The card being dragged.
        let id: NSManagedObjectID
        /// The cards it can move among, in the order they're showing.
        let group: String
        var order: [NSManagedObjectID]
    }

    /// The drag under way. Its order is what the page shows until the drag ends and it's saved.
    @Published fileprivate(set) var session: Session?

    /// Where each card on screen is, in the window, and what it is.
    fileprivate var cells: [NSManagedObjectID: ReorderFrame] = [:]
    /// Each group's cards in the order the page last laid them out.
    fileprivate var groups: [String: [NSManagedObjectID]] = [:]

    // Set by `reorderContainer` with each update, so they see the page as it is.
    fileprivate var preview: (NSManagedObjectID) -> AnyView? = { _ in nil }
    fileprivate var menu: (NSManagedObjectID) -> UIMenu? = { _ in nil }
    fileprivate var commit: (String, [NSManagedObjectID]) -> Void = { _, _ in }

    /// The items in the order to show them: as they are, or as the drag has them while one is being dragged.
    func arranged<Item: NSManagedObject>(_ items: [Item], in group: String) -> [Item] {
        let ids = items.map(\.objectID)
        groups[group] = ids

        guard let session, session.group == group else {
            return items
        }

        var byID: [NSManagedObjectID: Item] = [:]
        for item in items {
            byID[item.objectID] = item
        }
        let inOrder = Set(session.order)
        return session.order.compactMap { byID[$0] } + items.filter { !inOrder.contains($0.objectID) }
    }

    /// Moves a card one spot earlier or later and saves it, for VoiceOver.
    fileprivate func step(_ id: NSManagedObjectID, in group: String, by offset: Int) {
        guard session == nil, var order = groups[group], let from = order.firstIndex(of: id) else { return }
        let to = from + offset
        guard order.indices.contains(to) else { return }

        order.swapAt(from, to)
        withAnimation(ReorderState.reflow) {
            commit(group, order)
            // An order kept outside the store changes nothing the page watches.
            objectWillChange.send()
        }
    }

    /// How the cards make room as the dragged one passes.
    fileprivate static let reflow = Animation.spring(response: 0.32, dampingFraction: 0.86)
}

/// An order cards were dragged into, kept on this device only, outside the store: it isn't synced or backed up.
/// Cards it doesn't know yet, like new ones, come after those it does, in the order they'd have otherwise.
enum LocalOrder {
    private static let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")

    private static func storageKey(_ list: String) -> String {
        "localOrder.\(list)"
    }

    /// The object's id if it has one, which stays the same if the store is rebuilt from iCloud.
    static func key(for object: NSManagedObject) -> String {
        if object.entity.attributesByName["id"] != nil, let id = object.value(forKey: "id") as? UUID {
            return id.uuidString
        }
        return object.objectID.uriRepresentation().absoluteString
    }

    static func sorted<Item: NSManagedObject>(_ items: [Item], list: String) -> [Item] {
        guard let saved = defaults?.stringArray(forKey: storageKey(list)), !saved.isEmpty else { return items }

        var position: [String: Int] = [:]
        for (index, key) in saved.enumerated() where position[key] == nil {
            position[key] = index
        }

        return items.enumerated()
            .sorted { lhs, rhs in
                (position[key(for: lhs.element)] ?? Int.max, lhs.offset) < (position[key(for: rhs.element)] ?? Int.max, rhs.offset)
            }
            .map(\.element)
    }

    /// Saves `ordered` in that order, ahead of the cards the list already had, which keep theirs.
    static func save(_ ordered: [NSManagedObject], list: String) {
        let keys = ordered.map(key(for:))
        let moved = Set(keys)
        let rest = (defaults?.stringArray(forKey: storageKey(list)) ?? []).filter { !moved.contains($0) }
        defaults?.set(keys + rest, forKey: storageKey(list))
    }
}

/// A card as the drag sees it.
struct ReorderFrame: Equatable {
    var frame: CGRect
    /// nil for a card that has a menu but stays where it is.
    var group: String?
    var cornerRadius: CGFloat
}

private struct ReorderFramesKey: PreferenceKey {
    static let defaultValue: [NSManagedObjectID: ReorderFrame] = [:]

    static func reduce(value: inout [NSManagedObjectID: ReorderFrame], nextValue: () -> [NSManagedObjectID: ReorderFrame]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// A card that can be dragged among the others of its `group`, or, with no group, one that only has a menu.
    /// `cornerRadius` is its card's, which the lifted card is clipped to.
    func reorderCell(_ id: NSManagedObjectID, group: String?, cornerRadius: CGFloat, state: ReorderState) -> some View {
        modifier(ReorderCellModifier(id: id, group: group, cornerRadius: cornerRadius, state: state))
    }

    /// Lets the cards marked with `reorderCell` inside be dragged and given menus. Put it on the scroll view's
    /// content. `preview` draws a card as it's lifted, `menu` is its menu if it has one, and `commit` saves a
    /// group's new order when a drag ends.
    func reorderContainer(_ state: ReorderState, preview: @escaping (NSManagedObjectID) -> AnyView?, menu: @escaping (NSManagedObjectID) -> UIMenu? = { _ in nil }, commit: @escaping (String, [NSManagedObjectID]) -> Void) -> some View {
        modifier(ReorderContainerModifier(state: state, preview: preview, menu: menu, commit: commit))
    }
}

private struct ReorderCellModifier: ViewModifier {
    let id: NSManagedObjectID
    let group: String?
    let cornerRadius: CGFloat
    @ObservedObject var state: ReorderState

    func body(content: Content) -> some View {
        let lifted = state.session?.id == id

        content
            // The card's spot stays as a soft blank while the card itself is up under the finger.
            .opacity(lifted ? 0 : 1)
            .background {
                if lifted {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.PrimaryText.opacity(0.06))
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ReorderFramesKey.self, value: [id: ReorderFrame(frame: proxy.frame(in: .global), group: group, cornerRadius: cornerRadius)])
                }
            }
            .modifier(ReorderAccessibility(id: id, group: group, state: state))
    }
}

private struct ReorderAccessibility: ViewModifier {
    let id: NSManagedObjectID
    let group: String?
    let state: ReorderState

    func body(content: Content) -> some View {
        if let group {
            content
                .accessibilityAction(named: Text("Move Earlier")) {
                    state.step(id, in: group, by: -1)
                }
                .accessibilityAction(named: Text("Move Later")) {
                    state.step(id, in: group, by: 1)
                }
        } else {
            content
        }
    }
}

private struct ReorderContainerModifier: ViewModifier {
    let state: ReorderState
    let preview: (NSManagedObjectID) -> AnyView?
    let menu: (NSManagedObjectID) -> UIMenu?
    let commit: (String, [NSManagedObjectID]) -> Void

    /// The page's environment, so the lifted card is drawn in the same colours, text size and store.
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        content
            .background(ReorderInstaller(state: state, configure: configure))
            .onPreferenceChange(ReorderFramesKey.self) { cells in
                state.cells = cells
            }
    }

    private func configure(_ state: ReorderState) {
        let environment = environment
        let preview = preview
        state.preview = { id in
            preview(id).map { AnyView($0.environment(\.self, environment)) }
        }
        state.menu = menu
        state.commit = commit
    }
}

// MARK: - UIKit

/// Finds the scroll view the cards are in and puts the drag, drop and menu interactions on it.
private struct ReorderInstaller: UIViewRepresentable {
    let state: ReorderState
    let configure: (ReorderState) -> Void

    func makeCoordinator() -> ReorderCoordinator {
        ReorderCoordinator(state: state)
    }

    func makeUIView(context: Context) -> ReorderAnchorView {
        let view = ReorderAnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: ReorderAnchorView, context: Context) {
        configure(state)
        context.coordinator.state = state
        context.coordinator.attach(from: view)
    }

    static func dismantleUIView(_: ReorderAnchorView, coordinator: ReorderCoordinator) {
        coordinator.detach()
    }
}

private final class ReorderAnchorView: UIView {
    weak var coordinator: ReorderCoordinator?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        coordinator?.attach(from: self)
    }
}

/// A step of a hold or drag, for UI tests (see UITestProbe).
private func trace(_ event: @autoclosure () -> String) {
    #if DEBUG
    UITestProbe.reorder(event())
    #endif
}

@MainActor
private final class ReorderCoordinator: NSObject {
    var state: ReorderState

    private weak var scrollView: UIScrollView?
    private var interactions: [UIInteraction] = []

    /// The card a lift started on, until the drag begins.
    private var pending: ReorderState.Session?
    /// The card last under the finger, so a card moves once each time the finger reaches it.
    private var lastHit: NSManagedObjectID?
    private var committed = false
    private let haptics = UISelectionFeedbackGenerator()

    /// Scrolling while the finger is held near the top or bottom.
    private var displayLink: CADisplayLink?
    private var scrollSpeed: CGFloat = 0
    private weak var dropSession: UIDropSession?

    /// The card drawn for a menu that's showing, in the scroll view over the card itself.
    private var menuPreviewView: UIView?
    private var menuPreviewParameters: UIDragPreviewParameters?

    init(state: ReorderState) {
        self.state = state
    }

    func attach(from anchor: UIView) {
        guard anchor.window != nil else { return }

        var view = anchor.superview
        while let current = view, !(current is UIScrollView) {
            view = current.superview
        }
        guard let found = view as? UIScrollView, found !== scrollView else { return }

        detach()
        scrollView = found

        let drag = UIDragInteraction(delegate: self)
        // Off by default on iPhone.
        drag.isEnabled = true
        let drop = UIDropInteraction(delegate: self)
        let menu = UIContextMenuInteraction(delegate: self)
        interactions = [drag, drop, menu]
        interactions.forEach(found.addInteraction)
    }

    func detach() {
        stopAutoscroll()
        menuPreviewView?.removeFromSuperview()
        menuPreviewView = nil
        if let scrollView {
            interactions.forEach(scrollView.removeInteraction)
        }
        interactions = []
        scrollView = nil
    }

    // MARK: Cards

    /// The card at a point in the window: any card with a menu, or only those that can be dragged.
    private func cell(at point: CGPoint, draggable: Bool) -> (id: NSManagedObjectID, cell: ReorderFrame)? {
        state.cells
            .first { $0.value.frame.contains(point) && (!draggable || $0.value.group != nil) }
            .map { (id: $0.key, cell: $0.value) }
    }

    /// The card's frame in the scroll view.
    private func rect(for id: NSManagedObjectID) -> CGRect? {
        guard let scrollView, let window = scrollView.window, let cell = state.cells[id] else { return nil }
        return scrollView.convert(cell.frame, from: window)
    }

    /// The card drawn afresh at its size, clipped to its corners, with no shadow.
    private func preview(for id: NSManagedObjectID, scale: CGFloat) -> (view: UIView, parameters: UIDragPreviewParameters, target: UIDragPreviewTarget)? {
        guard let scrollView, let window = scrollView.window, let cell = state.cells[id], let rect = rect(for: id), let content = state.preview(id) else {
            return nil
        }

        let sized = content.frame(width: rect.width, height: rect.height)
        let view: UIView
        if #available(iOS 16.0, *) {
            let renderer = ImageRenderer(content: sized)
            renderer.scale = window.screen.scale
            renderer.isOpaque = false
            guard let image = renderer.uiImage else { return nil }
            view = UIImageView(image: image)
        } else {
            let hosting = UIHostingController(rootView: sized)
            hosting.view.backgroundColor = .clear
            hosting.overrideUserInterfaceStyle = window.traitCollection.userInterfaceStyle
            view = hosting.view
        }
        view.frame = CGRect(origin: .zero, size: rect.size)
        view.backgroundColor = .clear

        let parameters = UIDragPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: view.bounds, cornerRadius: cell.cornerRadius)
        parameters.backgroundColor = .clear
        parameters.shadowPath = UIBezierPath()

        let target = UIDragPreviewTarget(container: scrollView, center: CGPoint(x: rect.midX, y: rect.midY), transform: CGAffineTransform(scaleX: scale, y: scale))
        return (view, parameters, target)
    }

    /// The lifted card, landing in its spot as the drag ends.
    private func landing(_ preview: UITargetedDragPreview, for item: UIDragItem) -> UITargetedDragPreview? {
        guard let scrollView, let id = item.localObject as? NSManagedObjectID, let rect = rect(for: id) else {
            return preview
        }
        return preview.retargetedPreview(with: UIDragPreviewTarget(container: scrollView, center: CGPoint(x: rect.midX, y: rect.midY)))
    }

    // MARK: Moving

    /// Moves the dragged card to the spot of the card under the finger.
    private func reflow(at location: CGPoint) {
        guard var session = state.session else { return }

        let hit = cell(at: location, draggable: true)
        guard hit?.id != lastHit else { return }
        lastHit = hit?.id

        guard let hit, hit.id != session.id, hit.cell.group == session.group,
              let from = session.order.firstIndex(of: session.id),
              let to = session.order.firstIndex(of: hit.id)
        else {
            return
        }

        session.order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        trace("move")
        withAnimation(ReorderState.reflow) {
            state.session = session
        }
        haptics.selectionChanged()
        haptics.prepare()
    }

    /// Saves the order the drag left the cards in, once.
    private func commit() {
        guard !committed, let session = state.session else { return }
        committed = true

        if session.order != state.groups[session.group] {
            state.commit(session.group, session.order)
        }
    }

    /// Shows the card in its spot again, once the lifted one has landed there.
    private func finish() {
        commit()
        stopAutoscroll()
        lastHit = nil
        pending = nil

        var transaction = SwiftUI.Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            state.session = nil
        }
    }

    // MARK: Scrolling

    private func updateAutoscroll(at location: CGPoint) {
        guard let scrollView else { return }

        // How far into the top or bottom edge of the visible part the finger is.
        let y = location.y - scrollView.contentOffset.y
        let top = scrollView.adjustedContentInset.top
        let bottom = scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        let edge: CGFloat = 80

        var depth: CGFloat = 0
        if y < top + edge {
            depth = -(top + edge - y) / edge
        } else if y > bottom - edge {
            depth = (y - (bottom - edge)) / edge
        }
        scrollSpeed = max(-1, min(1, depth)) * 12

        if scrollSpeed == 0 {
            stopAutoscroll()
        } else if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(autoscroll))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func autoscroll() {
        guard let scrollView, let window = scrollView.window, let dropSession, state.session != nil else {
            stopAutoscroll()
            return
        }

        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
        let y = min(maxY, max(minY, scrollView.contentOffset.y + scrollSpeed))
        guard y != scrollView.contentOffset.y else { return }

        scrollView.contentOffset.y = y
        reflow(at: dropSession.location(in: window))
    }

    private func stopAutoscroll() {
        displayLink?.invalidate()
        displayLink = nil
        scrollSpeed = 0
    }
}

extension ReorderCoordinator: UIDragInteractionDelegate {
    func dragInteraction(_: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard state.session == nil, let window = scrollView?.window,
              let hit = cell(at: session.location(in: window), draggable: true),
              let group = hit.cell.group,
              let order = state.groups[group], order.contains(hit.id)
        else {
            return []
        }

        pending = ReorderState.Session(id: hit.id, group: group, order: order)
        trace("items")
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = hit.id
        return [item]
    }

    func dragInteraction(_: UIDragInteraction, itemsForAddingTo _: UIDragSession, withTouchAt _: CGPoint) -> [UIDragItem] {
        []
    }

    func dragInteraction(_: UIDragInteraction, previewForLifting item: UIDragItem, session _: UIDragSession) -> UITargetedDragPreview? {
        trace("lift")
        guard let id = item.localObject as? NSManagedObjectID, let preview = preview(for: id, scale: 1.03) else { return nil }
        return UITargetedDragPreview(view: preview.view, parameters: preview.parameters, target: preview.target)
    }

    func dragInteraction(_: UIDragInteraction, sessionWillBegin _: UIDragSession) {
        trace("begin")
        guard let pending else { return }
        committed = false
        lastHit = pending.id
        haptics.prepare()
        state.session = pending
    }

    func dragInteraction(_: UIDragInteraction, sessionIsRestrictedToDraggingApplication _: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_: UIDragInteraction, sessionAllowsMoveOperation _: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_: UIDragInteraction, previewForCancelling item: UIDragItem, withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
        landing(defaultPreview, for: item)
    }

    func dragInteraction(_: UIDragInteraction, item _: UIDragItem, willAnimateCancelWith animator: UIDragAnimating) {
        // Let go away from the cards: they stay as the drag left them, like a drop.
        commit()
        animator.addCompletion { [weak self] _ in
            self?.finish()
        }
    }

    func dragInteraction(_: UIDragInteraction, session _: UIDragSession, didEndWith operation: UIDropOperation) {
        trace("end\(operation.rawValue)")
        commit()
        stopAutoscroll()

        // In case no landing animation ran to show the card again.
        let id = state.session?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, id != nil, self.state.session?.id == id else { return }
            self.finish()
        }
    }
}

extension ReorderCoordinator: UIDropInteractionDelegate {
    func dropInteraction(_: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil && session.items.count == 1 && session.items.first?.localObject is NSManagedObjectID
    }

    func dropInteraction(_: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let scrollView, let window = scrollView.window, state.session != nil else {
            return UIDropProposal(operation: .cancel)
        }

        if dropSession !== session {
            trace("over")
        }
        dropSession = session
        reflow(at: session.location(in: window))
        updateAutoscroll(at: session.location(in: scrollView))
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_: UIDropInteraction, sessionDidExit _: UIDropSession) {
        stopAutoscroll()
    }

    func dropInteraction(_: UIDropInteraction, sessionDidEnd _: UIDropSession) {
        stopAutoscroll()
    }

    func dropInteraction(_: UIDropInteraction, performDrop _: UIDropSession) {
        commit()
    }

    func dropInteraction(_: UIDropInteraction, previewForDropping item: UIDragItem, withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
        landing(defaultPreview, for: item)
    }

    func dropInteraction(_: UIDropInteraction, item _: UIDragItem, willAnimateDropWith animator: UIDragAnimating) {
        animator.addCompletion { [weak self] _ in
            self?.finish()
        }
    }
}

extension ReorderCoordinator: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard state.session == nil, let view = interaction.view, let window = view.window,
              let hit = cell(at: view.convert(location, to: window), draggable: false),
              // A card that can be dragged has no menu on hold: with both, UIKit's menu takes the hold and the
              // drag never starts. Its sheet has the same actions.
              hit.cell.group == nil,
              let menu = state.menu(hit.id)
        else {
            return nil
        }

        trace("menu")
        return UIContextMenuConfiguration(identifier: hit.id, previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(_: UIContextMenuInteraction, willDisplayMenuFor _: UIContextMenuConfiguration, animator _: UIContextMenuInteractionAnimating?) {
        trace("shown")
    }

    func contextMenuInteraction(_: UIContextMenuInteraction, willEndFor _: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        trace("hidden")
        let shown = menuPreviewView
        if let animator {
            animator.addCompletion { [weak self] in
                shown?.removeFromSuperview()
                if self?.menuPreviewView === shown {
                    self?.menuPreviewView = nil
                }
            }
        } else {
            shown?.removeFromSuperview()
            menuPreviewView = nil
        }
    }

    func contextMenuInteraction(_: UIContextMenuInteraction, previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        trace("highlight")
        return menuPreview(for: configuration)
    }

    func contextMenuInteraction(_: UIContextMenuInteraction, previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        menuPreview(for: configuration)
    }

    /// The card drawn over itself in the scroll view: a menu's preview has to be in the window to lift from it,
    /// and to hand over to a drag when the finger moves.
    private func menuPreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let scrollView, let id = configuration.identifier as? NSManagedObjectID else { return nil }

        let view: UIView
        let parameters: UIDragPreviewParameters
        if let shown = menuPreviewView, shown.superview === scrollView, let shownParameters = menuPreviewParameters {
            view = shown
            parameters = shownParameters
        } else {
            guard let preview = preview(for: id, scale: 1), let rect = rect(for: id) else { return nil }
            menuPreviewView?.removeFromSuperview()
            view = preview.view
            view.frame = rect
            view.isUserInteractionEnabled = false
            scrollView.addSubview(view)
            menuPreviewView = view
            parameters = preview.parameters
            menuPreviewParameters = parameters
        }
        return UITargetedPreview(view: view, parameters: parameters)
    }
}
