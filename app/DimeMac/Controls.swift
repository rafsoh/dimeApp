//
//  Controls.swift
//  DimeMac
//
//  Buttons, segmented controls and fields, drawn to the Mac design's spec rather than the system's accent colour.
//

import SwiftUI

/// The fills every button, field and chip is drawn with: no border, a step darker on hover and again when pressed, and
/// lighter in dark mode on a card. Disabled, a control steps back to a quiet fill and dimmed text at the same size.
struct ControlFill {
    var onCard: Bool
    var isEnabled = true
    var isHovered = false
    var isPressed = false

    var colour: Color {
        if !isEnabled { return DM.fillDisabled }
        if isPressed { return DM.fillPressed }
        if isHovered { return onCard ? DM.fillHoverOnCard : DM.fillHover }
        return onCard ? DM.fillOnCard : DM.fill
    }
}

/// The black button: New, Add Expense, and the first action of an empty state.
struct PrimaryButtonStyle: PrimitiveButtonStyle {
    /// Onboarding's wider buttons.
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        DMButton(configuration: configuration, kind: .primary, padding: wide ? 16 : 12)
    }
}

/// The quiet button: Import, Duplicate, Cancel.
struct SecondaryButtonStyle: PrimitiveButtonStyle {
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        DMButton(configuration: configuration, kind: destructive ? .destructive : .secondary, padding: 12)
    }
}

/// A button that knows when it has keyboard focus itself. The environment's `isFocused` can't tell: it's true for
/// everything inside a list that has the keyboard, which outlined every button in an open row at once.
private struct DMButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let kind: DMButtonFace.Kind
    let padding: CGFloat
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(configuration)
            .buttonStyle(Style(kind: kind, padding: padding, isFocused: isFocused))
            .focused($isFocused)
            .focusEffectDisabled()
    }

    private struct Style: ButtonStyle {
        let kind: DMButtonFace.Kind
        let padding: CGFloat
        let isFocused: Bool

        func makeBody(configuration: Configuration) -> some View {
            DMButtonFace(configuration: configuration, kind: kind, padding: padding, isFocused: isFocused)
        }
    }
}

/// One shape for every labelled button, so any two side by side are the same height and nothing changes size with
/// its state.
private struct DMButtonFace: View {
    enum Kind { case primary, secondary, destructive }

    let configuration: ButtonStyleConfiguration
    let kind: Kind
    let padding: CGFloat
    let isFocused: Bool
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dmOnCard) private var onCard
    @Environment(\.colorSchemeContrast) private var contrast
    @DMMetric private var height = DM.controlHeight

    private var ink: Color {
        guard isEnabled else { return contrast == .increased ? DM.secondary : DM.inkDisabled }
        switch kind {
        case .primary: return DM.inkReversed
        case .secondary: return DM.ink
        case .destructive: return DM.over
        }
    }

    private var fill: Color {
        if kind == .primary, isEnabled { return DM.ink.opacity(configuration.isPressed ? 0.75 : (isHovered ? 0.87 : 1)) }
        return ControlFill(onCard: onCard, isEnabled: isEnabled, isHovered: isHovered, isPressed: configuration.isPressed).colour
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
        configuration.label
            .dmText(.body, .medium)
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, padding)
            .frame(height: height)
            .background(fill, in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(DM.secondary, lineWidth: 1) } }
            .dmFocusRing(isFocused)
            .contentShape(shape)
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isEnabled)
            .animation(DMMotion.hover, value: isHovered)
    }
}

/// A toolbar icon button: 28 by 28, grey on hover, filled when on.
struct IconButton: View {
    let symbol: String
    let help: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { DimeIcon(symbol, size: 16) }
            .buttonStyle(IconButtonStyle(isOn: isOn))
            .focusable(false)
            .help(help)
            .accessibilityLabel(help)
    }
}

