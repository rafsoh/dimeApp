//
//  AutoCategoriseIntroSheet.swift
//  dime
//

import SwiftUI

struct AutoCategoriseIntroSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AutoCategoryQueue.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    private var autoCategorise = false

    @State private var availability = AutoCategorizer.availability

    // Used by the CI screenshot launcher to hold the sample on a specific frame.
    var previewPhase: AutoCategorisePreview.Phase?

    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            content
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Leave the category blank when you log a transaction with a note. Apple Intelligence can pick one of your categories right on your iPhone.")
                    .font(.app(.body))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                AutoCategorisePreview(frozenPhase: previewPhase)

                VStack(spacing: 0) {
                    Toggle(isOn: $autoCategorise) {
                        Text("Auto-Categorise")
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.PrimaryText)
                    }
                    .tint(.green)
                    .frame(minHeight: .settingsRowHeight)
                    .disabled(previewPhase == nil && availability != .available)
                    .settingsSectionRows()

                    if previewPhase == nil, availability != .available {
                        SettingsSectionFooter(availability.settingsExplanation)
                    }
                }
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .tabHeader {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: "Auto-Categorise")
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .sheetBackground()
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            availability = AutoCategorizer.availability
        }
    }
}

/// A sample log row using the same tile, ring and glimmer as a real transaction.
struct AutoCategorisePreview: View {
    enum Phase: String {
        case uncategorised, categorising, categorised
    }

    let frozenPhase: Phase?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()

    var body: some View {
        Group {
            if let frozenPhase {
                row(frozenPhase)
            } else if reduceMotion {
                row(.categorised)
            } else {
                TimelineView(.periodic(from: started, by: 1)) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(started))
                    let second = elapsed.truncatingRemainder(dividingBy: 6)
                    row(second < 1 ? .uncategorised : second < 3 ? .categorising : .categorised)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example: Dime categorises a cappuccino as Coffee.")
    }

    private func row(_ phase: Phase) -> some View {
        let isCategorising = phase == .categorising
        let isCategorised = phase == .categorised

        return HStack(spacing: 12) {
            tile(phase)
                .overlay {
                    if isCategorising {
                        AutoCategoryTileRing()
                            .transition(.opacity)
                    }
                }
                .fixedSize()
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: phase)

            VStack(alignment: .leading, spacing: 2) {
                Text("Cappuccino")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Text(isCategorised ? LocalizedStringKey("Coffee") : LocalizedStringKey("No Category"))
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .id(isCategorised)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: phase)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(MoneyFormatter.string(4.50, currencyCode: Locale.current.currencyCode ?? "USD", showCents: true))
                .font(.app(.title3, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(12)
        .autoCategoryGlimmer(isCategorising, cornerRadius: 16)
        .glassField(in: RoundedRectangle(cornerRadius: 16, style: .continuous), isFocused: false)
    }

    private func tile(_ phase: Phase) -> EmojiLogView {
        if phase == .categorised {
            return EmojiLogView(emoji: "☕️", colour: "#BB805C", future: false)
        }

        var tile = EmojiLogView(emoji: "", colour: Uncategorised.colour, future: false)
        tile.symbol = phase == .categorising ? "sparkles" : Uncategorised.symbol(income: false)
        return tile
    }
}

extension AutoCategoryAvailability {
    var settingsExplanation: LocalizedStringKey {
        switch self {
        case .available:
            return "When you log a transaction with a note but no category, Apple Intelligence picks one of your categories for it, on your iPhone. Notes it can't make sense of stay uncategorised."
        case .turnedOff:
            return "Turn on Apple Intelligence in the Settings app to have it pick a category for transactions you log with a note but no category."
        case .notReady:
            return "Apple Intelligence is still getting ready on this iPhone. Once it is, it can pick a category for transactions you log with a note but no category."
        case .unsupported:
            return "Auto-Categorise requires Apple Intelligence."
        }
    }
}
