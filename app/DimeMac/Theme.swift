//
//  Theme.swift
//  DimeMac
//
//  The Mac app's colours, type and small shared pieces. One white surface, no accent colour: selection and focus
//  are neutral, and colour only appears in data (categories, money in, over budget).
//

import AppKit
import SwiftUI

let dimeDefaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")

enum DM {
    static let background = Color(light: 0xFFFFFF, dark: 0x1E1E20)
    static let line = Color(light: 0xE5E5E8, dark: 0x343437)
    static let track = Color(light: 0xF2F2F4, dark: 0x2A2A2D)
    static let selection = Color(light: 0xEDEDF0, dark: 0x323236)
    static let hover = Color(light: 0xF5F5F7, dark: 0x28282B)
    static let control = Color(light: 0xFFFFFF, dark: 0x3A3A3D)
    static let controlBorder = Color(light: 0xD8D8DC, dark: 0x4A4A4E)
    static let barPast = Color(light: 0x5B5B5F, dark: 0x8E8E93)
    static let income = Color(light: 0x1DB173, dark: 0x34D18E)
    /// Green for text: darker in light mode so it stays readable (4.5:1) on white.
    static let incomeText = Color(light: 0x0E8A56, dark: 0x34D18E)
    static let incomePast = Color(light: 0x9ADFC2, dark: 0x2F7A58)
    static let over = Color(light: 0xD7322B, dark: 0xFF6B5E)
    static let ink = Color(light: 0x1D1D1F, dark: 0xF2F2F4)
    static let inkReversed = Color(light: 0xFFFFFF, dark: 0x1D1D1F)
    static let secondary = Color(light: 0x6E6E73, dark: 0x98989D)
    static let tertiary = Color(light: 0xAEAEB2, dark: 0x636366)
    static let switchOff = Color(light: 0xE3E3E6, dark: 0x48484C)

    static let sidebarWidth: CGFloat = 220
    static let inspectorWidth: CGFloat = 280
    static let edge: CGFloat = 16
    static let panelRadius: CGFloat = 12
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        })
    }

    /// A category colour as Dime stores it: a hex string, or "1" to "17" from before colours were hex.
    init(dimeColour: String) {
        let legacy: [String: String] = [
            "1": "#279AF4", "2": "#EC7A58", "3": "#A6678A", "4": "#C56AF7", "5": "#6E7BF1", "6": "#F3BF56",
            "7": "#ED80A2", "8": "#F6D24A", "9": "#E34D63", "10": "#61C7FA", "11": "#7014F5", "12": "#EB7068",
            "13": "#84B4EB", "14": "#4088AD", "15": "#B8D6FA", "16": "#C38D5D", "17": "#A0ACF9",
        ]
        let hex = (legacy[dimeColour] ?? dimeColour).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        if hex.count == 8 { value &= 0xFFFFFF }
        guard hex.count == 6 || hex.count == 8 else {
            self = Color.gray
            return
        }
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Money

enum MoneySign {
    case none, expense, income, signed
}

/// An amount in its currency, all in one colour.
struct MoneyText: View {
    let amount: Double
    let currencyCode: String
    var sign: MoneySign = .none
    var size: CGFloat = 13
    var weight: Font.Weight = .regular
    var colour: Color = DM.ink
    /// Cards and summaries pass false to round to whole units whatever the setting.
    var allowsCents = true

    @AppStorage("showCents", store: dimeDefaults) private var showCents = true

    var body: some View {
        Text(MoneyText.attributed(amount, currencyCode: currencyCode, sign: sign, showCents: showCents && allowsCents, colour: colour))
            .font(.system(size: size, weight: weight))
            .monospacedDigit()
            .lineLimit(1)
    }

    /// Amounts use the short symbol ("$", "¥") unless it would read as the main currency's; see `usesNarrowSymbol`.
    static func string(_ amount: Double, currencyCode: String, sign: MoneySign = .none, showCents: Bool = true) -> String {
        let code = currencyCode.uppercased()
        let body: String
        if usesNarrowSymbol(code) {
            let digits = showCents ? CurrencyDigits.fractionDigits(for: code) : 0
            body = abs(amount).formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(digits)))
        } else {
            body = MoneyFormatter.string(abs(amount), currencyCode: code, showCents: showCents)
        }
        switch sign {
        case .none: return body
        case .expense: return "−" + body
        case .income: return "+" + body
        case .signed: return (amount < 0 ? "−" : "+") + body
        }
    }

    /// The short symbol ("$", "¥", "€") is used unless it would be mistaken for the
    /// main currency: with USD as main, Singapore dollars stay "SGD"-style ("S$") while
    /// yen shows as "¥". The main currency always gets its short symbol.
    static func usesNarrowSymbol(_ code: String) -> Bool {
        let main = CurrencyConverter.currentMainCurrency().uppercased()
        if code == main { return true }
        return narrowSymbol(code) != narrowSymbol(main)
    }

    private static func narrowSymbol(_ code: String) -> String {
        0.0.formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(0)))
            .filter { !$0.isNumber && !"., \u{00A0}\u{202F}'−-".contains($0) }
    }

    /// The symbol an amount field shows before its number: "$" for the main
    /// currency, the full symbol ("JP¥", "US$") for any other one, matching `string`.
    static func symbol(for currencyCode: String) -> String {
        let code = currencyCode.uppercased()
        let sample = usesNarrowSymbol(code)
            ? 0.0.formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(0)))
            : MoneyFormatter.string(0, currencyCode: code, showCents: false)
        let symbol = sample.filter { !$0.isNumber && !"., \u{00A0}\u{202F}'−-".contains($0) }
        return symbol.isEmpty ? code : symbol
    }

    static func attributed(_ amount: Double, currencyCode: String, sign: MoneySign, showCents: Bool, colour: Color) -> AttributedString {
        var result = AttributedString(string(amount, currencyCode: currencyCode, sign: sign, showCents: showCents))
        result.foregroundColor = colour
        return result
    }
}

