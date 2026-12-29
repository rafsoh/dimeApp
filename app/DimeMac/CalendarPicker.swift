//
//  CalendarPicker.swift
//  DimeMac
//
//  Dime's own calendar and time, on the same surface as its menus: Today and Yesterday, a month of even cells, and a
//  time to type. Arrows move by a day or a week, Page Up and Page Down by a month, and Return or Esc closes it.
//

import SwiftUI

struct DateField: View {
    @Binding var date: Date
    /// The first and last days that can be picked.
    var earliest: Date?
    var latest: Date?
    /// Off for a day alone, such as a goal's deadline.
    var showsTime = true
    /// What the field says, if not the date and time.
    var title: String?
    @State private var showsPicker = false

    var body: some View {
        Button { showsPicker.toggle() } label: {
            FieldBox(isFocused: showsPicker) {
                Text(label).foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 4)
                DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("date")
        .accessibilityValue(label)
        .floatingPanel(isPresented: $showsPicker) {
            CalendarPicker(date: date, earliest: earliest, latest: latest, showsTime: showsTime,
                           onChange: { date = $0 }, onDone: { showsPicker = false })
        }
    }

    private var label: String { title ?? Self.text(for: date) }

    /// "Today, 7:40 PM", for the field and for a chip that opens the same calendar.
    static func text(for date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return String(localized: "Today, \(time)") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday, \(time)") }
        // Another year is named, or last January would read as this one.
        let style: Date.FormatStyle = calendar.isDate(date, equalTo: .now, toGranularity: .year)
            ? .dateTime.weekday(.abbreviated).month(.abbreviated).day()
            : .dateTime.day().month(.abbreviated).year()
        return "\(date.formatted(style)), \(time)"
    }
}

struct CalendarPicker: View {
    let earliest: Date?
    let latest: Date?
    let showsTime: Bool
    let onChange: (Date) -> Void
    let onDone: () -> Void
    @State private var date: Date
    @State private var month: Date
    @State private var timeText: String
    @State private var hovered: Date?
    @FocusState private var focus: Field?

    private enum Field { case days, time }

    private static let cell: CGFloat = 32

    init(date: Date, earliest: Date? = nil, latest: Date? = nil, showsTime: Bool = true,
         onChange: @escaping (Date) -> Void, onDone: @escaping () -> Void) {
        self.earliest = earliest
        self.latest = latest
        self.showsTime = showsTime
        self.onChange = onChange
        self.onDone = onDone
        _date = State(initialValue: date)
        _month = State(initialValue: date)
        _timeText = State(initialValue: date.formatted(date: .omitted, time: .shortened))
    }

    private var calendar: Calendar {
        var calendar = Calendar.current
        let first = dimeDefaults?.integer(forKey: "firstWeekday") ?? 0
        if (1...7).contains(first) { calendar.firstWeekday = first }
        return calendar
    }

