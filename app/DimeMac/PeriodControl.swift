//
//  PeriodControl.swift
//  DimeMac
//
//  The Log's and Insights' period: "December 2026" between ‹ and ›, on one line at any width. Clicking the name
//  opens a panel to switch between weeks, months and years and to jump to any of them, in the same family as the
//  emoji picker. It replaces the separate Week, Month and Year switch.
//

import SwiftUI

struct PeriodControl: View {
    @EnvironmentObject private var model: MacModel
    @State private var showsPanel = false
    @State private var isHovering = false

    var body: some View {
        let interval = model.interval()
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", help: String(localized: "Previous Period (⌘[)")) { model.offset -= 1 }
                .accessibilityIdentifier("previousPeriod")
                .clickProbe("previousPeriod")
            Button { showsPanel.toggle() } label: {
                HStack(spacing: 5) {
                    // As wide as the widest week, month or year label, in this language, so switching periods or
                    // clicking through months never moves the arrows or anything else in the bar.
                    ZStack(alignment: .center) {
                        ForEach(model.periodLabelSamples, id: \.self) { sample in
                            Text(sample).hidden()
                        }
                        Text(model.periodLabel(interval))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("periodLabel")
                    DimeIcon("chevron.down", size: 10).foregroundStyle(DM.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background((isHovering || showsPanel) ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help(String(localized: "Choose a week, month or year"))
            .accessibilityLabel(Text(model.periodLabel(interval)))
            .accessibilityHint(Text("Choose a week, month or year"))
            .accessibilityIdentifier("periodButton")
            .clickProbe("periodButton")
            .popover(isPresented: $showsPanel, arrowEdge: .bottom) {
                PeriodPanel { showsPanel = false }
                    .environmentObject(model)
            }
            IconButton(symbol: "chevron.right", help: String(localized: "Next Period (⌘])")) { model.offset += 1 }
                .accessibilityIdentifier("nextPeriod")
                .clickProbe("nextPeriod")
                .disabled(model.offset >= 0)
                .opacity(model.offset >= 0 ? 0.35 : 1)
        }
        .fixedSize()
    }
}

/// The panel: Week, Month or Year, then the periods to pick from, newest where the eye lands first.
private struct PeriodPanel: View {
    let onDone: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var span: Span = .month
    @State private var year = Calendar.current.component(.year, from: .now)

    var body: some View {
        VStack(spacing: 12) {
            Segmented(options: Span.allCases.map { ($0, $0.title) }, selection: $span, fills: true)
            switch span {
            case .week: weeks
            case .month: months
            case .year: years
            }
            Button(currentTitle) { choose(span, offset: 0) }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(12)
        .frame(width: 272)
        .background(DM.background)
        .onAppear {
            span = model.span
            year = model.calendar.component(.year, from: model.interval().start)
        }
    }

    private var currentTitle: String {
        switch span {
        case .week: return String(localized: "This Week")
        case .month: return String(localized: "This Month")
        case .year: return String(localized: "This Year")
        }
    }

    /// The last twelve weeks, this one first.
    private var weeks: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                ForEach(0 ..< 12, id: \.self) { back in
                    let interval = model.interval(.week, offset: -back)
                    PanelRow(title: weekLabel(interval), isOn: model.span == .week && model.offset == -back) {
                        choose(.week, offset: -back)
                    }
                }
            }
        }
        .frame(height: 200)
    }

    private var months: some View {
        let calendar = model.calendar
        let now = Date.now
        let thisYear = calendar.component(.year, from: now)
        let thisMonth = calendar.component(.month, from: now)
        let names = calendar.shortStandaloneMonthSymbols
        return VStack(spacing: 8) {
            HStack {
                IconButton(symbol: "chevron.left", help: String(localized: "Previous Year")) { year -= 1 }
                Spacer()
                Text(verbatim: String(year)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Spacer()
                IconButton(symbol: "chevron.right", help: String(localized: "Next Year")) { year += 1 }
                    .disabled(year >= thisYear)
                    .opacity(year >= thisYear ? 0.35 : 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(1 ... 12, id: \.self) { month in
                    let offset = (year - thisYear) * 12 + (month - thisMonth)
                    PanelCell(title: names[month - 1], isOn: model.span == .month && model.offset == offset,
                              isCurrent: offset == 0) { choose(.month, offset: offset) }
                        .disabled(offset > 0)
                        .opacity(offset > 0 ? 0.35 : 1)
                }
            }
        }
    }

    private var years: some View {
        let thisYear = model.calendar.component(.year, from: .now)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach((0 ..< 9).reversed(), id: \.self) { back in
                PanelCell(title: String(thisYear - back), isOn: model.span == .year && model.offset == -back,
                          isCurrent: back == 0) { choose(.year, offset: -back) }
            }
        }
    }

    private func weekLabel(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        let sameMonth = model.calendar.isDate(interval.start, equalTo: end, toGranularity: .month)
        let start = interval.start.formatted(.dateTime.month(.abbreviated).day())
        let finish = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
        return "\(start) – \(finish)"
    }

    private func choose(_ span: Span, offset: Int) {
        model.span = span
        model.offset = offset
        onDone()
    }
}

/// A row in the week list: the selected one filled, today's marked by weight.
private struct PanelRow: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(verbatim: title).font(.system(size: 13)).monospacedDigit()
                Spacer()
                DimeIcon("checkmark", size: 11).foregroundStyle(DM.ink).opacity(isOn ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isOn ? DM.selection : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A month or year in the grid: even cells, the chosen one filled in ink, the current one in bold.
private struct PanelCell: View {
    let title: String
    let isOn: Bool
    let isCurrent: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isOn ? DM.inkReversed : DM.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isOn ? DM.ink : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