// MARK: - Small pieces

/// A category's emoji on a soft tile of its colour.
struct EmojiTile: View {
    let emoji: String
    let colour: String
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Color(dimeColour: colour).opacity(0.2))
            .frame(width: size, height: size)
            .overlay(Text(emoji).font(.system(size: size * 0.6)))
    }
}

/// A plain tile for rows without a category, such as transfers and accounts.
struct SymbolTile: View {
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(DM.track)
            .frame(width: size, height: size)
            .overlay(AccountSymbol(symbol: symbol, size: size * 0.6).foregroundStyle(DM.secondary))
    }
}

/// An account's icon: an SF Symbol name, or an emoji someone picked.
struct AccountSymbol: View {
    let symbol: String
    var size: CGFloat = 12

    var body: some View {
        if symbol.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            Text(symbol).font(.system(size: size))
        } else {
            DimeIcon(DimeIcon.assetName(for: symbol) != nil || NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "wallet.bifold",
                     size: size * 1.25)
        }
    }
}

/// A clickable row's background: grey while hovered, darker when selected.
struct RowBackground: ViewModifier {
    var isSelected = false
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(isSelected ? DM.selection : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
    }
}

extension View {
    func rowBackground(selected: Bool = false) -> some View {
        modifier(RowBackground(isSelected: selected))
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(DM.background, in: RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous).strokeBorder(DM.line, lineWidth: 1))
    }
}

struct PanelTitle: View {
    let title: String
    var trailing: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(trailing).font(.system(size: 12)).foregroundStyle(DM.secondary)
        }
        .padding(.bottom, 12)
    }
}

/// A thin bar for budgets and goals.
struct ProgressBar: View {
    let share: Double
    var colour: Color = DM.ink
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(DM.track)
                Capsule().fill(colour).frame(width: max(height, proxy.size.width * min(max(share, 0), 1)))
                    .opacity(share > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
    }
}

/// A label and value row, as in the details panel.
struct PropertyRow<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary).frame(width: 96, alignment: .leading)
            value.font(.system(size: 13))
            Spacer(minLength: 0)
        }
        .frame(minHeight: 32)
    }
}

/// Empty states share one layout: a tile, a title, a line, and the actions, black first.
struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DM.track).frame(width: 48, height: 48)
                .overlay(DimeIcon(symbol, size: 24).foregroundStyle(DM.secondary))
                .padding(.bottom, 12)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(message).font(.system(size: 13)).foregroundStyle(DM.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 340).padding(.top, 4)
            HStack(spacing: 8) { actions }.padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 160)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Icons

/// Dime's switch: Dime black when on (light on dark), the track grey when off, with a knob in the opposite
/// colour, so it stays visible in dark mode where the system's tinted switch went white on white.
struct DimeSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        // Every switch sits at the end of a row that already names it, so the label is for VoiceOver only.
        Capsule()
            .fill(configuration.isOn ? DM.ink : DM.switchOff)
            .frame(width: 32, height: 18)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                Circle()
                    .fill(configuration.isOn ? DM.inkReversed : Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                    .padding(2)
            }
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            .contentShape(Capsule())
            .onTapGesture { configuration.isOn.toggle() }
            .opacity(isEnabled ? 1 : 0.4)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
    }
}

/// The Mac design's own icons, drawn for Dime in one style (24 pt grid, 1.7 pt round strokes) and bundled as
/// template vectors. A name the set doesn't cover falls back to the SF Symbol of that name.
struct DimeIcon: View {
    let name: String
    var size: CGFloat = 16

    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    static let assets: [String: String] = [
        "plus": "plus", "magnifyingglass": "search", "xmark.circle.fill": "xmark", "xmark": "xmark",
        "chevron.left": "chevl", "chevron.right": "chevr", "sidebar.right": "inspector", "sidebar.left": "side",
        "list.bullet.rectangle.portrait": "log", "chart.bar.xaxis": "ins", "clock": "plan", "creditcard": "acc",
        "arrow.left.arrow.right": "xfer", "plusminus": "plusminus", "repeat": "repeat", "checkmark": "check",
        "target": "target", "bolt": "bolt", "return": "ret", "gearshape": "gear", "paintpalette": "paint",
        "icloud": "cloud", "bell": "bell", "externaldrive": "db", "building.columns": "bank", "banknote": "cash",
        "wallet.bifold": "wallet", "pencil": "edit", "doc.on.doc": "dup", "trash": "trash", "ellipsis": "more",
        "square.and.arrow.up": "share", "line.3.horizontal.decrease": "filter", "tag": "tag",
        "updown": "updown", "chevron.up.chevron.down": "updown", "chevron.down": "down", "arrow.up.arrow.down": "sort",
    ]

    /// An icon as a template image at `size`, for places that take an NSImage: the menu bar and Settings tabs.
    static func nsImage(_ asset: String, size: CGFloat) -> NSImage {
        let image = (NSImage(named: asset)?.copy() as? NSImage) ?? NSImage()
        image.size = NSSize(width: size, height: size)
        image.isTemplate = true
        return image
    }

    static func assetName(for name: String) -> String? {
        assets[name].map { "dm-" + $0 }
    }

    var body: some View {
        if let asset = DimeIcon.assetName(for: name) {
            Image(asset)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: name)
                .font(.system(size: size * 0.8))
                .frame(width: size, height: size)
        }
    }
}
