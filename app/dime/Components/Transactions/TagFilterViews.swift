//
//  TagFilterViews.swift
//  dime
//
//  The log's "by tag" filter, and tags in its search.
//

import CoreData
import SwiftUI

private struct LogTagKey: EnvironmentKey {
    static let defaultValue: NoteTag? = nil
}

extension EnvironmentValues {
    /// The tag a list is filtered to, which its rows then leave out, or nil.
    var logTag: NoteTag? {
        get { self[LogTagKey.self] }
        set { self[LogTagKey.self] = newValue }
    }
}

/// Everything logged with a tag so far.
struct FilteredTagView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    let tag: NoteTag

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "number", title: "No logs with this tag")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
                .environment(\.logTag, tag)
        }
    }

    init(tag: NoteTag) {
        let datePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [NoteTags.predicate(for: tag), datePredicate]))

        self.tag = tag
    }
}

extension NoteTags.Summary {
    /// What the tag comes to, in the main currency.
    func total(currency: String, showCents: Bool) -> String {
        MoneyFormatter.string(spent, currencyCode: currency, showCents: showCents)
    }
}

/// The tag the log is filtered to, with its total, and a menu of the others. Works like the date filter's bar.
struct TagFilterBar: View {
    @Binding var selection: NoteTag?
    let summaries: [NoteTags.Summary]
    let currency: String
    let showCents: Bool

    @State private var showMenu = false
    @State private var menuWidth: CGFloat = 0
    @State private var isScrubbing = false

    private func summary(at offset: Int) -> NoteTags.Summary? {
        guard let current = summaries.firstIndex(where: { $0.tag == selection }),
              summaries.indices.contains(current + offset) else { return nil }
        return summaries[current + offset]
    }

    var body: some View {
        HStack(spacing: 8) {
            menu
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { menuWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { menuWidth = $0 }
                })
                .opacity(isScrubbing ? 0 : 1)
                .allowsHitTesting(!isScrubbing)
                .accessibilityHidden(isScrubbing)
                .animation(.easeInOut(duration: 0.2), value: isScrubbing)

            GlassStepperCapsule(
                reservedWidth: menuWidth + 8,
                previousLabel: "Previous Tag",
                nextLabel: "Next Tag"
            ) { offset in
                summary(at: offset).map { $0.tag.label + "  " + $0.total(currency: currency, showCents: showCents) }
            } onStep: { offset in
                guard let summary = summary(at: offset) else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    selection = summary.tag
                }
            } onScrubbingChange: { scrubbing in
                isScrubbing = scrubbing
            }
        }
    }

    private var menu: some View {
        GlassIconButton(systemName: "number", accessibilityLabel: "Tag") {
            showMenu = true
        }
        .accessibilityValue(Text(verbatim: selection?.name ?? ""))
        .fixedSize()
        .popover(present: $showMenu, attributes: {
            $0.position = .absolute(originAnchor: .topLeft, popoverAnchor: .bottomLeft)
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: -10, left: 0, bottom: 0, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showMenu)
        }) {
            GlassPopoverMenu {
                ForEach(summaries) { summary in
                    GlassPopoverRow(verbatim: summary.tag.label, isSelected: summary.tag == selection) {
                        selection = summary.tag
                        showMenu = false
                    }
                }
            }
        }
    }
}

/// Above search results: a tag that matches, to filter the log to it.
struct TagSearchSuggestion: View {
    let summary: NoteTags.Summary
    let currency: String
    let showCents: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(verbatim: "#")
                    .font(.app(.title3, weight: .semibold))
                    .foregroundColor(Color.NoteTag)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.NoteTag.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: summary.tag.name)
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)
                        .lineLimit(1)
                    Text("\(summary.count) transactions")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(verbatim: summary.total(currency: currency, showCents: showCents))
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .layoutPriority(1)
                Image(systemName: "chevron.forward")
                    .font(.app(.footnote, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: .glassTint)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Tag") + Text(verbatim: ", \(summary.tag.name), ") + Text("\(summary.count) transactions")
            + Text(verbatim: ", " + summary.total(currency: currency, showCents: showCents)))
        .accessibilityAddTraits(.isButton)
    }
}