private struct IconButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isOn: isOn) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.dmOnCard) private var onCard

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
            let isActive = isEnabled && (isOn || isHovered || configuration.isPressed)
            configuration.label
                .foregroundStyle(isEnabled ? (isActive ? DM.ink : DM.secondary) : DM.inkDisabled)
                .frame(width: DM.controlHeight, height: DM.controlHeight)
                .background(isActive ? ControlFill(onCard: onCard, isPressed: configuration.isPressed).colour : .clear, in: shape)
                .contentShape(shape)
                .onHover { isHovered = $0 }
                .animation(DMMotion.hover, value: isHovered)
        }
    }
}

/// The segmented control: a grey track with the selected segment raised.
struct Segmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    /// Stretches to the width it's given, with equal segments, to line up with full-width fields below it.
    var fills = false
    @Environment(\.dmOnCard) private var onCard
    @Environment(\.colorScheme) private var scheme
    @DMMetric private var height = DM.controlHeight
    @FocusState private var focused: Int?
    @Environment(\.layoutDirection) private var direction

    /// White on the grey track in light, a lighter grey in dark.
    private var raised: Color { scheme == .dark ? DM.selectionOnCard : DM.card }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.0 == selection
                Button {
                    // A click leaves no ring behind on the segment that had it.
                    focused = nil
                    selection = option.0
                } label: {
                    Text(LocalizedStringKey(option.1)).dmText(.body, .medium).lineLimit(1)
                        .foregroundStyle(isOn ? DM.ink : DM.secondary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: height - 4)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(raised)
                                    .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // One stop for Tab, on the chosen segment; the arrows move between them.
                .modifier(FocusableWhen(isOn: isOn))
                // Dime's ring, round like the segment: the system's is square around a plain button.
                .focused($focused, equals: index)
                .focusEffectDisabled()
                .dmFocusRing(focused == index, radius: 6)
                // Above the next segment, which would cover the ring's edge.
                .zIndex(focused == index ? 1 : 0)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(onCard ? DM.trackOnCard : DM.track, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .onMoveCommand { move in
            switch move {
            case .left: step(direction == .rightToLeft ? 1 : -1)
            case .right: step(direction == .rightToLeft ? -1 : 1)
            default: break
            }
        }
    }

    private func step(_ by: Int) {
        guard let current = options.firstIndex(where: { $0.0 == selection }), options.indices.contains(current + by) else { return }
        selection = options[current + by].0
        // Once the new segment can take it.
        DispatchQueue.main.async { focused = current + by }
    }
}

private struct FocusableWhen: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content } else { content.focusable(false) }
    }
}

/// Text that gets bolder when selected without getting wider: it always takes the bolder weight's width, so
/// segments, chips and rows don't shift as their state changes.
struct SteadyText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let selectedWeight: Font.Weight
    let isSelected: Bool
    /// True for someone's own text, such as a category name, which is shown as is rather than looked up.
    var verbatim = false

    init(_ text: String, size: CGFloat, weight: Font.Weight, selectedWeight: Font.Weight, isSelected: Bool, verbatim: Bool = false) {
        self.text = text
        self.size = size
        self.weight = weight
        self.selectedWeight = selectedWeight
        self.isSelected = isSelected
        self.verbatim = verbatim
    }

    private var label: Text { verbatim ? Text(verbatim: text) : Text(LocalizedStringKey(text)) }

    var body: some View {
        label.dmFont(size: size, weight: selectedWeight).hidden()
            .overlay { label.dmFont(size: size, weight: isSelected ? selectedWeight : weight) }
            .lineLimit(1)
    }
}

/// The search field, with ⌘F shown inside. The cursor alone says it's active.
struct SearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    @Environment(\.colorSchemeContrast) private var contrast
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 6) {
            DimeIcon("magnifyingglass", size: 14).foregroundStyle(DM.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .dmText(.body)
                .focused(focus)
            if text.isEmpty {
                Text("⌘F").dmText(.detail).foregroundStyle(DM.secondary)
            } else {
                Button { text = "" } label: {
                    DimeIcon("xmark", size: 12).foregroundStyle(DM.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DMFloating.textInset)
        // Gives up width first when the toolbar is tight, down to room for a few letters.
        .frame(minWidth: 110, idealWidth: 168, maxWidth: 168)
        .frame(height: height)
        .background(DM.fill, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: DM.radius, style: .continuous).strokeBorder(focus.wrappedValue ? DM.ink : DM.secondary, lineWidth: 1)
            }
        }
    }
}