    var body: some View {
        let calendar = calendar
        let days = MonthGrid.days(covering: month, calendar: calendar)
        VStack(spacing: 8) {
            if showsTime {
                HStack(spacing: 4) {
                    shortcut("Today", daysAgo: 0)
                    shortcut("Yesterday", daysAgo: 1)
                }
            }
            HStack(spacing: 0) {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .dmText(.body, .semibold).foregroundStyle(DM.ink)
                    .padding(.leading, 8)
                Spacer()
                IconButton(symbol: "chevron.left", help: String(localized: "Previous Month")) { showMonth(-1) }
                    .disabled(!canShowMonth(-1))
                IconButton(symbol: "chevron.right", help: String(localized: "Next Month")) { showMonth(1) }
                    .disabled(!canShowMonth(1))
            }
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let index = (calendar.firstWeekday - 1 + column) % 7
                        Text(calendar.veryShortStandaloneWeekdaySymbols[index])
                            .dmText(.detail).foregroundStyle(DM.secondary)
                            .frame(width: Self.cell, height: 20)
                            .accessibilityLabel(calendar.standaloneWeekdaySymbols[index])
                    }
                }
                ForEach(0..<6, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(days.dropFirst(week * 7).prefix(7), id: \.self) { day in cell(day, calendar: calendar) }
                    }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .days)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .pageUp, .pageDown, .return]) { press in
                // Not during the view update that delivers the key.
                DispatchQueue.main.async { handle(press.key) }
                return .handled
            }
            if showsTime {
                Rectangle().fill(DMFloating.border).frame(height: 1)
                HStack {
                    Text("Time").dmText(.body).foregroundStyle(DM.secondary).padding(.leading, 8)
                    Spacer()
                    TextField("Time", text: $timeText)
                        .textFieldStyle(.plain)
                        .dmText(.body).monospacedDigit()
                        .multilineTextAlignment(.center)
                        .focused($focus, equals: .time)
                        .onSubmit { if commitTime() { onDone() } }
                        .frame(width: 84, height: 28)
                        .background(DMFloating.highlight, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
                            .strokeBorder(focus == .time ? DM.ink.opacity(0.55) : .clear, lineWidth: 1))
                        .accessibilityIdentifier("time")
                }
            }
        }
        .padding(12)
        .frame(width: 7 * Self.cell + 24)
        .onAppear { DispatchQueue.main.async { focus = .days } }
        // Clicking elsewhere or closing keeps a time that was typed, and puts back one that isn't a time.
        .onChange(of: focus) { old, _ in if old == .time { commitTime() } }
        .onChange(of: timeText) { _, text in
            if focus == .time, let time = TimeInput.parse(text) { set(hour: time.hour, minute: time.minute) }
        }
    }

    private func cell(_ day: Date, calendar: Calendar) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: date)
        let isToday = calendar.isDateInToday(day)
        let isInMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isAllowed = isInRange(day)
        return Button { pick(day) } label: {
            Text(day.formatted(.dateTime.day()))
                .dmFont(size: 13, weight: isSelected || isToday ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(isSelected ? DM.inkReversed : (isInMonth && isAllowed ? DM.ink : DM.tertiary))
                .frame(width: 28, height: 28)
                .background(isSelected ? DM.ink : (hovered == day && isAllowed ? DMFloating.highlight : .clear),
                            in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
                    .strokeBorder(isToday && !isSelected ? DM.tertiary : .clear, lineWidth: 1))
                .frame(width: Self.cell, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!isAllowed)
        .onHover { hovered = $0 ? day : (hovered == day ? nil : hovered) }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shortcut(_ title: LocalizedStringKey, daysAgo: Int) -> some View {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        let isOn = calendar.isDate(date, inSameDayAs: day)
        return Button { pick(day) } label: {
            Text(title).dmText(.body, .medium).foregroundStyle(isOn ? DM.ink : DM.secondary)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(isOn ? DMFloating.highlight : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pick(_ day: Date) {
        var picked = MonthGrid.date(on: day, at: date, calendar: calendar)
        // The arrow keys stop at the first and last days that can be picked.
        if let earliest, calendar.compare(picked, to: earliest, toGranularity: .day) == .orderedAscending { picked = earliest }
        if let latest, picked > latest { picked = latest }
        date = picked
        month = date
        onChange(date)
    }

    private func isInRange(_ day: Date) -> Bool {
        if let earliest, calendar.compare(day, to: earliest, toGranularity: .day) == .orderedAscending { return false }
        if let latest, calendar.compare(day, to: latest, toGranularity: .day) == .orderedDescending { return false }
        return true
    }

    /// Whether the month before or after has a day that can be picked.
    private func canShowMonth(_ step: Int) -> Bool {
        guard let target = calendar.date(byAdding: .month, value: step, to: month) else { return false }
        if step < 0, let earliest { return calendar.compare(target, to: earliest, toGranularity: .month) != .orderedAscending }
        if step > 0, let latest { return calendar.compare(target, to: latest, toGranularity: .month) != .orderedDescending }
        return true
    }

    private func showMonth(_ step: Int) {
        month = calendar.date(byAdding: .month, value: step, to: month) ?? month
    }

    private func handle(_ key: KeyEquivalent) {
        func move(_ component: Calendar.Component, _ value: Int) {
            if let day = calendar.date(byAdding: component, value: value, to: date) { pick(day) }
        }
        switch key {
        case .leftArrow: move(.day, isRightToLeft ? 1 : -1)
        case .rightArrow: move(.day, isRightToLeft ? -1 : 1)
        case .upArrow: move(.day, -7)
        case .downArrow: move(.day, 7)
        case .pageUp: move(.month, -1)
        case .pageDown: move(.month, 1)
        default: onDone()
        }
    }

    private var isRightToLeft: Bool { NSApp.userInterfaceLayoutDirection == .rightToLeft }

    private func set(hour: Int, minute: Int) {
        // The same minute keeps its seconds, which order transactions logged close together.
        guard calendar.component(.hour, from: date) != hour || calendar.component(.minute, from: date) != minute,
              let changed = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) else { return }
        date = changed
        onChange(changed)
    }

    /// Whether the text is a time. Either way the field then shows the time that's set.
    @discardableResult private func commitTime() -> Bool {
        let time = TimeInput.parse(timeText)
        if let time { set(hour: time.hour, minute: time.minute) }
        timeText = date.formatted(date: .omitted, time: .shortened)
        return time != nil
    }
}
