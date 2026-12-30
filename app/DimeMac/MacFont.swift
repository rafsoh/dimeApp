//
//  MacFont.swift
//  DimeMac
//
//  Settings' font, the iPhone's own six and its own key, kept on each device as there. SF Pro Rounded is the default.
//  Text gets it from `dmText`, or `dmFont` where a size isn't one of the six.
//

import AppKit
import CoreText
import SwiftUI

extension AppFont {
    /// The bundled faces, made available to this app alone. Called before any window.
    static func registerBundledFaces() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    func font(size: CGFloat, weight: Font.Weight) -> Font {
        guard let face = faceName(for: weight) else { return .system(size: size, weight: weight, design: systemDesign ?? .default) }
        return .custom(face, fixedSize: size)
    }

    /// For measuring text before it's drawn.
    func nsFont(size: CGFloat, weight: Font.Weight) -> NSFont {
        if let face = faceName(for: weight), let font = NSFont(name: face, size: size) { return font }
        let appKitWeight: NSFont.Weight
        switch weight {
        case .bold: appKitWeight = .bold
        case .semibold: appKitWeight = .semibold
        case .medium: appKitWeight = .medium
        default: appKitWeight = .regular
        }
        let plain = NSFont.systemFont(ofSize: size, weight: appKitWeight)
        guard usesRoundedSystemFont else { return plain }
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
    }

    /// How tall a line is for its size, so every font keeps the same distance between lines.
    var lineRatio: CGFloat {
        guard faceName(for: Font.Weight.regular) != nil else { return 1.19 }
        let font = nsFont(size: 100, weight: .regular)
        return (font.ascender - font.descender + font.leading) / 100
    }
}

private struct DMFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @AppStorage(AppFont.storageKey, store: dimeDefaults) private var stored = 0

    func body(content: Content) -> some View {
        content.font((AppFont(rawValue: stored) ?? .sfProRounded).font(size: size, weight: weight))
    }
}

/// For text with no size of its own, such as a system alert's or a text field's. A bundled font must have no design here:
/// any design, even the default one, replaces it with San Francisco.
private struct DMFontDesignModifier: ViewModifier {
    @AppStorage(AppFont.storageKey, store: dimeDefaults) private var stored = 0

    func body(content: Content) -> some View {
        content.fontDesign((AppFont(rawValue: stored) ?? .sfProRounded).systemDesign)
    }
}

extension View {
    /// The chosen font at a size of its own. Prefer `dmText`.
    func dmFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(DMFontModifier(size: size, weight: weight))
    }

    /// At the root of every window and panel.
    func dmFontDesign() -> some View {
        modifier(DMFontDesignModifier())
    }
}

// MARK: - Settings

struct FontRows: View {
    @AppStorage(AppFont.storageKey, store: dimeDefaults) private var stored = 0
    @DMMetric private var height = DM.row
    @AppStorage(DMScale.key, store: dimeDefaults) private var scale = 1.0
    @AppStorage("currency", store: dimeDefaults) private var currency: String = Locale.current.currency?.identifier ?? "USD"

    var body: some View {
        let selected = AppFont(rawValue: stored) ?? .sfProRounded
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup(title: String(localized: "Font")) {
                ForEach(AppFont.allCases, id: \.self) { option in
                    Button { stored = option.rawValue } label: {
                        HStack(spacing: 12) {
                            DimeIcon("checkmark", size: 16)
                                .opacity(option == selected ? 1 : 0)
                                .accessibilityHidden(true)
                            Text(verbatim: option.displayName)
                            Spacer(minLength: 16)
                            // An amount, which is most of what Dime shows.
                            Text(verbatim: MoneyText.string(1234.56, currencyCode: currency))
                                .monospacedDigit()
                                .foregroundStyle(DM.secondary)
                                .accessibilityHidden(true)
                        }
                        .font(option.font(size: DMText.body.size * DMScale.clamped(scale), weight: .medium))
                        .fontDesign(option.systemDesign)
                        .lineLimit(1)
                        .foregroundStyle(DM.ink)
                        .frame(height: height)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == selected ? .isSelected : [])
                    .accessibilityIdentifier("font-\(option.rawValue)")
                }
            }
            Text("Allo is by Josh Puckett, Atkinson Hyperlegible Next by the Braille Institute, Fraunces by Undercase Type and Geist Pixel by Vercel, all licensed under the SIL Open Font License.")
                .dmText(.detail).foregroundStyle(DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DM.panelInset)
        }
    }
}
