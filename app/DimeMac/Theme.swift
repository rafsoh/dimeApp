//
//  Theme.swift
//  DimeMac
//
//  The Mac app's design system: colours, type, spacing, motion, surfaces and small shared pieces. No accent colour:
//  selection and focus are neutral, and colour only appears in data (categories, money in, over budget).
//

import AppKit
import SwiftUI

// The instance the start of week and month are written through: `MacModel` only hears of changes made through this one.
let dimeDefaults = PeriodStarts.defaults

/// Every colour, size and corner in the Mac app. Nothing outside this file writes a hex value.
enum DM {
    // Surfaces
    static let background = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let sidebar = Color(light: 0xF7F7F8, dark: 0x161618)
    /// A filled group on the page: a Settings section, the chosen total on Insights.
    static let panel = Color(light: 0xF5F5F6, dark: 0x252528)
    /// Anything lifted off the page: an open row, a popover, a sheet. Use `.dmCard()`, which adds the shadow.
    static let card = Color(light: 0xFFFFFF, dark: 0x2A2A2D)
    static let line = Color(light: 0xE8E8EA, dark: 0x303034)

    // Rows and controls
    static let hover = Color(light: 0xF5F5F7, dark: 0x252528)
    static let selection = Color(light: 0xEBEBED, dark: 0x323236)
    static let hoverOnCard = Color(light: 0xF5F5F7, dark: 0x343438)
    static let selectionOnCard = Color(light: 0xEBEBED, dark: 0x45454B)
    /// A button, field or chip: a fill and no border.
    static let fill = Color(light: 0xEBEBED, dark: 0x313135)
    static let fillOnCard = Color(light: 0xEBEBED, dark: 0x3A3A3E)
    static let fillHover = Color(light: 0xE2E2E5, dark: 0x3A3A3E)
    static let fillHoverOnCard = Color(light: 0xE2E2E5, dark: 0x434348)
    static let fillPressed = Color(light: 0xD6D6DA, dark: 0x45454A)
    static let fillDisabled = Color(light: 0xF1F1F2, dark: 0x29292C)
    static let inkDisabled = Color(light: 0x929297, dark: 0x77777D)
    static let switchOff = Color(light: 0xE3E3E6, dark: 0x48484C)

    // Text
    static let ink = Color(light: 0x1D1D1F, dark: 0xF2F2F4)
    static let inkReversed = Color(light: 0xFFFFFF, dark: 0x1D1D1F)
    static let secondary = Color(light: 0x6A6A6F, dark: 0x9E9EA4)
    static let tertiary = Color(light: 0xA5A5AA, dark: 0x6C6C72)
    /// Green for text: darker in light mode so it stays readable (4.5:1) on white.
    static let incomeText = Color(light: 0x0E8A56, dark: 0x34D18E)
    /// Every tag, wherever it's shown: the iPhone's blue, which isn't taken for a category.
    static let tagText = Color(light: 0x0060DF, dark: 0x5AADFF)
    static let over = Color(light: 0xD7322B, dark: 0xFF6B5E)

    // Data
    static let track = Color(light: 0xEBEBED, dark: 0x313135)
    static let trackOnCard = Color(light: 0xEBEBED, dark: 0x3A3A3E)
    /// Days that haven't come yet.
    static let trackFuture = Color(light: 0xF5F5F6, dark: 0x242427)
    static let barPast = Color(light: 0x7A7A7D, dark: 0x8E8E93)
    static let income = Color(light: 0x1DB173, dark: 0x34D18E)
    static let incomePast = Color(light: 0x9ADFC2, dark: 0x2F7A58)