/// Search as an icon that opens into the field, for a bar with little room. It stays open while there's text in it or
/// the cursor is there, and grows to the left, so nothing on its right moves.
struct SearchButton: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    @State private var isOpen = false

    var body: some View {
        ZStack(alignment: .trailing) {
            if isOpen || !text.isEmpty {
                SearchField(text: $text, focus: focus)
                    .onAppear { DispatchQueue.main.async { focus.wrappedValue = true } }
                    .onChange(of: focus.wrappedValue) { _, isFocused in if !isFocused, text.isEmpty { isOpen = false } }
            } else {
                IconButton(symbol: "magnifyingglass", help: String(localized: "Search (⌘F)")) { isOpen = true }
                    .accessibilityIdentifier("search")
            }
        }
        .clickProbe("search")
        .animation(DMMotion.hover, value: isOpen)
        .background {
            Button("Find") { if isOpen { focus.wrappedValue = true } else { isOpen = true } }
                .keyboardShortcut("f", modifiers: .command).hidden()
        }
    }
}

/// The bar at the top of every page, level with the traffic lights: a title on the left, controls on the right. It
/// makes room for the traffic lights and the buttons beside them itself when the sidebar is hidden.
struct PageBar<Leading: View, Trailing: View>: View {
    /// The last control is an icon with no fill, so the icon is what lines up with the page's edge.
    var endsInIcon = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @EnvironmentObject private var model: MacModel

    var body: some View {
        HStack(spacing: 8) {
            // Before the period's controls, which are at 1 and would get half of what there is.
            leading.layoutPriority(2)
            // With the space on either side of it, never less than 16.
            Spacer(minLength: 0)
            trailing
        }
        // The title and the last button line up with the text and amounts under them.
        .padding(.leading, model.sidebarVisible ? DM.pageMargin : WindowButtons.start(model) + WindowButtons.width + 8)
        .padding(.trailing, DM.pageMargin - (endsInIcon ? (DM.controlHeight - 16) / 2 : 0))
        .frame(height: DM.topBar)
        .overlay(alignment: .leading) { if !model.sidebarVisible { WindowButtons().padding(.leading, WindowButtons.start(model)) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pageHeader")
    }
}

/// The page's name, as its title.
struct PageTitle: View {
    let title: String

    var body: some View {
        Text(LocalizedStringKey(title)).dmText(.title).foregroundStyle(DM.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

/// A title and subtitle in a `PageBar`, for pages that haven't moved to the new layout.
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    /// Shown instead of `subtitle` when the full one doesn't fit, rather than cutting it off.
    var shortSubtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        PageBar {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).dmText(.heading)
                ViewThatFits(in: .horizontal) {
                    Text(subtitle).fixedSize()
                    Text(shortSubtitle ?? subtitle).lineLimit(1)
                }
                .dmText(.detail).foregroundStyle(DM.secondary)
            }
        } trailing: {
            trailing
        }
    }
}

// MARK: - Form fields

/// The filled box every form field shares: full width, 28 pt, no border. The cursor says which one is
/// being typed in.
struct FieldBox<Content: View>: View {
    var isFocused = false
    @ViewBuilder var content: Content
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dmOnCard) private var onCard
    @Environment(\.colorSchemeContrast) private var contrast
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
        HStack(spacing: 6) { content }
            .dmText(.body)
            .padding(.horizontal, DMFloating.textInset)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(ControlFill(onCard: onCard, isEnabled: isEnabled, isHovered: isHovered || isFocused).colour, in: shape)
            .overlay {
                if contrast == .increased { shape.strokeBorder(isFocused ? DM.ink : DM.secondary, lineWidth: 1) }
            }
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isHovered)
    }
}

/// A text field in a FieldBox.
struct BoxedTextField: View {
    let placeholder: String
    @Binding var text: String
    /// Takes the cursor when it appears, for a sheet that starts with its name.
    var startsFocused = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        FieldBox(isFocused: focused) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                // Once the sheet is up: focus set any earlier is lost.
                .onAppear { if startsFocused { DispatchQueue.main.async { focused = true } } }
                .onSubmit(onSubmit)
        }
    }
}

