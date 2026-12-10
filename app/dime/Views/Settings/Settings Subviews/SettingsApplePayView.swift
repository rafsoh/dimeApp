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
                if let link = ApplePayShortcut.link {
                    ApplePayStep(number: 1, title: "Add Dime's shortcut", text: "It has the payment's details connected already, so there's nothing to wire up.") {
                        AddShortcutMock(link: link)
                    }

                    ApplePayStep(number: 2, title: "Start a Transaction automation", text: "In Shortcuts, open Automation, tap +, then choose Transaction.") {
                        StartAutomationMock()
                    }

                    ApplePayStep(number: 3, title: "Run it without asking", text: "Keep any of your cards, or pick some. Choose Run Immediately, then tap Next.") {
                        RunImmediatelyMock()
                    }

                    ApplePayStep(number: 4, title: "Pick Dime's shortcut", text: "Under My Shortcuts, choose Log Apple Pay in Dime.") {
                        PickShortcutMock()
                    }
                } else {
                    ApplePayStep(number: 1, title: "Start a Transaction automation", text: "In Shortcuts, open Automation, tap +, then choose Transaction.") {
                        StartAutomationMock()
                    }

                    ApplePayStep(number: 2, title: "Run it without asking", text: "Keep any of your cards, or pick some. Choose Run Immediately, then tap Next.") {
                        RunImmediatelyMock()
                    }

                    ApplePayStep(number: 3, title: "Add Dime's action", text: "Tap New Blank Automation, search for Dime, and add Log Apple Pay Transaction.") {
                        AddActionMock()
                    }

                    ApplePayStep(number: 4, title: "Connect the details", text: "Tap Amount and choose Shortcut Input, then tap it again and pick Amount. Do the same for Merchant and Card.") {
                        ConnectDetailsMock()
                    }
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
    static let height: CGFloat = 220
}

/// Dime's ready-made shortcut for the automation: Log Apple Pay Transaction with the Shortcut Input's Amount,
/// Merchant and Card or Pass connected. Until its iCloud link is set, the guide shows how to add the action by hand.
enum ApplePayShortcut {
    /// The shortcut's name, as shared. Not translated: it's the name the shortcut keeps once added.
    static let name = "Log Apple Pay in Dime"

    /// The shortcut's iCloud link, https://www.icloud.com/shortcuts/…
    static let link: URL? = nil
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


// MARK: - Shortcuts chrome

/// Pieces of the Shortcuts app as iOS 26 draws it: Liquid Glass buttons and tab bar floating over inset lists with
/// large corners. Older systems get the same shapes, filled.
@available(iOS 17.0, *)
private extension View {
    func mockGlass<S: Shape>(in shape: S) -> some View {
        glassBackground(in: shape, interactive: false, fallback: Color(uiColor: .secondarySystemGroupedBackground))
    }
}

/// A round toolbar button, such as + or Back.
@available(iOS 17.0, *)
private struct MockGlassCircle: View {
    let symbol: String
    var tint: Color = .primary

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(tint)
            .frame(width: 32, height: 32)
            .mockGlass(in: Circle())
    }
}

/// An inset grouped section, as Shortcuts' lists draw them.
@available(iOS 17.0, *)
private struct MockSection<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A row's divider, inset past its icon.
@available(iOS 17.0, *)
private struct MockDivider: View {
    var inset: CGFloat = 46

    var body: some View {
        Divider().padding(.leading, inset)
    }
}

/// Lays its views out like words in a sentence, wrapping onto a new line when one doesn't fit.
@available(iOS 17.0, *)
private struct MockFlow: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + lineSpacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Step: start a Transaction automation

