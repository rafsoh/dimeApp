//
//  SettingsNewTransactionsView.swift
//  dime
//

import SwiftUI

struct SettingsNewTransactionsView: View {
  @Environment(\.isPresented) private var isPresented

  /// Shows a button beside the amount that brings up + − × ÷ above the number pad.
  @AppStorage("showCalculator", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var showCalculator = false

  @AppStorage(AutoCategoryQueue.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var autoCategorise = false

  @AppStorage(ReceiptScanner.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var scanReceipts = false

  /// Read again on the way back from the Settings app, where Apple Intelligence is turned on.
  @State private var appleIntelligence = AutoCategorizer.availability

  var body: some View {
    VStack(spacing: 0) {
      SettingsSectionHeader("Number Entry")
        .padding(.top, isPresented ? .settingsFirstHeaderSpacing : 0)

      NumberEntryPicker()
        .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        SettingsToggle("Calculator", isOn: $showCalculator)

        Divider()

        SettingsPageLink(.quickAdd) {
          SettingsPlainRow(title: "Quick Add")
        }
      }
      .settingsSectionRows()

      // Only where Apple Intelligence can run, though it may still be off or downloading.
      if appleIntelligence != .unsupported {
        let available = appleIntelligence == .available

        SettingsToggle("Auto-Categorise", isOn: available ? $autoCategorise : .constant(false))
          .disabled(!available)
          .settingsSectionRows()
          .padding(.top, .settingsSectionSpacing)

        switch appleIntelligence {
        case .turnedOff:
          SettingsSectionFooter("Turn on Apple Intelligence in the Settings app to have it pick a category for transactions you log with a note but no category.")
        case .notReady:
          SettingsSectionFooter("Apple Intelligence is still getting ready on this iPhone. Once it is, it can pick a category for transactions you log with a note but no category.")
        default:
          SettingsSectionFooter("When you log a transaction with a note but no category, Apple Intelligence picks one of your categories for it, on your iPhone. Notes it can't make sense of stay uncategorised.")
        }

        SettingsToggle("Scan Receipts", isOn: available ? $scanReceipts : .constant(false))
          .disabled(!available)
          .settingsSectionRows()
          .padding(.top, .settingsSectionSpacing)

        switch appleIntelligence {
        case .turnedOff:
          SettingsSectionFooter("Turn on Apple Intelligence in the Settings app to log expenses from photos of receipts.")
        case .notReady:
          SettingsSectionFooter("Apple Intelligence is still getting ready on this iPhone. Once it is, you can log expenses from photos of receipts.")
        default:
          SettingsSectionFooter("Touch and hold the + button to scan a receipt. Apple Intelligence reads it on your iPhone and logs the expense for you.")
        }
      }
    }
    .modifier(SettingsSubviewModifier(title: "New Transactions"))
    .onReceive(NotificationCenter.default.publisher(for: AutoCategorizer.availabilityDidChange)) { _ in
      withAnimation {
        appleIntelligence = AutoCategorizer.availability
      }
    }
  }
}

// MARK: - Number entry

/// The two ways of typing an amount.
enum NumberEntryType: Int, CaseIterable {
  /// Digits shift in from the right, so the decimal is always there.
  case automaticDecimal = 1
  /// Whole numbers, until the decimal key is pressed.
  case manualDecimal = 2

  var title: LocalizedStringKey {
    switch self {
    case .automaticDecimal: return "Automatic Decimal"
    case .manualDecimal: return "Manual Decimal"
    }
  }

  /// The keys pressed to enter 12.50, with nil for the decimal key.
  var exampleKeys: [Int?] {
    switch self {
    case .automaticDecimal: return [1, 2, 5, 0]
    case .manualDecimal: return [1, 2, nil, 5, 0]
    }
  }

  /// The amount as the number pad shows it once the first `count` example keys are pressed.
  func exampleAmount(afterKeys count: Int) -> String {
    var price = 0.0
    var isEditingDecimal = false
    var assigned = 0

    for key in exampleKeys.prefix(count) {
      guard let digit = key else {
        isEditingDecimal = true
        continue
      }

      if self == .automaticDecimal {
        price = AmountEntry.shiftingIn(digit, to: price, fractionDigits: 2)
      } else if !isEditingDecimal {
        price = AmountEntry.appendingWhole(digit, to: price)
      } else if let next = AmountEntry.appendingDecimal(digit, to: price, assigned: assigned, fractionDigits: 2) {
        price = next
        assigned += 1
      }
    }

    return AmountEntry.display(price, entryType: rawValue, isEditingDecimal: isEditingDecimal, assigned: assigned, fractionDigits: 2)
  }
}

/// Both ways of typing the same amount, side by side: each types itself out, key by key, so the difference shows.
struct NumberEntryPicker: View {
  // As the number pad reads it.
  @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var numberEntryType: Int = 1

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      ForEach(NumberEntryType.allCases, id: \.self) { type in
        NumberEntryCard(type: type, isSelected: numberEntryType == type.rawValue) {
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
          withAnimation(.easeOut(duration: 0.15)) {
            numberEntryType = type.rawValue
          }
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct NumberEntryCard: View {
  let type: NumberEntryType
  let isSelected: Bool
  let select: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// How many of the example's keys have been pressed.
  @State private var pressed = 0
  @State private var hasPlayed = false

  private var separator: String {
    Locale.current.decimalSeparator ?? "."
  }

  var body: some View {
    Button(action: select) {
      VStack(spacing: 14) {
        Text(verbatim: type.exampleAmount(afterKeys: pressed).replacingOccurrences(of: ".", with: separator))
          .font(.app(.largeTitle, weight: .regular))
          .monospacedDigit()
          .foregroundColor(Color.PrimaryText)
          .lineLimit(1)

        keys

        Spacer(minLength: 0)

        VStack(spacing: 8) {
          Text(type.title)
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(Color.PrimaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.app(.title3))
            .foregroundColor(isSelected ? Color.PrimaryText : .DarkIcon.opacity(0.3))
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .settingsSectionBackground()
      .overlay {
        RoundedRectangle(cornerRadius: .settingsSectionRadius, style: .continuous)
          .strokeBorder(Color.PrimaryText, lineWidth: 2)
          .opacity(isSelected ? 1 : 0)
      }
      .contentShape(RoundedRectangle(cornerRadius: .settingsSectionRadius, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(type.title))
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction { select() }
    // When the page opens, and again when it's picked.
    .task(id: isSelected) {
      guard isSelected || !hasPlayed else { return }
      hasPlayed = true
      await play()
    }
  }

  private var keys: some View {
    HStack(spacing: 4) {
      ForEach(type.exampleKeys.indices, id: \.self) { index in
        let isPressed = index < pressed
        let key = type.exampleKeys[index]

        Text(verbatim: key.map(String.init) ?? separator)
          .font(.app(.footnote, weight: .semibold))
          .foregroundColor(key == nil && isPressed ? Color.LightIcon : Color.PrimaryText)
          .frame(maxWidth: 28)
          .frame(height: 28)
          .background(
            key == nil && isPressed ? Color.DarkBackground : Color.PrimaryText.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          .opacity(isPressed ? 1 : 0.35)
      }
    }
    // Numbers read left to right in every language.
    .environment(\.layoutDirection, .leftToRight)
  }

  @MainActor
  private func play() async {
    let count = type.exampleKeys.count
    guard !reduceMotion else {
      pressed = count
      return
    }

    pressed = 0
    try? await Task.sleep(nanoseconds: 500_000_000)

    for key in 1 ... count {
      guard !Task.isCancelled else { break }
      withAnimation(.easeOut(duration: 0.12)) {
        pressed = key
      }
      try? await Task.sleep(nanoseconds: 350_000_000)
    }

    pressed = count
  }
}
