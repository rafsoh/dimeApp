//
//  RangeCalendar.swift
//  DimeMac
//
//  The calendar in the period panel. A click on the first day and another on the last picks the days between them,
//  in either order, and pointing shows what the second click would give. For a single day, one click picks it. Arrows,
//  Page Up, Page Down and Return do the same from the keyboard, as in the date picker.
//

import SwiftUI

struct RangeCalendar: View {
    /// What's on screen now, or nil when that's another kind of period.
    let selection: DayRange?
    var picksOneDay = false
    let calendar: Calendar
    let onPick: (DayRange) -> Void

    /// The first of the two days, once it's been clicked.
    @State private var first: Date?
    @State private var hovered: Date?
    /// Where the arrow keys are. Shown once they've been used.
    @State private var cursor: Date
    @State private var usesKeys = false
    @State private var month: Date
    @FocusState private var isFocused: Bool

    static let cell: CGFloat = 32
    static let width = 7 * cell

    init(selection: DayRange?, picksOneDay: Bool = false, calendar: Calendar, onPick: @escaping (DayRange) -> Void) {
        self.selection = selection
        self.picksOneDay = picksOneDay
        self.calendar = calendar
        self.onPick = onPick
        let start = selection?.last ?? calendar.startOfDay(for: .now)
        _cursor = State(initialValue: start)
        _month = State(initialValue: start)
    }

    /// The days drawn as picked: those between the first click and the pointer, or what's on screen now.
    private var shown: DayRange? {
        guard let first else { return selection }
        let other = usesKeys ? cursor : hovered.flatMap { isAllowed($0) ? $0 : nil } ?? first
        return DayRange(first, other, calendar: calendar)
    }

    var body: some View {
        let days = MonthGrid.days(covering: month, calendar: calendar)
        let shown = shown
        VStack(spacing: 8) {
            if !picksOneDay {
                HStack(spacing: 8) {
                    end("From", day: shown?.first, isNext: first == nil)
                    end("To", day: first != nil && shown?.first == shown?.last ? nil : shown?.last, isNext: first != nil)
                }
            }
            HStack(spacing: 0) {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .dmText(.body, .semibold).foregroundStyle(DM.ink).lineLimit(1)
                    .padding(.leading, 8)
                Spacer()
                IconButton(symbol: "chevron.left", help: String(localized: "Previous Month")) { showMonth(-1) }
                    .clickProbe("calendarBack")
                IconButton(symbol: "chevron.right", help: String(localized: "Next Month")) { showMonth(1) }
                    .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month) || month > .now)
            }
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(0 ..< 7, id: \.self) { column in
                        let index = (calendar.firstWeekday - 1 + column) % 7
                        Text(calendar.veryShortStandaloneWeekdaySymbols[index])
                            .dmText(.detail).foregroundStyle(DM.secondary)
                            .frame(width: Self.cell, height: 20)
                            .accessibilityLabel(calendar.standaloneWeekdaySymbols[index])
                    }
                }
                ForEach(0 ..< 6, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days.dropFirst(week * 7).prefix(7), id: \.self) { day in cell(day, shown: shown) }
                    }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .pageUp, .pageDown, .return, .space]) { press in
                // Not during the view update that delivers the key.
                DispatchQueue.main.async { handle(press.key) }
                return .handled
            }
        }
        .frame(width: Self.width)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
    }

    /// The first or last day, with the one the next click picks filled in.
    private func end(_ title: LocalizedStringKey, day: Date?, isNext: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).dmText(.detail).foregroundStyle(DM.secondary)
            Text(verbatim: day.map(text) ?? "—").dmText(.body, .medium).foregroundStyle(day == nil ? DM.tertiary : DM.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isNext ? DMFloating.highlight : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DM.radius, style: .continuous).strokeBorder(isNext ? .clear : DMFloating.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func text(_ day: Date) -> String {
        day.formatted(calendar.isDate(day, equalTo: .now, toGranularity: .year)
            ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    private func cell(_ day: Date, shown: DayRange?) -> some View {
        let isFirst = shown?.first == day
        let isLast = shown?.last == day
        let isEnd = isFirst || isLast
        let isBetween = shown.map { $0.first <= day && day <= $0.last && $0.first != $0.last } ?? false
        let isToday = calendar.isDateInToday(day)
        let isAllowed = isAllowed(day)
        let isInMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        return Button { pick(day) } label: {
            Text(day.formatted(.dateTime.day()))
                .dmFont(size: 13, weight: isEnd || isToday ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(isEnd ? DM.inkReversed : (isInMonth && isAllowed ? DM.ink : DM.tertiary))
                .frame(width: 28, height: 28)
                .background(isEnd ? DM.ink : (!isBetween && isAllowed && hovered == day ? DMFloating.highlight : .clear),
                            in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
                    .strokeBorder((isToday || (usesKeys && cursor == day)) && !isEnd ? DM.tertiary : .clear, lineWidth: 1))
                .frame(width: Self.cell, height: 30)
                // One band from the first day to the last, starting and ending under their squares.
                .background {
                    if isBetween {
                        Rectangle().fill(DMFloating.highlight).frame(height: 28)
                            .padding(.leading, isFirst ? Self.cell / 2 : 0)
                            .padding(.trailing, isLast ? Self.cell / 2 : 0)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!isAllowed)
        .onHover { inside in
            if inside {
                hovered = day
                usesKeys = false
            } else if hovered == day {
                hovered = nil
            }
        }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isEnd || isBetween ? .isSelected : [])
        .clickProbe(isInMonth ? "day-\(calendar.component(.day, from: day))" : "dayOutside")
    }

    /// Nothing is logged after today.
    private func isAllowed(_ day: Date) -> Bool { day <= .now }

    private func pick(_ day: Date) {
        cursor = day
        if picksOneDay {
            onPick(DayRange(day, day, calendar: calendar))
        } else if let start = first {
            first = nil
            onPick(DayRange(start, day, calendar: calendar))
        } else {
            first = day
        }
    }

    private func showMonth(_ step: Int) {
        month = calendar.date(byAdding: .month, value: step, to: month) ?? month
    }

    private func handle(_ key: KeyEquivalent) {
        let forward = NSApp.userInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        func move(_ component: Calendar.Component, _ value: Int) {
            guard let day = calendar.date(byAdding: component, value: value, to: cursor) else { return }
            usesKeys = true
            cursor = min(day, calendar.startOfDay(for: .now))
            month = cursor
        }
        switch key {
        case .leftArrow: move(.day, -forward)
        case .rightArrow: move(.day, forward)
        case .upArrow: move(.day, -7)
        case .downArrow: move(.day, 7)
        case .pageUp: move(.month, -1)
        case .pageDown: move(.month, 1)
        default: pick(cursor)
        }
    }
}
