//
//  SettingsApplePayView.swift
//  dime
//
//  Shows how to log Apple Pay payments automatically: a Wallet "Transaction" automation in the Shortcuts app
//  that runs Log Apple Pay Transaction. Each step plays a small mock of the screen it describes.
//

import SwiftUI

@available(iOS 17.0, *)
struct SettingsApplePayView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollViewReader { proxy in
            content
            #if DEBUG
                // `-applePayStep <1-6>` scrolls to that step (6 is Good to Know), for screenshots.
                .onAppear {
                    let arguments = ProcessInfo.processInfo.arguments
                    if let index = arguments.firstIndex(of: "-applePayStep"), index + 1 < arguments.count, let step = Int(arguments[index + 1]) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            proxy.scrollTo(step, anchor: .top)
                        }
                    }
                }
            #endif
        }
        .modifier(SettingsSubviewModifier(title: "Apple Pay"))
    }

    private var content: some View {
        VStack(spacing: 0) {
            ApplePayHero()
                .padding(.bottom, .settingsHeaderSpacing)

            SettingsSectionHeader("Set It Up")

            VStack(spacing: 12) {
                ApplePayStep(number: 1, title: "Open the Automation tab", text: "In the Shortcuts app, go to Automation and tap +.") {
                    AutomationTabMock()
                }

                ApplePayStep(number: 2, title: "Choose Transaction", text: "Pick the cards to watch, choose Run Immediately, then tap Next.") {
                    TransactionTriggerMock()
                }

                ApplePayStep(number: 3, title: "Add Dime's action", text: "Tap New Blank Automation, search for Dime, and add Log Apple Pay Transaction.") {
                    AddActionMock()
                }

                ApplePayStep(number: 4, title: "Connect the details", text: "Tap Amount and choose Shortcut Input, then tap it again and pick Amount. Do the same for Merchant and Card.") {
                    ConnectDetailsMock()
                }

                ApplePayStep(number: 5, title: "Pay as usual", text: "From now on, each Apple Pay payment lands in Dime a moment later, with the merchant as its note.") {
                    LoggedMock()
                }
            }

            Button {
                if let url = URL(string: "shortcuts://") {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Open Shortcuts")
                    Image(systemName: "arrow.up.forward")
                        .font(.app(.subheadline, weight: .bold))
                }
                .font(.app(.body, weight: .semibold))
                .foregroundColor(Color.LightIcon)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.DarkBackground, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 20)

            SettingsSectionHeader("Good to Know")
                .padding(.top, .settingsHeaderSpacing)
                .id(6)

            VStack(spacing: 0) {
                ApplePayTip(symbol: "sparkles", colour: 130, title: "Categories by merchant", text: "Leave Category empty, and a merchant you've logged before goes under the category it had last time. A new one stays uncategorised, unless Auto-Categorise is on.")
                Divider()
                ApplePayTip(symbol: "globe", colour: 103, title: "Paying abroad", text: "The amount is logged in the currency you paid in, when Wallet names it, such as € or £.")
                Divider()
                ApplePayTip(symbol: "creditcard.fill", colour: 105, title: "Cards and accounts", text: "Name an account after a card, such as Apple Card, and that card's payments go there. Otherwise they go to your main account.")
                Divider()
                ApplePayTip(symbol: "arrow.uturn.backward", colour: 106, title: "Refunds", text: "A negative amount is money back, so it's logged as income.")
            }
            .settingsSectionRows()

            SettingsSectionFooter("Needs iOS 17 or later. The automation runs for Apple Pay payments made with this iPhone; payments made with Apple Watch or online may not run it.")
                .padding(.bottom, 20)
        }
    }
}

// MARK: - Page parts

/// A numbered step: its mock on top, its instructions below.
@available(iOS 17.0, *)
private struct ApplePayStep<Mock: View>: View {
    let number: Int
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @ViewBuilder let mock: () -> Mock

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            mock()
                .frame(height: MockMetrics.height)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 12) {
                Text(verbatim: "\(number)")
                    .font(.app(.subheadline, weight: .bold))
                    .foregroundColor(Color.LightIcon)
                    .frame(width: 26, height: 26)
                    .background(Color.DarkBackground, in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)

                    Text(text)
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsSectionBackground()
        .id(number)
    }
}

