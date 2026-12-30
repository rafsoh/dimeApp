//
//  PeriodControl.swift
//  DimeMac
//
//  The Log's and Insights' period, beside the page's other controls: ‹ December 2026 ›. The arrows step to the period
//  before or after; the period itself opens a panel to switch between days, weeks, months, quarters and years, to jump
//  to any of them, or to pick the first and last day on a calendar, in the same family as the emoji picker. ⌥⌘←, ⌥⌘→
//  and ⌘0 step from the View menu.
//

import SwiftUI

/// The kinds of period side by side where they fit, so changing between them is one click, and the stepper.
struct PeriodControls: View {
    @EnvironmentObject private var model: MacModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Segmented(options: Self.spans.map { ($0, $0.title) }, selection: Binding { model.span } set: { model.show($0) })
                    .fixedSize()
                    .accessibilityIdentifier("periodKinds")
                    .clickProbe("periodKinds")
                PeriodStepper()
            }
            PeriodStepper()
        }
        // Before the space beside it, which would otherwise take half of what's there.
        .layoutPriority(1)
    }

    /// A day and picked dates are in the period's own panel.
    private static let spans: [Span] = [.week, .month, .quarter, .year]
}

struct PeriodStepper: View {
    @EnvironmentObject private var model: MacModel
    @State private var showsPanel = false
    @State private var isHovering = false
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", help: String(localized: "Previous Period") + " (⌥⌘←)") { model.offset -= 1 }
                .accessibilityIdentifier("previousPeriod")
                .clickProbe("previousPeriod")
            label
            IconButton(symbol: "chevron.right", help: String(localized: "Next Period") + " (⌥⌘→)") { model.offset += 1 }
                .disabled(!model.canStepForward)
                .accessibilityIdentifier("nextPeriod")
                .clickProbe("nextPeriod")
        }
        .fixedSize()
    }

    private var label: some View {
        let label = model.stepperLabel(model.interval())
        return Button { showsPanel.toggle() } label: {
            ZStack {
                ForEach(model.stepperSamples, id: \.self) { Text(verbatim: $0).hidden() }
                Text(verbatim: label).foregroundStyle(DM.ink)
            }
            .dmText(.body, .medium)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: height)
            .background(isHovering || showsPanel ? DM.fill : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovering = $0 }
        .animation(DMMotion.hover, value: isHovering)
        .help(String(localized: "Choose a time frame"))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityHint(Text("Choose a time frame"))
        .accessibilityIdentifier("periodButton")
        .clickProbe("periodButton")
        .floatingPanel(isPresented: $showsPanel) {
            PeriodPanel { showsPanel = false }.environmentObject(model)
        }
    }
}

/// The panel: the kinds of period down the side, and the ones to pick from beside them. It's the same size for all of
/// them, so nothing moves when switching.
private struct PeriodPanel: View {
    let onDone: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var span: Span = .month
    @State private var year = Calendar.current.component(.year, from: .now)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                ForEach(Span.allCases, id: \.self) { option in
                    PanelTab(title: option.title, isOn: span == option) { span = option }
                        .clickProbe("span-\(option)")
                }
            }
            .frame(width: 96)
            Rectangle().fill(DMFloating.border).frame(width: 1)
            VStack(spacing: 8) {
                switch span {
                case .day:
                    RangeCalendar(selection: model.span == .day ? days(model.interval()) : nil, picksOneDay: true, calendar: model.calendar) { day in
                        model.span = .day
                        model.offset = model.offset(containing: day.first)
                        onDone()
                    }
                    .id(Span.day)
                case .week: weeks
                case .month: months
                case .quarter: quarters
                case .year: years
                case .custom:
                    RangeCalendar(selection: days(model.span == .custom ? model.interval() : DayRange.initial(calendar: model.calendar).interval(calendar: model.calendar)),
                                  calendar: model.calendar) { days in
                        model.show(days)
                        onDone()
                    }
                    .id(Span.custom)
                }
                if span != .custom {
                    Spacer(minLength: 0)
                    Button(currentTitle) { choose(span, offset: 0) }
                        .buttonStyle(SecondaryButtonStyle())
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(width: RangeCalendar.width, height: 312, alignment: .top)
        }
        .padding(12)
        .fixedSize()
        .background(DMFloating.surface)
        .onAppear {
            span = model.span
            let start = model.interval().start
            year = model.calendar.component(.year, from: model.span == .month ? model.namedMonth(startingAt: start) : start)
        }
    }

    private func days(_ interval: DateInterval) -> DayRange {
        DayRange(interval.start, interval.end.addingTimeInterval(-1), calendar: model.calendar)
    }

    private var currentTitle: String {
        switch span {
        case .day: return String(localized: "Today")
        case .week: return String(localized: "This Week")
        case .month: return String(localized: "This Month")
        case .year: return String(localized: "This Year")
        case .quarter, .custom: return String(localized: "Current Period")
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
        .frame(height: 312 - 16 - DM.controlHeight)
    }

    private var months: some View {
        let calendar = model.calendar
        // The month this period goes by, which can be next month's when months start late.
        let now = model.namedMonth(startingAt: model.interval(.month, offset: 0).start)
        let thisYear = calendar.component(.year, from: now)
        let thisMonth = calendar.component(.month, from: now)
        let names = calendar.shortStandaloneMonthSymbols
        return VStack(spacing: 8) {
            yearStepper(upTo: thisYear)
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

    private func yearStepper(upTo thisYear: Int) -> some View {
        HStack {
            IconButton(symbol: "chevron.left", help: String(localized: "Previous Year")) { year -= 1 }
            Spacer()
            Text(verbatim: String(year)).dmText(.body, .semibold).monospacedDigit()
            Spacer()
            IconButton(symbol: "chevron.right", help: String(localized: "Next Year")) { year += 1 }
                .disabled(year >= thisYear)
        }
    }

    private var quarters: some View {
        let calendar = model.calendar
        let current = model.interval(.quarter, offset: 0).start
        let thisYear = calendar.component(.year, from: current)
        let thisQuarter = (calendar.component(.month, from: current) - 1) / 3
        return VStack(spacing: 8) {
            yearStepper(upTo: thisYear)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 2), spacing: 4) {
                ForEach(0 ..< 4, id: \.self) { quarter in
                    let offset = (year - thisYear) * 4 + quarter - thisQuarter
                    let interval = model.interval(.quarter, offset: offset)
                    PanelCell(title: (interval.start ..< interval.end.addingTimeInterval(-1)).formatted(Date.IntervalFormatStyle().month(.abbreviated)),
                              isOn: model.span == .quarter && model.offset == offset, isCurrent: offset == 0) { choose(.quarter, offset: offset) }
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

/// A kind of period, down the panel's side.
private struct PanelTab: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).dmText(.body, .medium).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(isOn ? DM.ink : DM.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: DM.controlHeight)
                .background(isOn ? DM.selectionOnCard : (isHovering ? DM.hoverOnCard : .clear), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
                Text(verbatim: title).dmText(.body).monospacedDigit()
                Spacer()
                DimeIcon("checkmark", size: 11).foregroundStyle(DM.ink).opacity(isOn ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isOn ? DM.selection : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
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
                .dmFont(size: 13, weight: isCurrent ? .semibold : .regular)
                .foregroundStyle(isOn ? DM.inkReversed : DM.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isOn ? DM.ink : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
