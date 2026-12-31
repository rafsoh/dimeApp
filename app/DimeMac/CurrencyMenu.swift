//
//  CurrencyMenu.swift
//  DimeMac
//
//  Picks a transaction's currency, as the iPhone's editor does: the account's and main currencies and the recent
//  ones first, then every currency, with search and arrow keys. Opens from the currency symbol beside the amount.
//

import SwiftUI

/// The amount's currency symbol as a button: hover shows it can be clicked, and it opens the currency list.
struct CurrencySymbolButton: View {
    @Binding var code: String
    /// Listed first: the account's currency and the main currency.
    let suggested: [String]
    var size: CGFloat = 34
    var weight: Font.Weight = .semibold
    var colour: Color = DM.ink
    /// "USD" with a chevron, as a control of its own, rather than the symbol beside an amount.
    var showsCode = false
    @State private var showsList = false
    @State private var isHovering = false
    @DMMetric private var codeHeight = DM.controlHeight

    var body: some View {
        Button { showsList = true } label: {
            Group {
                if showsCode {
                    HStack(spacing: 6) {
                        Text(verbatim: code).dmText(.body, .medium)
                        DimeIcon("chevron.down", size: 12)
                    }
                    .foregroundStyle(isHovering || showsList ? DM.ink : DM.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: codeHeight)
                } else {
                    Text(MoneyText.symbol(for: code))
                        .dmFont(size: size, weight: weight)
                        .foregroundStyle(colour)
                }
            }
            // Around the symbol without moving it: an amount reads "$14.45", with no gap.
            .background {
                RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
                    .fill((isHovering || showsList) ? DM.selection : .clear)
                    .padding(.horizontal, showsCode ? 0 : -4)
            }
            .contentShape(Rectangle().inset(by: showsCode ? 0 : -4))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(String(localized: "Change Currency (⇧⌘C)"))
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .accessibilityIdentifier("currency")
        .accessibilityLabel(Text("Currency, \(Locale.current.localizedString(forCurrencyCode: code) ?? code)"))
        .floatingPanel(isPresented: $showsList) {
            CurrencyList(selection: code, suggested: suggested) { picked in
                code = picked
                showsList = false
            } onCancel: {
                showsList = false
            }
        }
    }
}

/// A currency as a field in a sheet: its name and code, opening the same list.
struct CurrencyField: View {
    @Binding var code: String
    let suggested: [String]
    @State private var showsList = false

    var body: some View {
        let name = Locale.current.localizedString(forCurrencyCode: code) ?? code
        Button { showsList.toggle() } label: {
            FieldBox(isFocused: showsList) {
                Text(verbatim: "\(name) (\(code))").foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 4)
                DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Currency, \(name)"))
        .accessibilityIdentifier("currencyField")
        .clickProbe("currencyField")
        .floatingPanel(isPresented: $showsList) {
            CurrencyList(selection: code, suggested: suggested) { picked in
                showsList = false
                code = picked.uppercased()
            } onCancel: {
                showsList = false
            }
        }
    }
}

struct CurrencyList: View {
    let selection: String
    let suggested: [String]
    let onPick: (String) -> Void
    let onCancel: () -> Void
    @State private var query = ""
    @State private var highlighted: String?
    @FocusState private var searchFocused: Bool

    private struct Row: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    private var sections: [(title: String, rows: [Row])] {
        let all = Currency.allCurrencies.map { Row(code: $0.code, name: $0.name.isEmpty ? $0.code : $0.name) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            let recent = CurrencyPreferences.recentCurrencies(in: dimeDefaults)
            let codes = CurrencySearch.matches(trimmed, in: all.map { ($0.code, $0.name, MoneyText.symbol(for: $0.code)) },
                                               preferred: suggested + recent)
            let byCode = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
            return [(String(localized: "Results"), codes.compactMap { byCode[$0] })]
        }
        let recent = CurrencyPreferences.recentCurrencies(in: dimeDefaults)
        var top: [String] = []
        for code in [selection] + suggested + recent where !top.contains(code.uppercased()) { top.append(code.uppercased()) }
        let byCode = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let topRows = top.compactMap { byCode[$0] ?? Row(code: $0, name: Locale.current.localizedString(forCurrencyCode: $0) ?? $0) }
        let rest = all.filter { !top.contains($0.code) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return [(String(localized: "Suggested"), topRows), (String(localized: "All Currencies"), rest)]
    }

    /// What Return picks: the first match, unless the arrows or the pointer moved to another one that's listed.
    private func active(in codes: [String]) -> String? {
        if let highlighted, codes.contains(highlighted) { return highlighted }
        return query.isEmpty ? nil : codes.first
    }

    var body: some View {
        let sections = sections
        let flat = sections.flatMap { $0.rows.map(\.code) }
        let active = self.active(in: flat)
        ScrollViewReader { scroller in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    DimeIcon("magnifyingglass", size: 13).foregroundStyle(DM.secondary)
                    TextField("Search", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        // Worked out now, not when the field was last drawn: that can be before the search changed.
                        .onSubmit {
                            let codes = self.sections.flatMap { $0.rows.map(\.code) }
                            if let code = self.active(in: codes) ?? codes.first { onPick(code) }
                        }
                }
                .dmText(.body)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(DM.track, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .padding(10)
                Rectangle().fill(DM.line).frame(height: 1)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if flat.isEmpty {
                            Text("No Currency Found").dmText(.body).foregroundStyle(DM.secondary)
                                .frame(maxWidth: .infinity).padding(.top, 30)
                        }
                        ForEach(sections.indices, id: \.self) { index in
                            let section = sections[index]
                            if !section.rows.isEmpty {
                                Text(section.title)
                                    .dmText(.detail, .semibold)
                                    .foregroundStyle(DM.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.top, 8)
                                    .padding(.bottom, 4)
                                ForEach(section.rows) { row in
                                    rowView(row, isActive: active == row.code).id(row.code)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                DispatchQueue.main.async {
                    guard !flat.isEmpty else { return }
                    let current = active.flatMap { flat.firstIndex(of: $0) }
                    let next = current.map { min(max($0 + (press.key == .upArrow ? -1 : 1), 0), flat.count - 1) } ?? 0
                    highlighted = flat[next]
                    scroller.scrollTo(flat[next])
                }
                return .handled
            }
            .onAppear {
                DispatchQueue.main.async {
                    searchFocused = true
                    highlighted = selection
                }
            }
        }
        .frame(width: 300, height: 340)
        .background(DMFloating.surface)
        .onChange(of: query) { highlighted = nil }
        .onExitCommand(perform: onCancel)
    }

    private func rowView(_ row: Row, isActive: Bool) -> some View {
        Button { onPick(row.code) } label: {
            HStack(spacing: 10) {
                Text(row.code).dmText(.detail, .semibold).foregroundStyle(DM.secondary).monospaced()
                    .frame(width: 36, alignment: .leading)
                Text(row.name).dmText(.body).foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 8)
                // One slot whether or not it's checked, so names line up.
                DimeIcon("checkmark", size: 11).foregroundStyle(DM.ink).opacity(row.code == selection ? 1 : 0).frame(width: 12)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isActive ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { highlighted = row.code } }
        .accessibilityIdentifier("currency-\(row.code)")
        .clickProbe("currency-\(row.code)")
        .accessibilityAddTraits(row.code == selection ? .isSelected : [])
    }
}