    // Spacing: 4, 8, 12, 16, 24, 32 and nothing between.
    static let sidebarWidth: CGFloat = 200
    static let edge: CGFloat = 16
    /// The space either side of a page's text. Rows, cards and the bar's buttons reach `rowInset` past it, to 12 pt
    /// from the edge, the same as the space above and below the buttons in the bar.
    static let pageMargin: CGFloat = 20
    static let topBar: CGFloat = 52
    static let sidebarRow: CGFloat = 32
    static let row: CGFloat = 40
    static let controlHeight: CGFloat = 28
    static let tile: CGFloat = 24
    /// How far a row's hover, selection and card reach past what's in it on each side: as much as above and below its
    /// tile, (row - tile) / 2, so the space around it is equal.
    static let rowInset: CGFloat = 8
    /// The same for a panel of settings: its controls are this far from its edges, sides and top alike.
    static let panelInset: CGFloat = 12

    // Corners
    static let barRadius: CGFloat = 4
    static let radius: CGFloat = 8
    static let panelRadius: CGFloat = 12
}

// MARK: - Type

/// The six text sizes, in the font chosen in Settings with equal-width digits where it has them.
enum DMText {
    /// One amount per page at most.
    case display
    /// The page's title, and the amounts of its main totals.
    case title
    /// Section and day headings, sheet titles.
    case heading
    /// Rows, controls, fields. Medium for names and amounts, regular for the rest.
    case body
    /// Column heads, captions, balances in the sidebar.
    case detail
    /// Chart axes only.
    case axis

    var size: CGFloat {
        switch self {
        case .display: return 32
        case .title: return 22
        case .heading: return 15
        case .body: return 14
        case .detail: return 12
        case .axis: return 11
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .display: return 38
        case .title: return 28
        case .heading, .body: return 20
        case .detail: return 16
        case .axis: return 14
        }
    }

    var weight: Font.Weight {
        switch self {
        case .display, .heading: return .semibold
        case .title: return .bold
        case .body, .detail: return .regular
        case .axis: return .medium
        }
    }
}

/// Settings' Text size: 1 is standard. Text and the rows that hold it grow together.
enum DMScale {
    static let key = "macTextScale"

    static func clamped(_ value: Double) -> CGFloat { CGFloat(min(max(value, 0.85), 1.4)) }
}

private struct DMTextModifier: ViewModifier {
    let style: DMText
    let weight: Font.Weight?
    @AppStorage(.textScale) private var scale: Double
    @AppStorage(.appFont) private var storedFont: Int

    func body(content: Content) -> some View {
        let scale = DMScale.clamped(scale)
        let font = AppFont(rawValue: storedFont) ?? .sfProRounded
        content
            .font(font.font(size: style.size * scale, weight: weight ?? style.weight))
            .monospacedDigit()
            .lineSpacing(max(0, style.lineHeight - style.size * font.lineRatio) * scale)
    }
}

extension View {
    func dmText(_ style: DMText, _ weight: Font.Weight? = nil) -> some View {
        modifier(DMTextModifier(style: style, weight: weight))
    }

    /// Fades what scrolls out under the bar above, instead of cutting it off. Leave 12 pt clear at the top.
    func dmScrollEdge() -> some View {
        overlay(alignment: .top) {
            LinearGradient(colors: [DM.background, DM.background.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 12)
                .allowsHitTesting(false)
        }
    }
}

enum FieldEditor {
    /// Puts the cursor at the end of a field that has just been given the keyboard, rather than selecting it all, and
    /// clears the square background AppKit draws behind a field that's being edited inside a list.
    ///
    /// A few times over a sixth of a second: when the keyboard comes from another field, the window hands its editor
    /// over late, and the new text is selected only then.
    static func settle(movesCursor: Bool = true, while isCurrent: @escaping () -> Bool = { true }) {
        for step in 0..<10 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) / 60) {
                if isCurrent() { settleNow(movesCursor: movesCursor) }
            }
        }
        // And once the row it's in has stopped moving.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if isCurrent() { settleNow(movesCursor: false) }
        }
    }

    private static func settleNow(movesCursor: Bool) {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
        editor.drawsBackground = false
        (editor.superview as? NSClipView)?.drawsBackground = false
        // Its one line can end up scrolled a little inside the field, when the field got the keyboard while it moved.
        // At rest AppKit has the clip view's bounds start where its frame does.
        if let clip = editor.superview as? NSClipView, clip.bounds.origin.y != clip.frame.origin.y {
            clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: clip.frame.origin.y))
        }
        // Only while all of it is selected, so it never moves a cursor that someone has placed.
        let length = (editor.string as NSString).length
        if movesCursor, length > 0, editor.selectedRange() == NSRange(location: 0, length: length) {
            editor.setSelectedRange(NSRange(location: length, length: 0))
        }
    }
}