@available(iOS 17.0, *)
private struct ApplePayTip: View {
    let symbol: String
    let colour: Int
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(Color("\(colour)"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Text(text)
                    .font(.app(.footnote, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Animation

/// Steps through phases, holding each for its time in seconds, over and over. With Reduce Motion it shows the
/// last phase, which is the finished screen.
@available(iOS 17.0, *)
private struct MockLoop<Content: View>: View {
    let durations: [Double]
    @ViewBuilder let content: (Int) -> Content

    // Not private: a private stored property would make the memberwise init private too.
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var phase = 0

    var body: some View {
        content(reduceMotion ? durations.count - 1 : phase)
            .task(id: reduceMotion) {
                guard !reduceMotion else {
                    return
                }

                while !Task.isCancelled {
                    for index in durations.indices {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                            phase = index
                        }

                        try? await Task.sleep(nanoseconds: UInt64(durations[index] * 1_000_000_000))

                        if Task.isCancelled {
                            return
                        }
                    }
                }
            }
    }
}

/// Where a finger touches the mock.
@available(iOS 17.0, *)
private struct TouchDot: View {
    var body: some View {
        Circle()
            .fill(Color.white.opacity(0.85))
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .transition(.scale(scale: 1.8).combined(with: .opacity))
            .allowsHitTesting(false)
    }
}

@available(iOS 17.0, *)
private extension View {
    /// A finger on this view while `touching`.
    func touched(_ touching: Bool) -> some View {
        overlay {
            if touching {
                TouchDot()
            }
        }
    }
}

// MARK: - Mock pieces

private enum MockMetrics {
    static let height: CGFloat = 200
}

/// A cut-out of an iPhone screen in the system's colours, as the Shortcuts app draws them.
@available(iOS 17.0, *)
private struct MockScreen<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(uiColor: .systemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .environment(\.dynamicTypeSize, .large)
    }
}

/// Dime's icon as the user has it.
@available(iOS 17.0, *)
private struct DimeIcon: View {
    var size: CGFloat = 22

    @AppStorage("activeIcon", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var activeIcon: String = "AppIcon"

    var body: some View {
        Image(activeIcon == "AppIcon" ? "AppIcon4_EG" : "\(activeIcon)_EG")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// A sample coffee, in the user's own currency.
@available(iOS 17.0, *)
private struct SampleAmount {
    static func text(_ currency: String, negative: Bool = true) -> String {
        let amount = CurrencyDigits.fractionDigits(for: currency) == 0 ? 600 : 5.4
        return (negative ? "−" : "") + MoneyFormatter.string(amount, currencyCode: currency)
    }
}

/// A grouped-list row as Shortcuts draws it.
@available(iOS 17.0, *)
private struct MockRow: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    var highlighted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.primary)

            Spacer(minLength: 0)

            Image(systemName: "chevron.forward")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.6))
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(highlighted ? Color(uiColor: .systemGray4) : Color(uiColor: .secondarySystemGroupedBackground))
    }
}

// MARK: - Hero

/// A payment at a card reader, then Dime's banner with the logged expense.
@available(iOS 17.0, *)
private struct ApplePayHero: View {
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    private var currency: String = Locale.current.currencyCode ?? "USD"

