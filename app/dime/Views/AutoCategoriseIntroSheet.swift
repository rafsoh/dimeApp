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

    var screenshot: AutoCategorisePreview.Screenshot?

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
            VStack(spacing: 24) {
                Text("Leave the category blank when you log a transaction with a note. Apple Intelligence can pick one of your categories right on your iPhone.")
                    .font(.app(.body))
                    .foregroundColor(Color.PrimaryText.opacity(0.72))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                AutoCategorisePreview(frozenPhase: screenshot?.phase)

                VStack(spacing: 0) {
                    Toggle(isOn: $autoCategorise) {
                        Text("Auto-Categorise")
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.PrimaryText)
                    }
                    .tint(.green)
                    .frame(minHeight: .settingsRowHeight)
                    .disabled(screenshot == nil && availability != .available)
                    .settingsSectionRows()

                    if screenshot == nil, availability != .available {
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
            HStack(spacing: 8) {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    CategoryEditorTitle(title: "Auto-Categorise")
                        .multilineTextAlignment(.center)

                    Text("New")
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.IncomeGreen.opacity(0.22), in: Capsule())
                        .fixedSize()
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                Color.clear
                    .frame(width: 44, height: 1)
                    .accessibilityHidden(true)
                    .hiddenInSideBar()
            }
            .frame(minHeight: 44)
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

    /// CI can hold one frame or capture the normal loop on a simulator.
    struct Screenshot {
        let phase: Phase?

        init?(argument: String) {
            if argument == "loop" {
                phase = nil
            } else if let frame = Phase(rawValue: argument) {
                phase = frame
            } else {
                return nil
            }
        }
    }

    private struct Example {
        let note: LocalizedStringKey
        let category: LocalizedStringKey
        let emoji: String
        let colour: String
        let amount: Double

        static let samples = [
            Example(note: "Cappuccino", category: "Coffee", emoji: "☕️", colour: "#BB805C", amount: 4.50),
            Example(note: "Train Ticket", category: "Transport", emoji: "🚆", colour: "#6191E8", amount: 12.40)
        ]
    }

    let frozenPhase: Phase?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()

    private static let cycleDuration: TimeInterval = 6

    var body: some View {
        Group {
            if let frozenPhase {
                preview(exampleIndex: 0, phase: frozenPhase)
            } else if reduceMotion {
                preview(exampleIndex: 0, phase: .categorised)
            } else {
                TimelineView(.periodic(from: started, by: 0.25)) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(started))
                    let cycle = elapsed.truncatingRemainder(dividingBy: Self.cycleDuration * Double(Example.samples.count))
                    let exampleIndex = Int(cycle / Self.cycleDuration)
                    let second = cycle.truncatingRemainder(dividingBy: Self.cycleDuration)
                    let phase: Phase = second < 1.5 ? .uncategorised : second < 3.25 ? .categorising : .categorised
                    preview(exampleIndex: exampleIndex, phase: phase)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dime can categorise a cappuccino as Coffee or a train ticket as Transport.")
    }

    private func preview(exampleIndex: Int, phase: Phase) -> some View {
        let example = Example.samples[exampleIndex]
        let isCategorising = phase == .categorising
        let isCategorised = phase == .categorised
        let transition = reduceMotion ? nil : Animation.easeInOut(duration: 0.3)

        return HStack(spacing: 12) {
            tile(example, phase: phase)
                .id(phase)
                .transition(.opacity)
                .overlay {
                    if isCategorising {
                        AutoCategoryTileRing()
                            .transition(.opacity)
                    }
                }
                .fixedSize()

            VStack(alignment: .leading, spacing: 2) {
                Text(example.note)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Text(isCategorised ? example.category : LocalizedStringKey("No Category"))
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.PrimaryText.opacity(0.72))
                    .id(isCategorised)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(MoneyFormatter.string(example.amount, currencyCode: Locale.current.currencyCode ?? "USD", showCents: true))
                .font(.app(.title3, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .id(exampleIndex)
        .transition(.opacity)
        .animation(transition, value: phase)
        .animation(transition, value: exampleIndex)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(12)
        .autoCategoryGlimmer(isCategorising, cornerRadius: 16)
        .glassField(in: RoundedRectangle(cornerRadius: 16, style: .continuous), isFocused: false)
    }

    private func tile(_ example: Example, phase: Phase) -> EmojiLogView {
        if phase == .categorised {
            return EmojiLogView(emoji: example.emoji, colour: example.colour, future: false)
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