/// Shortcuts opens on its library; Automation is picked, then +, then Transaction in the New Automation sheet.
@available(iOS 17.0, *)
private struct StartAutomationMock: View {
    var body: some View {
        MockLoop(durations: [1.0, 0.8, 0.9, 0.7, 1.0, 1.5]) { phase in
            MockScreen {
                ZStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(phase >= 2 ? LocalizedStringKey("Automation") : LocalizedStringKey("Shortcuts"))
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(.primary)
                                .contentTransition(.opacity)

                            Spacer()

                            MockGlassCircle(symbol: "plus")
                                .opacity(phase >= 2 ? 1 : 0)
                                .touched(phase == 3)
                        }

                        if phase >= 2 {
                            MockSection {
                                existingAutomation(symbol: "alarm.fill", tint: Color(uiColor: .systemOrange), title: "Alarm")
                                MockDivider()
                                existingAutomation(symbol: "clock.fill", tint: Color(uiColor: .systemBlue), title: "Time of Day")
                            }
                            .transition(.opacity)
                        } else {
                            library
                                .transition(.opacity)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)

                    tabBar(phase)
                        .padding(.bottom, 10)

                    if phase >= 4 {
                        Color.black.opacity(0.18)
                            .transition(.opacity)

                        triggerSheet(phase)
                            .transition(.move(edge: .bottom))
                    }
                }
            }
        }
    }

    /// The Shortcuts tab: a grid of coloured shortcut tiles.
    private var library: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(0 ..< 4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill([Color(uiColor: .systemOrange), Color(uiColor: .systemTeal), Color(uiColor: .systemPink), Color(uiColor: .systemIndigo)][index].gradient)
                    .frame(height: 40)
            }
        }
    }

    private func existingAutomation(symbol: String, tint: Color, title: LocalizedStringKey) -> some View {
        MockRow(symbol: symbol, tint: tint, title: title)
    }

    /// The floating Liquid Glass tab bar, with Search on its own.
    private func tabBar(_ phase: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                tab("square.stack.fill", "Shortcuts", selected: phase < 2)
                tab("checkmark.circle.fill", "Automation", selected: phase >= 2)
                    .touched(phase == 1)
                tab("square.grid.2x2.fill", "Gallery", selected: false)
            }
            .padding(3)
            .mockGlass(in: Capsule())

            MockGlassCircle(symbol: "magnifyingglass", tint: .secondary)
                .scaleEffect(1.15)
        }
    }

    private func tab(_ symbol: String, _ title: LocalizedStringKey, selected: Bool) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
            Text(title)
                .font(.system(size: 8, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundColor(selected ? Color(uiColor: .systemBlue) : .primary)
        .frame(width: 58, height: 34)
        .background(Color.primary.opacity(selected ? 0.08 : 0), in: Capsule())
    }

    /// The New Automation sheet, listing the triggers.
    private func triggerSheet(_ phase: Int) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.secondary.opacity(0.4))
                .frame(width: 32, height: 4)
                .padding(.top, 6)

            Text("New Automation")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)

            MockSection {
                MockRow(symbol: "clock.fill", tint: Color(uiColor: .systemBlue), title: "Time of Day")
                MockDivider()
                MockRow(symbol: "wallet.pass.fill", tint: Color.black, title: "Transaction", highlighted: phase == 5)
                    .touched(phase == 5)
            }
            .padding(.horizontal, 10)
        }
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground), in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
    }
}

// MARK: - Step: run it without asking