/// A height or width that grows with Text size: `@DMMetric private var row = DM.row`.
@propertyWrapper struct DMMetric: DynamicProperty {
    private let base: CGFloat
    @AppStorage(.textScale) private var scale: Double

    init(wrappedValue: CGFloat) { base = wrappedValue }

    var wrappedValue: CGFloat { (base * DMScale.clamped(scale)).rounded() }
}

// MARK: - Motion

/// Every animation. With Reduce Motion on they are all the same short fade.
enum DMMotion {
    private static let fade = Animation.easeOut(duration: 0.12)

    private static func unlessReduced(_ animation: Animation) -> Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? fade : animation
    }

    /// Hover, press, selection.
    static var hover: Animation { fade }
    static var popover: Animation { unlessReduced(.easeOut(duration: 0.18)) }
    /// A row opening in place, the sidebar.
    static var open: Animation { unlessReduced(.smooth(duration: 0.3)) }
    /// Nil when Settings' Animated Charts is off: charts change at once.
    static var chart: Animation? {
        (dimeDefaults?.object(forKey: animatedChartsKey) as? Bool ?? true) ? unlessReduced(.easeInOut(duration: 0.25)) : nil
    }
    /// The iPhone's key. Kept on each device, as there.
    static let animatedChartsKey = "animated"
}

// MARK: - Surfaces

private struct OnCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside `.dmCard()`, where dark mode needs lighter fills to stay visible.
    var dmOnCard: Bool {
        get { self[OnCardKey.self] }
        set { self[OnCardKey.self] = newValue }
    }
}

private struct DMCard: ViewModifier {
    let floats: Bool
    let isOn: Bool
    let tellsContent: Bool
    @Environment(\.dmOnCard) private var onCard
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous)
        let outline: Color = contrast == .increased ? DM.secondary : (scheme == .dark ? .white.opacity(0.07) : .black.opacity(0.05))
        content
            .environment(\.dmOnCard, tellsContent ? isOn : onCard)
            .background {
                shape.fill(DM.card)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.07), radius: floats ? 14 : 6, y: floats ? 6 : 2)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.05), radius: 1, y: 0.5)
                    .opacity(isOn ? 1 : 0)
            }
            .overlay(shape.strokeBorder(outline, lineWidth: 1).opacity(isOn ? 1 : 0).allowsHitTesting(false))
    }
}

private struct DMFocusRing: ViewModifier {
    let isFocused: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                .strokeBorder(DM.ink, lineWidth: 2)
                .padding(-4)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Lifts the view off the page. `floats` is for tooltips and popovers, which sit higher than an open row.
    /// `isOn` lets a row turn into a card and back without becoming a different view.
    /// Without `tellsContent`, what's inside keeps the colours of the surface around it.
    func dmCard(floats: Bool = false, isOn: Bool = true, tellsContent: Bool = true) -> some View {
        modifier(DMCard(floats: floats, isOn: isOn, tellsContent: tellsContent))
    }

    /// Every sheet: one margin, on the card surface, with the controls inside drawn for it.
    func dmSheet(width: CGFloat) -> some View {
        padding(20)
            .frame(width: width)
            .environment(\.dmOnCard, true)
            .background(DM.card)
    }

    /// Keyboard focus: a 2 pt ring, 2 pt outside the control.
    func dmFocusRing(_ isFocused: Bool, radius: CGFloat = DM.radius) -> some View {
        modifier(DMFocusRing(isFocused: isFocused, radius: radius))
    }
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

    /// The iPhone's name for it, for views the two share.
    init(hex: String) { self.init(dimeColour: hex) }
}

// MARK: - Money

enum MoneySign {
    case none, expense, income, signed
}

