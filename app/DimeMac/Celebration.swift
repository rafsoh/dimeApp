//
//  Celebration.swift
//  DimeMac
//
//  The iPhone's Celebrate Expenses: confetti over the window when something new is logged. Off until it's turned on in
//  Settings, and never with Reduce Motion on.
//

import SwiftUI

enum Celebration {
    /// The iPhone's key. Kept on each device, as there.
    static let enabledKey = "confetti"

    /// The demo shows it all the same: the Macs that take its pictures may have Reduce Motion on.
    static var isOn: Bool {
        dimeDefaults?.bool(forKey: enabledKey) == true && (MacDemo.isRequested || !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

/// Bursts once each time `count` goes up. It never takes clicks, and draws nothing in between.
struct Confetti: View {
    let count: Int
    @State private var burst: Burst?

    var body: some View {
        ZStack {
            if let burst {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        burst.draw(in: &context, size: size, at: timeline.date.timeIntervalSince(burst.start))
                    }
                }
                .id(burst.start)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: count) { _, _ in
            let next = Burst()
            burst = next
            DispatchQueue.main.asyncAfter(deadline: .now() + Burst.length) {
                // Unless another has started since.
                if burst?.start == next.start { burst = nil }
            }
        }
    }
}

private struct Burst {
    static let length: TimeInterval = 2.4

    private struct Piece {
        let angle = Double.random(in: 0 ..< 2 * .pi)
        let speed = Double.random(in: 180 ... 620)
        let spin = Double.random(in: -9 ... 9)
        let size = CGSize(width: .random(in: 5 ... 9), height: .random(in: 7 ... 12))
        let isRound = Int.random(in: 0 ..< 3) == 0
        let colour: Color = [.red, .orange, .yellow, .green, .blue, .purple, .pink].randomElement() ?? .blue
    }

    let start = Date()
    private let pieces = (0 ..< 70).map { _ in Piece() }

    func draw(in context: inout GraphicsContext, size: CGSize, at time: TimeInterval) {
        guard time >= 0, time < Self.length else { return }
        // Quick out of the middle, slowed by the air, then falling.
        let reach = (1 - exp(-3 * time)) / 3
        let fall = 130 * time * time
        let opacity = min(1, (Self.length - time) / 0.8)
        for piece in pieces {
            var copy = context
            copy.opacity = opacity
            copy.translateBy(x: size.width / 2 + cos(piece.angle) * piece.speed * reach * 1.6,
                             y: size.height * 0.45 + sin(piece.angle) * piece.speed * reach + fall)
            copy.rotate(by: .radians(piece.spin * time))
            let frame = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2, width: piece.size.width, height: piece.isRound ? piece.size.width : piece.size.height)
            copy.fill(piece.isRound ? Path(ellipseIn: frame) : Path(roundedRect: frame, cornerRadius: 1.5), with: .color(piece.colour))
        }
    }
}