/// The Transaction trigger's options: Run Immediately is chosen, then Next.
@available(iOS 17.0, *)
private struct RunImmediatelyMock: View {
    var body: some View {
        MockLoop(durations: [1.0, 0.8, 1.0, 1.3]) { phase in
            MockScreen {
                VStack(spacing: 8) {
                    HStack {
                        MockGlassCircle(symbol: "chevron.backward")

                        Spacer()

                        Text("Transaction")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)

                        Spacer()

                        Text("Next")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(uiColor: .systemBlue))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .mockGlass(in: Capsule())
                            .touched(phase == 3)
                    }

                    MockSection {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(LinearGradient(colors: [Color(hex: "3A3F58"), Color(hex: "12141C")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 30, height: 20)

                            Text("When I tap any of my cards")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                    }

                    MockSection {
                        choice("Run Immediately", selected: phase >= 2)
                            .touched(phase == 1)
                        MockDivider(inset: 12)
                        choice("Run After Confirmation", selected: phase < 2)
                        MockDivider(inset: 12)
                        HStack {
                            Text("Notify When Run")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Spacer(minLength: 0)

                            Capsule()
                                .fill(Color(uiColor: .systemGreen))
                                .frame(width: 36, height: 22)
                                .overlay(alignment: .trailing) {
                                    Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                                }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
            }
        }
    }

    private func choice(_ title: LocalizedStringKey, selected: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 0)

            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(uiColor: .systemBlue))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
    }
}

// MARK: - Step: pick Dime's shortcut

/// After Next, Shortcuts offers your shortcuts: Dime's is picked.
@available(iOS 17.0, *)
private struct PickShortcutMock: View {
    var body: some View {
        MockLoop(durations: [1.2, 1.6]) { phase in
            MockScreen {
                VStack(alignment: .leading, spacing: 10) {
                    MockSection {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                            Text("New Blank Automation")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(uiColor: .systemBlue))
                        .frame(maxWidth: .infinity, minHeight: 36)
                    }

                    Text("My Shortcuts")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                        .padding(.leading, 4)

                    HStack(spacing: 8) {
                        tile(highlighted: phase == 1) {
                            DimeIcon(size: 22)
                            Text(verbatim: ApplePayShortcut.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .touched(phase == 1)

                        tile(highlighted: false) {
                            Image(systemName: "house.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer(minLength: 0)
                        }
                        .opacity(0.5)
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
            }
        }
    }

    private func tile<Content: View>(highlighted: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .background(Color(uiColor: .systemTeal).gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(highlighted ? 0.96 : 1)
    }
}

// MARK: - Step: add Dime's action

/// New Blank Automation, then Dime found in the action search and Log Apple Pay Transaction added.
@available(iOS 17.0, *)
private struct AddActionMock: View {
    private let typing = Array("Dime")

    var body: some View {
        MockLoop(durations: [1.1, 0.3, 0.3, 0.3, 0.7, 1.1, 1.6]) { phase in
            MockScreen {
                VStack(alignment: .leading, spacing: 10) {
                    if phase == 0 {
                        MockSection {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle.fill")
                                Text("New Blank Automation")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(uiColor: .systemBlue))
                            .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .touched(true)
                        .padding(.top, 40)
                        .transition(.opacity)

                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)

                        if phase >= 5 {
                            results(phase)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        search(String(typing.prefix(min(phase, typing.count))))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(12)
            }
        }
    }

    /// The action search, a glass field at the bottom as in iOS 26.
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
        .padding(.horizontal, 12)
        .frame(height: 36)
        .mockGlass(in: Capsule())
    }

    private func results(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                DimeIcon(size: 18)
                Text(verbatim: "Dime")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.leading, 4)

            MockSection {
                action("New Transaction", highlighted: false)
                MockDivider(inset: 42)
                action("Log Apple Pay Transaction", highlighted: phase == 6)
                    .touched(phase == 6)
            }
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
        .frame(height: 36)
        .background(highlighted ? Color(uiColor: .systemGray4) : .clear)
    }
}

// MARK: - Step: connect the details

/// The action as Shortcuts shows it, a sentence with blanks: Amount is tapped, Shortcut Input chosen from the
/// variable bar, then its Amount; Merchant and, under Show More, Card follow.
@available(iOS 17.0, *)
private struct ConnectDetailsMock: View {
    private enum Part: Hashable {
        case text(String)
        case amount
        case merchant
    }

    /// The action's summary in the user's language, split around its two blanks.
    private static let parts: [Part] = {
        var rest = Substring(String(localized: "Log ${amount} at ${merchant}"))
        var parts: [Part] = []

        while !rest.isEmpty {
            let found = [
                rest.range(of: "${amount}").map { ($0, Part.amount) },
                rest.range(of: "${merchant}").map { ($0, Part.merchant) },
            ]
            .compactMap { $0 }
            .min { $0.0.lowerBound < $1.0.lowerBound }

            guard let found else {
                let text = rest.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    parts.append(.text(text))
                }
                break
            }

            let before = rest[..<found.0.lowerBound].trimmingCharacters(in: .whitespaces)
            if !before.isEmpty {
                parts.append(.text(before))
            }
            parts.append(found.1)
            rest = rest[found.0.upperBound...]
        }

        return parts
    }()

    var body: some View {
        MockLoop(durations: [0.9, 0.8, 1.0, 0.7, 1.1, 0.8, 0.9, 1.9]) { phase in
            MockScreen {
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        actionBlock(phase)
                            .overlay(alignment: .topLeading) {
                                if phase == 4 {
                                    properties
                                        .offset(x: 30, y: 58)
                                        .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
                                }
                            }
                            .padding(12)

                        Spacer(minLength: 0)
                    }

                    if phase == 2 {
                        variableBar
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func actionBlock(_ phase: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                DimeIcon(size: 22)

                MockFlow().callAsFunction {
                    ForEach(Array(Self.parts.enumerated()), id: \.offset) { _, part in
                        switch part {
                        case let .text(text):
                            Text(verbatim: text)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.primary)
                                .frame(height: 24)
                        case .amount:
                            token(placeholder: "Amount", value: amountValue(phase))
                                .touched(phase == 1 || phase == 4)
                        case .merchant:
                            token(placeholder: "Merchant", value: phase >= 6 ? LocalizedStringKey("Merchant") : nil)
                        }
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    .rotationEffect(.degrees(phase >= 7 ? 180 : 0))
                    .touched(phase == 6)
            }

            if phase >= 7 {
                Divider()

                HStack {
                    Text("Card")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary)
                    Spacer(minLength: 8)
                    token(placeholder: "Card", value: "Card or Pass")
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Amount's blank: empty, then Shortcut Input, then the input's Amount.
    private func amountValue(_ phase: Int) -> LocalizedStringKey? {
        if phase >= 5 {
            return "Amount"
        }
        return phase >= 3 ? "Shortcut Input" : nil
    }

    /// A blank shows its name in faded blue; a filled one, the Wallet value as a variable pill.
    @ViewBuilder
    private func token(placeholder: LocalizedStringKey, value: LocalizedStringKey?) -> some View {
        if let value {
            HStack(spacing: 4) {
                Image(systemName: "wallet.pass.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 15, height: 15)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text(value)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Color(uiColor: .systemBlue))
            .padding(.leading, 4)
            .padding(.trailing, 7)
            .frame(height: 24)
            .background(Color(uiColor: .systemBlue).opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else {
            Text(placeholder)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(uiColor: .systemBlue).opacity(0.55))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(Color(uiColor: .systemBlue).opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    /// The bar above the keyboard offering the automation's input.
    private var variableBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "wallet.pass.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 18, height: 18)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text("Shortcut Input")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .mockGlass(in: Capsule())
        .touched(true)
    }

    /// Shortcut Input's details, as Shortcuts lists them.
    private var properties: some View {
        VStack(alignment: .leading, spacing: 0) {
            menuItem("Amount", highlighted: true)
            menuItem("Merchant", highlighted: false)
            menuItem("Card or Pass", highlighted: false)
        }
        .padding(.vertical, 4)
        .frame(width: 150, alignment: .leading)
        .mockGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }

    private func menuItem(_ title: LocalizedStringKey, highlighted: Bool) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(highlighted ? Color.primary.opacity(0.08) : .clear)
    }
}

// MARK: - Step: add Dime's shortcut

/// Dime's shortcut as Shortcuts offers it from its link, with a button that opens it.
@available(iOS 17.0, *)
private struct AddShortcutMock: View {
    let link: URL

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)

            HStack(spacing: 10) {
                DimeIcon(size: 30)
                Text(verbatim: ApplePayShortcut.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: 240, minHeight: 72)
            .background(Color(uiColor: .systemTeal).gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Button {
                openURL(link)
            } label: {
                Text("Add Shortcut")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.LightIcon)
                    .frame(maxWidth: 240, minHeight: 44)
                    .background(Color.DarkBackground, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