/// Whether the Log puts a minus in front of what was spent: `@ShowsAmountSign private var showsSign`. The iPhone's own
/// setting. With it off, income is green in the Log, so the two can still be told apart.
@propertyWrapper struct ShowsAmountSign: DynamicProperty {
    @AppStorage("showExpenseOrIncomeSign", store: dimeDefaults) private var stored = true

    var wrappedValue: Bool { stored }
    var projectedValue: Binding<Bool> { $stored }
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
    /// One of the six text sizes, in place of `size`.
    var style: DMText?

    @AppStorage(.showsCents) private var showCents: Bool

    var body: some View {
        let text = Text(MoneyText.attributed(amount, currencyCode: currencyCode, sign: sign, showCents: showCents && allowsCents, colour: colour))
            .lineLimit(1)
        if let style {
            text.dmText(style, weight)
        } else {
            text.dmFont(size: size, weight: weight).monospacedDigit()
        }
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

    /// For a chart's side, where there's little room: "$300", "$12K", "1,2 M €".
    static func short(_ amount: Double, currencyCode: String) -> String {
        guard abs(amount) >= 10_000 else {
            // To the cent: a balance that comes to nothing can be a hair off it, and read as $0.00 beside a $411.
            let amount = (amount * 100).rounded() / 100
            return string(amount, currencyCode: currencyCode, sign: amount < 0 ? .expense : .none, showCents: abs(amount) < 10 && amount != amount.rounded())
        }
        let number = abs(amount).formatted(.number.notation(.compactName).precision(.fractionLength(0 ... 1)))
        let symbol = symbol(for: currencyCode)
        let sign = amount < 0 ? "−" : ""
        return CurrencyLayout.of(currencyCode).symbolLeads ? sign + symbol + number : sign + number + "\u{00A0}" + symbol
    }

    static func attributed(_ amount: Double, currencyCode: String, sign: MoneySign, showCents: Bool, colour: Color) -> AttributedString {
        var result = AttributedString(string(amount, currencyCode: currencyCode, sign: sign, showCents: showCents))
        result.foregroundColor = colour
        return result
    }
}

/// Remembers the last thing worked out, for figures a page needs on every redraw but that change only with its key.
final class Memo<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ make: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = make()
        last = (key, value)
        return value
    }
}

// MARK: - Small pieces

/// A category's emoji on a soft tile of its colour.
struct EmojiTile: View {
    let emoji: String
    let colour: String
    var size: CGFloat = DM.tile

    var body: some View {
        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
            .fill(Color(dimeColour: colour).opacity(0.2))
            .frame(width: size, height: size)
            .overlay(EmojiGlyph(emoji: emoji, slot: size * 0.75))
    }
}

/// A category group's tile: a folder in its colour, where a category has its emoji.
struct GroupTile: View {
    /// Nil while editing a group of income categories, which have no colour to pick.
    let colour: String?
    var size: CGFloat = DM.tile
    @Environment(\.dmOnCard) private var onCard

    var body: some View {
        let tint = colour.map { Color(dimeColour: $0) }
        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
            .fill(tint?.opacity(0.2) ?? (onCard ? DM.trackOnCard : DM.track))
            .frame(width: size, height: size)
            .overlay(DimeIcon("folder.fill", size: size * 0.62).foregroundStyle(tint ?? DM.secondary))
            .accessibilityHidden(true)
    }
}

/// A plain tile for rows without a category, such as transfers and accounts.
struct SymbolTile: View {
    let symbol: String
    var size: CGFloat = DM.tile

    var body: some View {
        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
            // See-through, so it still shows on a selected row.
            .fill(DM.ink.opacity(0.09))
            .frame(width: size, height: size)
            .overlay(AccountSymbol(symbol: symbol, slot: size * 2 / 3).foregroundStyle(DM.secondary))
    }
}

/// An emoji in a square slot, drawn to look the size of a `DimeIcon` in the same slot. Emoji are wider than their
/// font size and some (families, flags on older systems) wider still, so the slot, not the emoji, takes up the
/// space: text beside one always starts in the same place. Use this for every emoji next to text.
struct EmojiGlyph: View {
    let emoji: String
    var slot: CGFloat = 16

