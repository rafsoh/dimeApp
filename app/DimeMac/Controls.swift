//
//  Controls.swift
//  DimeMac
//
//  Buttons, segmented controls and fields, drawn to the Mac design's spec rather than the system's accent colour.
//

import SwiftUI

/// The black button: New, Add Expense, and the first action of an empty state.
///
/// Disabled, it isn't the black button faded: it steps back to a quiet grey fill with dimmed text, so it sits behind
/// Cancel rather than shouting over it, and fades to black without changing size once it can be pressed.
struct PrimaryButtonStyle: ButtonStyle {
    /// Onboarding's wider buttons.
    var wide = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? DM.inkReversed : DM.secondary.opacity(contrast == .increased ? 1 : 0.7))
            .padding(.horizontal, wide ? 16 : 12)
            .frame(height: 28)
            .background(isEnabled ? DM.ink.opacity(configuration.isPressed ? 0.8 : 1) : DM.track,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                if !isEnabled && contrast == .increased {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DM.controlBorder, lineWidth: 1)
                }
            }
            .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// A white bordered button: Import, Duplicate, Cancel.
struct SecondaryButtonStyle: ButtonStyle {
    var destructive = false
    /// The same 28 pt as the black button, so a Cancel and its default action line up wherever they sit together.
    var height: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(isEnabled ? (destructive ? DM.over : DM.ink) : DM.secondary.opacity(0.7))
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(isEnabled ? (configuration.isPressed ? DM.selection : DM.control) : DM.background,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isEnabled ? DM.controlBorder : DM.line, lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// A toolbar icon button: 28 by 28, grey on hover, filled when on.
struct IconButton: View {
    let symbol: String
    let help: String
    var isOn = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            DimeIcon(symbol, size: 16)
                .foregroundStyle(isOn ? DM.ink : DM.secondary)
                .frame(width: 28, height: 28)
                .background((isOn || isHovered) ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovered = $0 }
    }
}

/// The segmented control: a grey track with the selected segment raised in white.
struct Segmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    /// Stretches to the width it's given, with equal segments, to line up with full-width fields below it.
    var fills = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.0 == selection
                Button {
                    selection = option.0
                } label: {
                    SteadyText(option.1, size: 12.5, weight: .regular, selectedWeight: .medium, isSelected: isOn)
                        .foregroundStyle(isOn ? DM.ink : DM.secondary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: 24)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DM.control)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(DM.track, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        label.font(.system(size: size, weight: selectedWeight)).hidden()
            .overlay { label.font(.system(size: size, weight: isSelected ? selectedWeight : weight)) }
            .lineLimit(1)
    }
}

/// The search field, with ⌘F shown inside.
struct SearchField: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            DimeIcon("magnifyingglass", size: 14).foregroundStyle(DM.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focus)
            if text.isEmpty {
                Text("⌘F").font(.system(size: 11)).foregroundStyle(DM.secondary)
                    .padding(.horizontal, 4).frame(height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DM.controlBorder, lineWidth: 0.5))
            } else {
                Button { text = "" } label: {
                    DimeIcon("xmark", size: 12).foregroundStyle(DM.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        // Gives up width first when the toolbar is tight, down to room for a few letters.
        .frame(minWidth: 110, idealWidth: 168, maxWidth: 168)
        .frame(height: 28)
        .background(DM.track, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// A page's title row: title and subtitle on the left, controls on the right, level with the traffic lights.
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    /// Shown instead of `subtitle` when the full one doesn't fit, rather than cutting it off.
    var shortSubtitle: String?
    @ViewBuilder var trailing: Trailing

    init(title: String, subtitle: String, shortSubtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.shortSubtitle = shortSubtitle
        self.trailing = trailing()
    }

    @EnvironmentObject private var model: MacModel

    /// With the sidebar hidden, the title starts after the traffic lights and the Show Sidebar button; in full
    /// screen, where the traffic lights aren't in the window, only after the button.
    private var leadingInset: CGFloat {
        guard !model.sidebarVisible else { return 20 }
        return model.isFullScreen ? 14 + 28 + 10 : 88 + 28 + 10
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold))
                // Left out when empty, so the title alone is centred.
                if !subtitle.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(subtitle).fixedSize()
                        Text(shortSubtitle ?? subtitle).lineLimit(1)
                    }
                    .font(.system(size: 11.5)).foregroundStyle(DM.secondary)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 16)
            trailing
        }
        .padding(.leading, leadingInset)
        .padding(.trailing, 14)
        .frame(height: 52)
        .overlay(alignment: .leading) {
            ShowSidebarButton()
                .padding(.leading, model.isFullScreen ? 14 : 88)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pageHeader")
    }
}

/// The ‹ Dec 6 – 12 › stepper beside the period control.
struct PeriodStepper: View {
    let label: String
    let back: () -> Void
    let forward: () -> Void
    var canGoForward = true

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", help: "Previous", action: back)
            Text(label).font(.system(size: 13, weight: .medium)).monospacedDigit().frame(minWidth: 86)
            IconButton(symbol: "chevron.right", help: "Next", action: forward).disabled(!canGoForward).opacity(canGoForward ? 1 : 0.35)
        }
    }
}

// MARK: - Form fields

/// The outlined box every form field shares: full width, 28 pt, 1 pt border, 6 pt corners.
struct FieldBox<Content: View>: View {
    var isFocused = false
    var fill: Color = DM.control
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) { content }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isFocused ? DM.ink.opacity(0.55) : DM.controlBorder, lineWidth: 1))
    }
}

