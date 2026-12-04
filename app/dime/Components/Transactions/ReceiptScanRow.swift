//
//  ReceiptScanRow.swift
//  dime
//
//  The log's row for a receipt being read, in the style of a transaction whose category Apple Intelligence
//  is picking. It gives way to the receipt's expenses once they're logged.
//

import SwiftUI

struct ReceiptScanRow: View {
    let job: ReceiptScanner.Job

    @ObservedObject private var scanner = ReceiptScanner.shared

    static func title(for phase: ReceiptScanner.Phase) -> String {
        switch phase {
        case .reading:
            return String(localized: "Reading your receipt…")
        case .extracting:
            return String(localized: "Jotting it down…")
        case .failed(.noReceipt):
            return String(localized: "No receipt found")
        case .failed(.couldNotRead):
            return String(localized: "Couldn't read that receipt")
        }
    }

    private var title: String {
        Self.title(for: job.phase)
    }

    var tile: some View {
        var tile = EmojiLogView(emoji: "", colour: Uncategorised.colour, future: false)
        tile.symbol = job.isFailed ? "exclamationmark" : "sparkles"

        return tile
            .overlay {
                if !job.isFailed {
                    AutoCategoryTileRing()
                        .transition(.opacity)
                }
            }
    }

    var body: some View {
        HStack(spacing: 12) {
            tile
                .fixedSize(horizontal: true, vertical: true)

            ZStack(alignment: .leading) {
                // As tall as a transaction's title and subtitle, so the expenses take its place without a jump.
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: " ")
                        .font(.app(.body, weight: .medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

                    Text(verbatim: " ")
                        .font(.app(.subheadline, weight: .medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .hidden()

                Text(title)
                    .font(.app(.body, weight: .medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundColor(job.isFailed ? Color.SubtitleText : Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .id(title)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 6)),
                        removal: .opacity.combined(with: .offset(y: -6))
                    ))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()

            if case let .failed(failure) = job.phase {
                HStack(spacing: 4) {
                    if failure == .couldNotRead {
                        rowButton("arrow.clockwise", label: "Try Again") {
                            scanner.retry(job.id)
                        }
                    }

                    rowButton("xmark", label: "Dismiss") {
                        scanner.dismiss(job.id)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .autoCategoryGlimmer(!job.isFailed)
        .animation(.easeInOut(duration: 0.3), value: job.phase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
            removal: .opacity
        ))
    }

    private func rowButton(_ systemName: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.app(.subheadline, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundColor(Color.SubtitleText)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Circle(), tint: .glassTint, fallback: Color.SecondaryBackground)
        .accessibilityLabel(label)
    }
}