    var body: some View {
        Text(verbatim: emoji)
            .font(.system(size: slot * 0.7))
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .frame(width: slot, height: slot)
            .accessibilityHidden(true)
    }
}

/// An account's icon: an SF Symbol name, or an emoji someone picked, both in the same slot.
struct AccountSymbol: View {
    let symbol: String
    var slot: CGFloat = 16

    var body: some View {
        if symbol.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            EmojiGlyph(emoji: symbol, slot: slot)
        } else {
            DimeIcon(DimeIcon.assetName(for: symbol) != nil || NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "wallet.bifold",
                     size: slot)
        }
    }
}

/// A clickable row's background: grey while hovered, darker when selected.
struct RowBackground: ViewModifier {
    var isSelected = false
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(isSelected ? DM.selection : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .onHover { hovering in withAnimation(DMMotion.hover) { isHovering = hovering } }
    }
}

extension View {
    func rowBackground(selected: Bool = false) -> some View {
        modifier(RowBackground(isSelected: selected))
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
            Text(title).dmText(.heading)
            if !message.isEmpty {
                Text(message).dmText(.body).foregroundStyle(DM.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 340).padding(.top, 4)
            }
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
        "folder": "folder", "folder.fill": "folderfill",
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

extension String {
    /// With a capital first letter, for a date used as a title: Russian, French and others write "декабрь" in lowercase.
    var sentenceCased: String { prefix(1).uppercased(with: .current) + dropFirst() }
}

// MARK: - Stored settings

/// A setting more than one view reads, with its key and its default in one place: `@AppStorage(.showsCents) private var showsCents: Bool`.
struct StoredSetting<Value> {
    let key: String
    let fallback: Value
    var store: UserDefaults? = dimeDefaults
}

extension StoredSetting where Value == Bool {
    static var showsCents: StoredSetting { StoredSetting(key: "showCents", fallback: true) }
    static var showsUpcoming: StoredSetting { StoredSetting(key: "showUpcomingTransactions", fallback: true) }
    static var limitsUpcoming: StoredSetting { StoredSetting(key: "showUpcomingTransactionsWhenUpcoming", fallback: false) }
    static var scansReceipts: StoredSetting { StoredSetting(key: ReceiptScanner.enabledKey, fallback: false) }
    static var suggestsNames: StoredSetting { StoredSetting(key: NameSuggestions.key, fallback: false) }
    static var showsMenuBar: StoredSetting { StoredSetting(key: "macShowsMenuBarExtra", fallback: true, store: .standard) }
    static var hidesMenuBarAmount: StoredSetting { StoredSetting(key: "macHidesMenuBarAmount", fallback: false, store: .standard) }
}

extension StoredSetting where Value == Int {
    static var colourScheme: StoredSetting { StoredSetting(key: "colourScheme", fallback: 0) }
    static var appFont: StoredSetting { StoredSetting(key: AppFont.storageKey, fallback: 0) }
}

extension StoredSetting where Value == Double {
    static var textScale: StoredSetting { StoredSetting(key: DMScale.key, fallback: 1.0) }
}

extension StoredSetting where Value == String {
    static var currency: StoredSetting { StoredSetting(key: "currency", fallback: Locale.current.currency?.identifier ?? "USD") }
}

extension AppStorage {
    init(_ setting: StoredSetting<Bool>) where Value == Bool {
        self.init(wrappedValue: setting.fallback, setting.key, store: setting.store)
    }

    init(_ setting: StoredSetting<Int>) where Value == Int {
        self.init(wrappedValue: setting.fallback, setting.key, store: setting.store)
    }

    init(_ setting: StoredSetting<Double>) where Value == Double {
        self.init(wrappedValue: setting.fallback, setting.key, store: setting.store)
    }

    init(_ setting: StoredSetting<String>) where Value == String {
        self.init(wrappedValue: setting.fallback, setting.key, store: setting.store)
    }
}
