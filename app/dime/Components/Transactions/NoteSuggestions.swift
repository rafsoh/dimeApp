//
//  NoteSuggestions.swift
//  dime
//
//  Created by Yumi on 2023-10-28.
//

import SwiftUI

/// Past transactions matching the note being typed, in place of the date, category and account tokens.
///
/// Set like those tokens (the same font, icon spacing and vertical padding), so the row is as tall as theirs and its
/// text sits on the same line.
struct NoteSuggestions: View {
    let transactions: [Transaction]
    /// For a transaction with no currency of its own.
    let mainCurrency: String
    let select: (Transaction) -> Void

    /// The entry page's side margin. The row scrolls through it to the edge of the sheet.
    private let margin: CGFloat = 17

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(transactions, id: \.self) { transaction in
                    Button {
                        select(transaction)
                    } label: {
                        NoteSuggestionChip(
                            emoji: transaction.category?.wrappedEmoji,
                            note: transaction.wrappedNote,
                            amount: amount(of: transaction)
                        )
                    }
                    .buttonStyle(NoteSuggestionButtonStyle())
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, margin)
        }
        .unclippedScroll()
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, -margin)
    }

    /// Exactly what tapping fills in, with cents only when there are some.
    private func amount(of transaction: Transaction) -> String {
        let amount = transaction.wrappedAmount
        return MoneyFormatter.string(amount, currencyCode: transaction.currencyCode ?? mainCurrency, showCents: amount.rounded() != amount)
    }
}

private struct NoteSuggestionChip: View {
    let emoji: String?
    let note: String
    let amount: String

    /// A note can be 50 characters, which would fill the row on its own.
    private var shortNote: String {
        let limit = 24
        guard note.count > limit else { return note }
        return note.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    var body: some View {
        HStack(spacing: 5) {
            if let emoji {
                Text(emoji)
            }

            Text(shortNote)
                .foregroundColor(Color.PrimaryText)

            // SubtitleText is too faint on the glass in light mode.
            Text(verbatim: amount)
                .foregroundColor(Color.PrimaryText.opacity(0.6))
                .padding(.leading, 3)
        }
        .font(.app(.body, weight: .semibold))
        .lineLimit(1)
        .padding(.vertical, 11)
        .padding(.horizontal, 16)
        // As tall as the tallest: an emoji's line can be a little taller than the text's.
        .frame(maxHeight: .infinity)
        .contentShape(Capsule())
        .glassBackground(in: Capsule(), tint: Color.glassTint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: note + ", " + amount))
    }
}

/// Glass responds to touch by itself; before iOS 26 the chip dims.
private struct NoteSuggestionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *) {
            configuration.label
        } else {
            configuration.label
                .opacity(configuration.isPressed ? 0.5 : 1)
        }
    }
}

private extension View {
    /// Lets the chips' glass draw past the row's bounds. Before iOS 17 the row still reaches the sheet's edges.
    @ViewBuilder
    func unclippedScroll() -> some View {
        if #available(iOS 17.0, *) {
            scrollClipDisabled()
        } else {
            self
        }
    }
}