/// A text field in a FieldBox, with a darker border while typing.
struct BoxedTextField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        FieldBox(isFocused: focused) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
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
    @FocusState private var focused: Bool

    var body: some View {
        let layout = CurrencyLayout.of(currencyCode)
        let symbol = MoneyText.symbol(for: currencyCode)
        // Drawn on the surface it sits on, with just a hairline, so a column of them doesn't read as heavy grey bars.
        FieldBox(isFocused: focused, fill: DM.background) {
            if layout.symbolLeads { Text(symbol).foregroundStyle(DM.secondary) }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focused)
            if !layout.symbolLeads { Text(symbol).foregroundStyle(DM.secondary) }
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

/// A pop-up menu drawn as a FieldBox: the choice on the left, ⌃⌄ on the right.
struct MenuField<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    @State private var anchor: NSView?

    var body: some View {
        Button {
            guard let anchor else { return }
            let entries = options.map { option in
                MenuEntry(title: option.1, isOn: option.0 == selection) { selection = option.0 }
            }
            popUpMenu(entries, below: anchor)
        } label: {
            FieldBox {
                Text(options.first { $0.0 == selection }?.1 ?? "").lineLimit(1).foregroundStyle(DM.ink)
                Spacer(minLength: 4)
                DimeIcon("updown", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchor(view: $anchor))
    }
}

// MARK: - Menus

/// One line of a menu opened with `popUpMenu`.
struct MenuEntry {
    var title: String
    var isOn = false
    var kind: Kind = .item
    var action: () -> Void = {}

    enum Kind { case item, header, separator }

    static let separator = MenuEntry(title: "", kind: .separator)
    static func header(_ title: String) -> MenuEntry { MenuEntry(title: title, kind: .header) }
}

/// The NSView a menu opens under, so it lines up with the left edge of its field or button.
struct MenuAnchor: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { self.view = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class MenuActionTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}

/// Opens a native menu just below `view`, its left edge on the view's, at least as wide as the view.
func popUpMenu(_ entries: [MenuEntry], below view: NSView) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for entry in entries {
        switch entry.kind {
        case .separator:
            menu.addItem(.separator())
        case .header:
            menu.addItem(.sectionHeader(title: entry.title))
        case .item:
            let target = MenuActionTarget(entry.action)
            let item = NSMenuItem(title: entry.title, action: #selector(MenuActionTarget.run), keyEquivalent: "")
            item.target = target
            item.representedObject = target  // a menu item holds its target weakly
            item.state = entry.isOn ? .on : .off
            menu.addItem(item)
        }
    }
    menu.minimumWidth = view.bounds.width
    let y = view.isFlipped ? view.bounds.height + 4 : -4
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: view)
}

/// The Log's filter: one account and one category at most, as a native menu under an icon button.
struct FilterMenu: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var anchor: NSView?

    var body: some View {
        IconButton(symbol: "line.3.horizontal.decrease", help: "Filter", isOn: model.accountFilter != nil || model.categoryFilter != nil) {
            guard let anchor else { return }
            var entries: [MenuEntry] = [.header("Account")]
            entries.append(MenuEntry(title: "All accounts", isOn: model.accountFilter == nil) { model.accountFilter = nil })
            for choice in model.everydayChoices {
                entries.append(MenuEntry(title: choice.name, isOn: model.accountFilter == choice.key) { model.accountFilter = choice.key })
            }
            entries.append(.separator)
            entries.append(.header("Category"))
            entries.append(MenuEntry(title: "All categories", isOn: model.categoryFilter == nil) { model.categoryFilter = nil })
            let categories = data.getAllCategories(income: false) + data.getAllCategories(income: true)
            for category in categories {
                let name = category.wrappedName
                entries.append(MenuEntry(title: "\(category.wrappedEmoji)  \(name)", isOn: model.categoryFilter == name) { model.categoryFilter = name })
            }
            if model.accountFilter != nil || model.categoryFilter != nil {
                entries.append(.separator)
                entries.append(MenuEntry(title: "Clear Filters") {
                    model.accountFilter = nil
                    model.categoryFilter = nil
                })
            }
            popUpMenu(entries, below: anchor)
        }
        .background(MenuAnchor(view: $anchor))
        .clickProbe("filter")
    }
}

/// Insights' account menu: "All accounts" or one account, as a plain text button with a chevron.
struct AccountScopeMenu: View {
    @EnvironmentObject private var model: MacModel
    @State private var anchor: NSView?
    @State private var isHovered = false

    var body: some View {
        Button {
            guard let anchor else { return }
            var entries = [MenuEntry(title: "All accounts", isOn: model.accountFilter == nil) { model.accountFilter = nil }, .separator]
            for choice in model.everydayChoices {
                entries.append(MenuEntry(title: choice.name, isOn: model.accountFilter == choice.key) { model.accountFilter = choice.key })
            }
            popUpMenu(entries, below: anchor)
        } label: {
            HStack(spacing: 5) {
                Text(model.accountFilterName).font(.system(size: 12.5))
                DimeIcon("updown", size: 11).foregroundStyle(DM.secondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(isHovered ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier("accountScope")
        .background(MenuAnchor(view: $anchor))
        .clickProbe("accountScope")
    }
}

/// The date and time as a FieldBox; clicking opens a calendar and a time field.
struct DateField: View {
    @Binding var date: Date
    @State private var showsPicker = false

    var body: some View {
        Button {
            showsPicker = true
        } label: {
            FieldBox(isFocused: showsPicker) {
                Text(label).foregroundStyle(DM.ink)
                Spacer(minLength: 4)
                DimeIcon("updown", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute).datePickerStyle(.field).labelsHidden()
            }
            .padding(12)
        }
    }

    private var label: String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today, \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday, \(time)" }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(time)"
    }
}
