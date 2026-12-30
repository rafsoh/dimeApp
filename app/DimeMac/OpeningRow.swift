//
//  OpeningRow.swift
//  DimeMac
//
//  A row that opens in place into a card. One number, from 0 closed to 1 open, sets the card's height, how much of the
//  content shows and the space around it, so they always agree, also when it turns round halfway because another row
//  was picked. The content is laid out at its full size from the start and uncovered as the card grows.
//

import SwiftUI

struct OpeningRow<Item, Row: View, Detail: View>: View {
    enum Surface {
        /// Lifted off the page.
        case card
        /// A fill, for a row that's on a card already.
        case fill
    }

    /// The space above and below an open row. Clear of the fade under the bar.
    static var gap: CGFloat { 12 }

    let isOpen: Bool
    /// What the content is made from. The last one is kept while the row closes.
    let item: Item?
    /// The content goes over the row instead of under it, when it draws the row's own line too.
    var covers = false
    var surface = Surface.card
    /// Scrolls just enough to keep it in view as it grows.
    var scroll: (UnitPoint?) -> Void = { _ in }
    @ViewBuilder let row: Row
    @ViewBuilder let detail: (Item) -> Detail

    @State private var isShown: Bool
    @State private var isMounted: Bool
    /// Open and no longer moving.
    @State private var isSettled: Bool
    @State private var kept: Item?
    @State private var motion = Motion()

    /// Kept out of the view's state: changing it draws nothing.
    private final class Motion {
        var turn = 0
        var isGrowing = false
        /// It was partly above the top when it opened, so it glides into view instead of being held there.
        var startedAbove = false
        var isAbove = false
    }

    private struct Fit: Equatable {
        var height: CGFloat = 0
        var isAbove = false
        var isBelow = false
        var isTall = false
    }

    init(isOpen: Bool, item: Item?, covers: Bool = false, surface: Surface = .card, scroll: @escaping (UnitPoint?) -> Void = { _ in },
         @ViewBuilder row: () -> Row, @ViewBuilder detail: @escaping (Item) -> Detail) {
        self.isOpen = isOpen
        self.item = item
        self.covers = covers
        self.surface = surface
        self.scroll = scroll
        self.row = row()
        self.detail = detail
        _isShown = State(initialValue: isOpen)
        _isMounted = State(initialValue: isOpen)
        _isSettled = State(initialValue: isOpen)
        _kept = State(initialValue: isOpen ? item : nil)
    }

    var body: some View {
        let progress: CGFloat = isShown ? 1 : 0
        let gap = surface == .card ? Self.gap : 4
        OpeningGap(progress: progress, gap: gap) {
            OpeningLayout(progress: progress, covers: covers) {
                row
                if isMounted, let shown = item ?? kept {
                    detail(shown)
                        .opacity(isShown ? 1 : 0)
                        // Content that appears where the next rows were takes no clicks until it has stopped: one made
                        // just before was meant for one of those rows, not for whatever has slid under the pointer.
                        .allowsHitTesting(isOpen && (covers || isSettled))
                        .accessibilityHidden(!isOpen)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .clipShape(OpeningClip(progress: progress))
            .onGeometryChange(for: Fit.self) { proxy in
                guard let visible = proxy.bounds(of: .scrollView) else { return Fit() }
                return Fit(height: proxy.size.height, isAbove: visible.minY > 0.5, isBelow: proxy.size.height + gap > visible.maxY + 0.5,
                           isTall: proxy.size.height + gap * 2 > visible.height)
            } action: { fit in
                follow(fit)
            }
            .background {
                if surface == .fill {
                    RoundedRectangle(cornerRadius: DM.radius, style: .continuous).fill(DM.hoverOnCard).padding(.horizontal, 2).opacity(isShown ? 1 : 0)
                }
            }
            .dmCard(isOn: isShown && surface == .card, tellsContent: surface == .card)
        }
        .zIndex(isShown ? 1 : 0)
        .onChange(of: isOpen) { _, isOpen in turn(isOpen) }
    }

    private func turn(_ isOpen: Bool) {
        motion.turn += 1
        let turn = motion.turn
        motion.isGrowing = isOpen
        isSettled = false
        if isOpen {
            kept = item
            isMounted = true
            motion.startedAbove = motion.isAbove
            if motion.startedAbove { withAnimation(DMMotion.open) { scroll(.top) } }
        }
        withAnimation(DMMotion.open, completionCriteria: .logicallyComplete) {
            isShown = isOpen
        } completion: {
            // It has turned round since: the later turn finishes it.
            guard motion.turn == turn else { return }
            isSettled = isOpen
            // The last fraction of a point of the way.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard motion.turn == turn else { return }
                motion.isGrowing = false
                guard !isOpen else { return }
                isMounted = false
                kept = nil
            }
        }
    }

    private func follow(_ fit: Fit) {
        motion.isAbove = fit.isAbove
        guard motion.isGrowing, !motion.startedAbove, fit.isAbove || fit.isBelow else { return }
        scroll(fit.isTall ? .top : nil)
    }
}

/// The row, and its content under it or over it, as tall as `progress` of the way between closed and open.
private struct OpeningLayout: Layout {
    var progress: CGFloat
    let covers: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let given = ProposedViewSize(width: proposal.width, height: nil)
        let closed = row.sizeThatFits(given)
        guard subviews.count > 1 else { return CGSize(width: proposal.width ?? closed.width, height: closed.height) }
        let content = subviews[1].sizeThatFits(given)
        let growth = covers ? max(content.height - closed.height, 0) : content.height
        return CGSize(width: proposal.width ?? max(closed.width, content.width), height: closed.height + growth * min(max(progress, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let row = subviews.first else { return }
        let given = ProposedViewSize(width: bounds.width, height: nil)
        row.place(at: bounds.origin, proposal: given)
        guard subviews.count > 1 else { return }
        let top = covers ? 0 : row.sizeThatFits(given).height
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + top), proposal: given)
    }
}

/// The space above and below, on the same number as the height.
private struct OpeningGap: Layout {
    var progress: CGFloat
    let gap: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height + gap * 2 * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.minY + gap * progress), proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Cuts the content off at the card's edge while it moves. At rest it doesn't, so a tooltip can hang out of the card.
private struct OpeningClip: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if progress < 0.001 || progress > 0.999 { return Path(rect.insetBy(dx: -400, dy: -400)) }
        return Path(roundedRect: rect, cornerRadius: DM.panelRadius, style: .continuous)
    }
}