    var body: some View {
        VStack(spacing: 18) {
            MockLoop(durations: [1.8, 1.1, 3.0, 0.7]) { phase in
                HStack(alignment: .bottom, spacing: -6) {
                    phone(phase)
                        .rotationEffect(.degrees(phase == 0 || phase == 1 ? -6 : 0), anchor: .bottom)
                        .offset(x: phase == 0 || phase == 1 ? 8 : 0)
                        .zIndex(1)

                    reader(phase)
                }
                .frame(height: 230)
                .frame(maxWidth: .infinity)
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Log Apple Pay automatically")
                    .font(.app(.title3, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .multilineTextAlignment(.center)

                Text("Set up a Shortcuts automation once. Then every time you pay with Apple Pay, Dime logs the expense for you.")
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .settingsSectionBackground()
    }

    /// The top of an iPhone: Wallet's card, then Done, then Dime's banner.
    private func phone(_ phase: Int) -> some View {
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                .fill(Color(uiColor: .systemBackground))
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                        .strokeBorder(Color.PrimaryText.opacity(0.14), lineWidth: 5)
                )

            Capsule()
                .fill(Color.black)
                .frame(width: 46, height: 14)
                .padding(.top, 12)

            VStack(spacing: 14) {
                card
                    .scaleEffect(phase == 2 ? 0.92 : 1)

                ZStack {
                    if phase == 0 {
                        Label("Hold Near Reader", systemImage: "wave.3.right")
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                            .foregroundColor(.secondary)
                            .transition(.opacity)
                    } else {
                        Label("Done", systemImage: "checkmark.circle.fill")
                            .foregroundColor(Color(uiColor: .systemBlue))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .frame(height: 18)
            }
            .padding(.top, 44)

            if phase == 2 {
                banner
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(width: 170, height: 230)
        .clipped()
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "3A3F58"), Color(hex: "12141C")], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 134, height: 84)
            .overlay(alignment: .topLeading) {
                Image(systemName: "wave.3.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(10)
            }
            .overlay(alignment: .bottomLeading) {
                Text("•••• 4242")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(10)
            }
            .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }

    private var banner: some View {
        HStack(spacing: 8) {
            DimeIcon(size: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Corner Café")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text(verbatim: SampleAmount.text(currency) + " · ☕")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }

    /// The shop's card reader, showing the amount, then a tick.
    private func reader(_ phase: Int) -> some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(hex: "1C1E26"))
                .frame(width: 70, height: 46)
                .overlay {
                    ZStack {
                        if phase == 0 {
                            Text(SampleAmount.text(currency, negative: false))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .minimumScaleFactor(0.6)
                                .padding(.horizontal, 4)
                                .transition(.opacity)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(Color(hex: "34C759"))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }

            Image(systemName: "wave.3.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
        }
        .padding(10)
        .frame(width: 92, height: 140, alignment: .top)
        .background(Color.SubtitleText.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Step 1

/// Shortcuts' tabs: Automation is picked, then +.
@available(iOS 17.0, *)
private struct AutomationTabMock: View {
    var body: some View {
        MockLoop(durations: [1.0, 1.2, 1.4, 1.4]) { phase in
            MockScreen {
                VStack(spacing: 0) {
                    HStack {
                        Text(phase >= 2 ? LocalizedStringKey("Automation") : LocalizedStringKey("Shortcuts"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.primary)
                            .contentTransition(.opacity)

                        Spacer()

                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color(uiColor: .systemBlue))
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                            .opacity(phase >= 2 ? 1 : 0)
                            .touched(phase == 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 14)

                    Group {
                        if phase >= 3 {
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(Color(uiColor: .systemBlue))
                                Text("New Automation")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.primary)
                            }
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(0 ..< 4, id: \.self) { index in
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill([Color(uiColor: .systemOrange), Color(uiColor: .systemTeal), Color(uiColor: .systemPink), Color(uiColor: .systemIndigo)][index].opacity(phase >= 2 ? 0 : 0.8))
                                        .frame(height: 34)
                                }
                            }
                            .padding(.horizontal, 14)
                            .transition(.opacity)
                        }
                    }
                    .frame(maxHeight: .infinity)

                    tabBar(phase)
                }
            }
        }
    }

    private func tabBar(_ phase: Int) -> some View {
        HStack(spacing: 0) {
            tab("square.stack.fill", "Shortcuts", selected: phase < 2)
            tab("checkmark.circle.fill", "Automation", selected: phase >= 2)
                .touched(phase == 1)
            tab("square.grid.2x2.fill", "Gallery", selected: false)
        }
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    private func tab(_ symbol: String, _ title: LocalizedStringKey, selected: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundColor(selected ? Color(uiColor: .systemBlue) : .secondary)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Step 2

/// The Transaction trigger is picked, its cards shown, and Run Immediately chosen.
@available(iOS 17.0, *)
private struct TransactionTriggerMock: View {
    var body: some View {
        MockLoop(durations: [1.0, 1.0, 1.0, 1.2, 1.0, 1.4]) { phase in
            MockScreen {
                ZStack {
                    if phase < 2 {
                        triggers(phase)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    } else {
                        options(phase)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func triggers(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                MockRow(symbol: "clock.fill", tint: Color(uiColor: .systemBlue), title: "Time of Day")
                Divider().padding(.leading, 46)
                MockRow(symbol: "alarm.fill", tint: Color(uiColor: .systemOrange), title: "Alarm")
                Divider().padding(.leading, 46)
                MockRow(symbol: "wallet.pass.fill", tint: Color(uiColor: .systemGreen), title: "Transaction", highlighted: phase == 1)
                    .touched(phase == 1)
                Divider().padding(.leading, 46)
                MockRow(symbol: "wifi", tint: Color(uiColor: .systemIndigo), title: LocalizedStringKey("Wi-Fi"))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(12)
    }

    private func options(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "3A3F58"), Color(hex: "12141C")], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 20)

                Text("When I tap any of my cards")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(spacing: 0) {
                choice("Run After Confirmation", selected: phase < 4)
                Divider().padding(.leading, 12)
                choice("Run Immediately", selected: phase >= 4)
                    .touched(phase == 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Spacer()
                Text("Next")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Color(uiColor: .systemBlue))
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    .touched(phase == 5)
            }
        }
        .padding(12)
    }

    private func choice(_ title: LocalizedStringKey, selected: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)

            Spacer(minLength: 0)

            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(uiColor: .systemBlue))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }
}

// MARK: - Step 3

/// Searching actions for Dime and adding Log Apple Pay Transaction.
@available(iOS 17.0, *)
private struct AddActionMock: View {
    private let typing = Array("Dime")

    var body: some View {
        MockLoop(durations: [1.1, 0.3, 0.3, 0.3, 0.7, 1.1, 1.6]) { phase in
            MockScreen {
                VStack(alignment: .leading, spacing: 10) {
                    if phase == 0 {
                        Text("New Blank Automation")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color(uiColor: .systemBlue))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .touched(true)
                            .padding(.top, 50)
                            .transition(.opacity)
                    } else {
                        search(String(typing.prefix(min(phase, typing.count))))
                            .transition(.move(edge: .bottom).combined(with: .opacity))

                        if phase >= 5 {
                            results(phase)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private func search(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)

            Text(verbatim: text)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.primary)

            Rectangle()
                .fill(Color(uiColor: .systemBlue))
                .frame(width: 2, height: 16)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func results(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                DimeIcon(size: 18)
                Text("Dime")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            VStack(spacing: 0) {
                action("New Transaction", highlighted: false)
                Divider().padding(.leading, 40)
                action("Log Apple Pay Transaction", highlighted: phase == 6)
                    .touched(phase == 6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func action(_ title: LocalizedStringKey, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            DimeIcon(size: 22)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(highlighted ? Color(uiColor: .systemGray4) : Color(uiColor: .secondarySystemGroupedBackground))
    }
}

// MARK: - Step 4

/// The action's fields filled in from the Wallet transaction: Amount, Merchant and Card or Pass.
@available(iOS 17.0, *)
private struct ConnectDetailsMock: View {
    var body: some View {
        MockLoop(durations: [0.9, 1.0, 1.2, 1.0, 0.9, 0.9, 1.8]) { phase in
            MockScreen {
                actionCard(phase)
                    .overlay(alignment: .topTrailing) {
                        if phase == 2 || phase == 3 {
                            menu(picking: phase == 3)
                                .offset(y: 62)
                                .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
                        }
                    }
                    .padding(12)
            }
        }
    }

    private func actionCard(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                DimeIcon(size: 20)
                Text("Log Apple Pay Transaction")
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.bottom, 2)

            field("Amount", value: phase >= 4 ? LocalizedStringKey("Amount") : (phase >= 2 ? LocalizedStringKey("Shortcut Input") : nil), touching: phase == 1)
            Divider()
            field("Merchant", value: phase >= 5 ? LocalizedStringKey("Merchant") : nil, touching: false)
            Divider()
            field("Card", value: phase >= 6 ? LocalizedStringKey("Card or Pass") : nil, touching: false)
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field(_ name: LocalizedStringKey, value: LocalizedStringKey?, touching: Bool) -> some View {
        HStack {
            Text(name)
                .foregroundColor(.primary)
            Spacer(minLength: 8)
            slot(placeholder: name, value: value)
                .touched(touching)
        }
        .frame(height: 24)
    }

    /// An empty field shows its name in grey; a connected one, the Wallet value in a blue pill.
    @ViewBuilder
    private func slot(placeholder: LocalizedStringKey, value: LocalizedStringKey?) -> some View {
        if let value {
            HStack(spacing: 3) {
                Image(systemName: "wallet.pass.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(value)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Color(uiColor: .systemBlue))
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(Color(uiColor: .systemBlue).opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else {
            Text(placeholder)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    /// The Shortcut Input's properties, as Shortcuts lists them.
    private func menu(picking: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Shortcut Input")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

            menuItem("Amount", highlighted: picking)
                .touched(picking)
            menuItem("Merchant", highlighted: false)
            menuItem("Card or Pass", highlighted: false)
        }
        .frame(width: 170, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }

    private func menuItem(_ title: LocalizedStringKey, highlighted: Bool) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(highlighted ? Color(uiColor: .systemGray4) : .clear)
    }
}

// MARK: - Step 5

/// Dime's log with the payment arriving at the top.
@available(iOS 17.0, *)
private struct LoggedMock: View {
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    private var currency: String = Locale.current.currencyCode ?? "USD"

    var body: some View {
        MockLoop(durations: [1.2, 2.6, 0.6]) { phase in
            VStack(alignment: .leading, spacing: 4) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month())
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .textCase(.uppercase)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)

                if phase == 1 {
                    row(emoji: "☕", colour: "#D4A373", title: "Corner Café", detail: "Apple Pay", amount: SampleAmount.text(currency), fresh: true)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }

                row(emoji: "🥗", colour: "#8AB17D", title: "Lunch", detail: LocalizedStringKey(earlier(hours: 3.5)), amount: "−" + MoneyFormatter.string(CurrencyDigits.fractionDigits(for: currency) == 0 ? 1400 : 14, currencyCode: currency), fresh: false)
                row(emoji: "🛒", colour: "#6C8EBF", title: "Groceries", detail: LocalizedStringKey(earlier(hours: 0)), amount: "−" + MoneyFormatter.string(CurrencyDigits.fractionDigits(for: currency) == 0 ? 2400 : 23.6, currencyCode: currency), fresh: false)

                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.PrimaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    /// A time earlier today, as the user's clock writes it.
    private func earlier(hours: Double) -> String {
        Calendar.current.startOfDay(for: .now).addingTimeInterval(hours * 3600 + 8 * 3600 + 45 * 60)
            .formatted(date: .omitted, time: .shortened)
    }

    private func row(emoji: String, colour: String, title: LocalizedStringKey, detail: LocalizedStringKey, amount: String, fresh: Bool) -> some View {
        HStack(spacing: 10) {
            EmojiLogView(emoji: emoji, colour: colour, future: false)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                Text(detail)
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
            }

            Spacer(minLength: 0)

            Text(verbatim: amount)
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.PrimaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .systemBlue).opacity(fresh ? 0.1 : 0))
        )
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}