/// An amount field: the currency's symbol on the side the person's region writes it, the number right-aligned,
/// and nothing but an amount accepted, typed or pasted.
struct AmountField: View {
    @Binding var text: String
    let currencyCode: String
    var allowsNegative = false
    var placeholder = "0"
    /// What the amount is per, after it: "a month".
    var suffix: LocalizedStringKey?
    /// Takes the cursor when it appears, for a sheet that starts with its amount.
    var startsFocused = false
    @FocusState private var focused: Bool

    var body: some View {
        let layout = CurrencyLayout.of(currencyCode)
        let symbol = MoneyText.symbol(for: currencyCode)
        FieldBox(isFocused: focused) {
            if layout.symbolLeads { Text(symbol).foregroundStyle(DM.secondary) }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focused)
                // Once the sheet is up: focus set any earlier is lost.
                .onAppear { if startsFocused { DispatchQueue.main.async { focused = true } } }
            if !layout.symbolLeads { Text(symbol).foregroundStyle(DM.secondary) }
            if let suffix { Text(suffix).foregroundStyle(DM.secondary).fixedSize() }
        }
        .onChange(of: text) { _, typed in
            let clean = AmountInput.sanitized(typed, allowsNegative: allowsNegative)
            if clean != typed { text = clean }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// An amount loses the decimals a newly picked currency doesn't have, as on the iPhone, so what's shown is what's saved.
    func fittingAmount(_ text: Binding<String>, to currencyCode: String, unless isStored: @escaping () -> Bool = { false }) -> some View {
        onChange(of: currencyCode) { _, code in
            guard !isStored(), let typed = AmountInput.parse(text.wrappedValue) else { return }
            let kept = TransactionEditRules.amount(typed: typed, currencyCode: code)
            if kept != typed { text.wrappedValue = kept > 0 ? AmountInput.sanitized(AmountInput.text(for: kept)) : "" }
        }
    }

    /// Keeps only an amount, or a sum such as 86.40/3, in the amount field of a new or edited transaction. `stored`
    /// is the text of an amount already saved.
    func sanitizingSum(_ text: Binding<String>, currencyCode: String, stored: String = "") -> some View {
        onChange(of: text.wrappedValue) { _, typed in
            let clean = AmountSum.sanitized(typed, currencyCode: currencyCode, stored: stored)
            if clean != typed { text.wrappedValue = clean }
        }
        // `fittingAmount` only reads plain numbers.
        .onChange(of: currencyCode) { _, code in
            guard AmountSum.hasOperator(text.wrappedValue) else { return }
            text.wrappedValue = AmountSum.sanitized(text.wrappedValue, currencyCode: code)
        }
    }

    /// Keeps only an amount in `text` as it's typed or pasted, for amount fields drawn their own way.
    /// With a currency, it also drops decimals that currency doesn't have, except in `stored`, the text of an amount
    /// already saved.
    func sanitizingAmount(_ text: Binding<String>, allowsNegative: Bool = false, currencyCode: String? = nil, stored: String = "") -> some View {
        onChange(of: text.wrappedValue) { _, typed in
            var clean = AmountInput.sanitized(typed, allowsNegative: allowsNegative)
            if let currencyCode, clean != stored {
                clean = TransactionEditRules.trimmingDecimals(clean, currencyCode: currencyCode)
            }
            if clean != typed { text.wrappedValue = clean }
        }
    }
}

extension AmountSum {
    /// "= $28.80" beside a sum, why it has no total, or nil for a plain number.
    static func preview(_ text: String, currencyCode: String) -> String? {
        guard hasOperator(text) else { return nil }
        switch total(text, currencyCode: currencyCode) {
        case .success(let total)?: return "= " + MoneyText.string(total, currencyCode: currencyCode)
        case .failure(.divisionByZero)?: return String(localized: "Can't Divide by Zero")
        case .failure(.negative)?: return String(localized: "Total Can't Be Negative")
        case .failure(.tooLarge)?: return String(localized: "Total Is Too Large")
        case nil: return nil
        }
    }
}
