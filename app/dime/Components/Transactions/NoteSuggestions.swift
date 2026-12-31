//
//  NoteSuggestions.swift
//  dime
//
//  Created by Yumi on 2023-10-28.
//

import SwiftUI

/// Tags, and past transactions matching the note being typed, in place of the date, category and account tokens.
///
/// Set like those tokens (the same font, icon spacing and vertical padding), so the row is as tall as theirs and its
/// text sits on the same line.
struct NoteSuggestions: View {
    var offer = NoteTags.Offer()
    let transactions: [Transaction]
    /// Nothing has been typed or tagged yet, so the row says what it's for.
    var showsHint = false
    /// Past transactions are suggested too, so the hint can mention them.
    var searchesPast = true
    /// For a transaction with no currency of its own.
    let mainCurrency: String
    let select: (Transaction) -> Void
    /// Puts a tag in the note, or takes it out when it's there.
    var toggle: (NoteTag) -> Void = { _ in }
    /// Types the # that starts a tag.
    var startTag: () -> Void = {}

    /// The entry page's side margin. The row scrolls through it to the edge of the sheet.
    private let margin: CGFloat = 17

    var body: some View {
        if showsHint {
            hint
        } else {
            row
        }
    }

    /// Before there are any tags: a button to make one, centred with what else the note field does.
    private var hint: some View {
        HStack(spacing: 10) {
            addButton(titled: true)

            if searchesPast {
                Text("or search past transactions")
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func addButton(titled: Bool) -> some View {
        Button(action: startTag) {
            NoteTagChip(title: titled ? Text(verbatim: "# ").foregroundColor(Color.NoteTag.opacity(0.6)) + Text("Add a tag") : Text(verbatim: "#"))
        }
        .buttonStyle(NoteSuggestionButtonStyle())
        .accessibilityLabel(Text("Add a tag"))
        .layoutPriority(1)
    }

    private var row: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if offer.showsAdd {
                    addButton(titled: offer.tags.isEmpty)
                }

                ForEach(offer.tags) { tag in
                    let isApplied = offer.applied.contains(tag)

                    Button {
                        toggle(tag)
                    } label: {
                        NoteTagChip(title: NoteTagChip.title(tag, isApplied: isApplied), look: isApplied ? .applied : .plain)
                    }
                    .buttonStyle(NoteSuggestionButtonStyle())
                    .accessibilityLabel(Text("Tag") + Text(verbatim: ", " + tag.name))
                    .accessibilityAddTraits(isApplied ? .isSelected : [])
                }

                if let new = offer.new {
                    Button {
                        toggle(new)
                    } label: {
                        NoteTagChip(
                            title: NoteTagChip.title(new, isApplied: false)
                                + Text(verbatim: "  ")
                                + Text("New tag").font(.app(.footnote, weight: .medium)).foregroundColor(Color.PrimaryText.opacity(0.6)),
                            look: .new
                        )
                    }
                    .buttonStyle(NoteSuggestionButtonStyle())
                    // Just after the # there's no name to add yet.
                    .disabled(new.name.isEmpty)
                    .accessibilityLabel(Text("New tag") + Text(verbatim: ", " + new.name))
                }

                ForEach(transactions, id: \.self) { transaction in
                    Button {
                        select(transaction)
                    } label: {
                        NoteSuggestionChip(
                            emoji: transaction.category?.wrappedEmoji,
                            note: transaction.noteWithoutTags,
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

extension Color {
    /// Every tag's colour, wherever it's shown. One for all of them, so a tag needs no setting up and isn't taken for
    /// a category. Darker in light mode than the system's blue, to read as small text.
    static let NoteTag = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.353, green: 0.678, blue: 1, alpha: 1)
            : UIColor(red: 0, green: 0.376, blue: 0.875, alpha: 1)
    })
}

/// A tag in the suggestions: blue and squarer, where a past transaction is a grey capsule.
private struct NoteTagChip: View {
    enum Look {
        case plain
        /// Already in the note.
        case applied
        /// Not used before.
        case new
    }

    let title: Text
    var look = Look.plain

    /// "#japan" with a lighter #, and a tick when it's in the note.
    static func title(_ tag: NoteTag, isApplied: Bool) -> Text {
        if isApplied {
            return Text(Image(systemName: "checkmark")).font(.app(.footnote, weight: .bold)) + Text(verbatim: " " + tag.label)
        }
        return Text(verbatim: "#").foregroundColor(Color.NoteTag.opacity(0.6)) + Text(verbatim: tag.name)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
    }

    private var tint: Color {
        switch look {
        case .plain: return Color.NoteTag.opacity(0.2)
        case .applied: return Color.blue
        case .new: return .clear
        }
    }

    var body: some View {
        title
            .foregroundColor(look == .applied ? .white : Color.NoteTag)
            .font(.app(.body, weight: .semibold))
            .lineLimit(1)
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
            .contentShape(shape)
            .glassBackground(in: shape, tint: tint, fallback: tint)
            .overlay {
                if look == .new {
                    shape.strokeBorder(Color.NoteTag, lineWidth: 1.5)
                }
            }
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
