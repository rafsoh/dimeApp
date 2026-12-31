//
//  ReorderableRows.swift
//  DimeMac
//
//  Rows of one height that can be dragged into another order. The one dragged follows the pointer, and the others move
//  aside to show where it will land.
//

import SwiftUI

struct ReorderableRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let rowHeight: CGFloat
    /// The row that's open, above the others. Nothing can be dragged meanwhile: they aren't one height.
    var open: Item.ID?
    /// Which one, and its place once it's out of the list.
    let onMove: (Item.ID, Int) -> Void
    @ViewBuilder let row: (Item) -> Row

    private struct Drag {
        let id: Item.ID
        var distance: CGFloat
        var destination: Int
        var isSettling = false
    }

    @State private var drag: Drag?
    private var settleTime: Double { 0.16 }

    var body: some View {
        let source = drag.flatMap { drag in items.firstIndex { $0.id == drag.id } }
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isDragged = index == source
                row(item)
                    .background(DM.hover.opacity(isDragged ? 1 : 0), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                    .offset(y: isDragged ? drag?.distance ?? 0 : CGFloat(shift(of: index, source: source)) * rowHeight)
                    .animation(isDragged ? nil : DMMotion.open, value: shift(of: index, source: source))
                    .animation(.easeOut(duration: settleTime), value: isDragged && drag?.isSettling == true)
                    .zIndex(isDragged || item.id == open ? 1 : 0)
                    // Ahead of the row's click, which still counts when the pointer hasn't moved.
                    .highPriorityGesture(dragging(item), including: open == nil && items.count > 1 ? .all : .subviews)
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

    private func dragging(_ item: Item) -> some Gesture {
        // Against the window: the row itself moves with the pointer.
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                guard drag?.isSettling != true, let source = items.firstIndex(where: { $0.id == item.id }) else { return }
                // Kept in the list, which is all it can be moved in.
                let distance = min(max(value.translation.height, -CGFloat(source) * rowHeight), CGFloat(items.count - 1 - source) * rowHeight)
                drag = Drag(id: item.id, distance: distance, destination: source + Int((distance / rowHeight).rounded()))
            }
            .onEnded { _ in
                guard let ended = drag, !ended.isSettling else { return }
                guard let source = items.firstIndex(where: { $0.id == ended.id }) else {
                    drag = nil
                    return
                }
                // It slides into its place first, so swapping in the saved order moves nothing.
                drag?.isSettling = true
                drag?.distance = CGFloat(ended.destination - source) * rowHeight
                DispatchQueue.main.asyncAfter(deadline: .now() + settleTime) {
                    var still = SwiftUI.Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        if ended.destination != source { onMove(ended.id, ended.destination) }
                        drag = nil
                    }
                }
            }
    }
}
