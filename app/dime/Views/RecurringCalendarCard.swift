//
//  RecurringCalendarCard.swift
//  dime
//
//  Insights' Recurring card and its sheet: a calendar of what repeats, drawn for the period picked. Days up close, small
//  months further out. Tapping a day shows what's due on it.
//

import SwiftUI

// MARK: - Card

struct RecurringCalendarCard: View {
    let calendar: RecurringCalendar
    let formatter: InsightsFormatter
    let onSelect: (InsightsRoute) -> Void

    @State private var selected: Date?

    /// The rows under the calendar. A week has room for everything in it.
    private var limit: Int { calendar.layout == .week ? 7 : 3 }

    private var selectedDay: RecurringCalendar.Day? {
        calendar.day(selected).flatMap { $0.payments.isEmpty ? nil : $0 }
    }

    /// A month opens at itself, and any other period at the month that's on now.
    private var route: InsightsRoute {
        calendar.kind == .month ? .recurringMonth(calendar.interval.start) : .recurring
    }

    private var rows: [RecurringPayment] {
        selectedDay?.payments ?? calendar.highlights
    }

    var body: some View {
        InsightsTappableCard {
            onSelect(route)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    heading

                    RecurringPeriodView(calendar: calendar, formatter: formatter, selected: $selected, onSelect: onSelect)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)

                VStack(spacing: 0) {
                    ForEach(rows.prefix(limit)) { payment in
                        RecurringPaymentRow(payment: payment)
                    }
                }
                .padding(.horizontal, 6)

                if let selectedDay, selectedDay.payments.count > limit {
                    Text("\(selectedDay.payments.count - limit) more")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
            }
            .padding(.bottom, 10)
        }
        .onChange(of: calendar.interval) { _ in
            selected = nil
        }
        #if DEBUG
        .onAppear {
            // `-recurringDay` picks the day with the most on it, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-recurringDay") {
                selected = calendar.sections.flatMap(\.days).max { $0.payments.count < $1.payments.count }?.date
            }
        }
        #endif
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let selectedDay {
                    InsightsCardTitle(verbatim: CachedFormatter.date(template: "EEEEdMMM").string(from: selectedDay.date))
                } else {
                    InsightsCardTitle("Recurring")
                }

                Spacer(minLength: 8)

                Group {
                    if let selectedDay {
                        // The date is beside it already, so only while it's near.
                        Text(verbatim: selectedDay.isPast ? "" : selectedDay.payments[0].due)
                    } else if calendar.yearly > 0 {
                        Text("\(formatter.rounded(calendar.yearly))/year")
                    }
                }
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
            }

            RecurringAmountLine(calendar: calendar, day: selectedDay, formatter: formatter)

            if selectedDay == nil {
                ConversionNote(report: calendar.report)
            }
        }
    }
}

/// "$455.97 left this month", or a day's total and how many make it up.
struct RecurringAmountLine: View {
    let calendar: RecurringCalendar
    var day: RecurringCalendar.Day?
    let formatter: InsightsFormatter

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let day {
                if day.hasAmount {
                    amount(day.total)
                }

                if day.payments.count > 1 {
                    caption(Text("\(day.payments.count) transactions"))
                } else {
                    caption(Text(verbatim: day.payments.first?.cadence ?? ""))
                }
            } else if calendar.payments.isEmpty {
                Text("Nothing due")
                    .font(.app(.title2, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
            } else {
                let heading = calendar.heading
                amount(heading.amount)
                caption(Text(verbatim: heading.caption))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func amount(_ value: Double) -> some View {
        InsightsAmountText(amount: value, formatter: formatter, font: .app(.title2, weight: .semibold))
    }

    private func caption(_ text: Text) -> some View {
        text
            .font(.app(.body, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// With nothing that repeats yet: one row that says what would be here, and can be put away for good.
struct RecurringEmptyCard: View {
    static let hiddenKey = "hidesRecurringCalendar"

    let onHide: () -> Void
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 40

    var body: some View {
        InsightsCard {
            HStack(spacing: 12) {
                InsightsSquareTile(side: tile, fill: Color.PrimaryText.opacity(0.07)) {
                    Image(systemName: "repeat")
                        .font(.app(.body, weight: .bold))
                        .foregroundColor(Color.SubtitleText)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Recurring")
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(Color.PrimaryText)

                    Text("See what's due and when")
                        .font(.app(.subheadline))
                        .foregroundColor(Color.SubtitleText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Button {
                    NewExpenseLauncher.open?()
                } label: {
                    Text("Add")
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(Color.PrimaryBackground)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.PrimaryText, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button(action: onHide) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color.SubtitleText)
                        .frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -8)
                .accessibilityLabel(Text("Hide"))
            }
            .padding(12)
        }
    }
}

// MARK: - Periods

/// The calendar itself, as the period calls for: a week, a calendar, small months or years.
struct RecurringPeriodView: View {
    let calendar: RecurringCalendar
    let formatter: InsightsFormatter
    @Binding var selected: Date?
    let onSelect: (InsightsRoute) -> Void

    var body: some View {
        switch calendar.layout {
        case .list:
            EmptyView()
        case .week:
            week
        case .days:
            if let section = calendar.sections.first {
                VStack(spacing: 8) {
                    RecurringWeekdays()

                    RecurringGrid(section: section) { day in
                        tile(day, in: section)
                    }
                }
            }
        case .months:
            // Not a lazy grid: a year's comes up short of its height at first, and shrinks the text above it to fit.
            VStack(spacing: 18) {
                ForEach(Array(stride(from: 0, to: calendar.sections.count, by: 3)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(calendar.sections[start ..< min(start + 3, calendar.sections.count)]) { section in
                            month(section)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }

                        // A last row that isn't full keeps its columns.
                        ForEach(Array(min(calendar.sections.count - start, 3) ..< 3), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        case .years:
            VStack(spacing: 0) {
                ForEach(calendar.sections.reversed()) { year($0) }
            }
        }
    }

    // MARK: Days

    @ViewBuilder
    private var week: some View {
        if let section = calendar.sections.first {
            HStack(alignment: .top, spacing: 6) {
                ForEach(section.days) { day in
                    VStack(spacing: 6) {
                        Text(verbatim: CachedFormatter.date(template: "EEEEE").string(from: day.date))
                            .font(.app(size: 12, weight: .semibold))
                            .foregroundColor(Color.SubtitleText)
                            .accessibilityHidden(true)

                        tile(day, in: section)

                        Text(verbatim: day.hasAmount ? formatter.compact(day.total) : " ")
                            .font(.app(size: 11, weight: .semibold))
                            .foregroundColor(day.isPast && calendar.isCurrent ? Color.SubtitleText : Color.PrimaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .opacity(selected == nil || selected == day.date ? 1 : 0.4)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity)
                }

                // A few days on their own keep the size of a week's.
                ForEach(Array(section.days.count ..< max(7, section.days.count)), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ day: RecurringCalendar.Day, in section: RecurringCalendar.Section) -> some View {
        let face = RecurringDayTile(day: day, label: RecurringCalendar.label(day, in: section), fadesPaid: calendar.isCurrent && selected != day.date)
            .opacity(selected == nil || selected == day.date ? 1 : 0.4)

        if day.payments.isEmpty {
            // Clears the day picked, and otherwise belongs to the card.
            face
                .overlay {
                    if selected != nil {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { select(nil) }
                    }
                }
                .accessibilityHidden(true)
        } else {
            Button {
                select(selected == day.date ? nil : day.date)
            } label: {
                face.contentShape(Rectangle())
            }
            .buttonStyle(InsightsTileButtonStyle())
            .accessibilityLabel(Text(verbatim: spoken(day)))
            .accessibilityAddTraits(selected == day.date ? .isSelected : [])
        }
    }

    private func select(_ date: Date?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeInOut(duration: 0.2)) {
            selected = date
        }
    }

    private func spoken(_ day: RecurringCalendar.Day) -> String {
        let date = CachedFormatter.date(template: "EEEEdMMMM").string(from: day.date)
        let names = day.payments.map(\.name).joined(separator: ", ")
        return [date, names, day.hasAmount ? formatter.string(day.total) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Months and years

    private func month(_ section: RecurringCalendar.Section) -> some View {
        let name = CachedFormatter.date(template: "LLL").string(from: section.name)

        return Button {
            onSelect(.recurringMonth(RecurringCalendar.monthStart(named: section.name)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name)
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)

                    Text(verbatim: section.total > 0 ? formatter.rounded(section.total) : "–")
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)

                RecurringMiniMonth(section: section, fadesPaid: calendar.isCurrent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(InsightsTileButtonStyle())
        .accessibilityLabel(Text(verbatim: "\(name), \(formatter.string(section.total))"))
    }

    private func year(_ section: RecurringCalendar.Section) -> some View {
        Button {
            onSelect(.recurringYear(section.name))
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: CachedFormatter.date(template: "yyyy").string(from: section.name))
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Spacer(minLength: 8)

                InsightsAmountText(amount: section.total, formatter: formatter, font: .app(.body, weight: .medium))

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(InsightsTileButtonStyle())
    }
}

/// A payment as the log shows it, with when it's due. Opens like any other row.
struct RecurringPaymentRow: View {
    let payment: RecurringPayment

    private var transaction: Transaction? {
        guard let object = payment.object,
              let transaction = try? DataController.shared.container.viewContext.existingObject(with: object) as? Transaction,
              !transaction.isGone else { return nil }
        return transaction
    }

    var body: some View {
        if let transaction {
            InsightsLogRow(transaction: transaction, subtitle: payment.subtitle)
        }
    }
}

// MARK: - Sheet

/// One month at a time, back to the first thing logged and a year ahead.
struct RecurringMonthDetail: View {
    @Binding var month: Date
    let firstDay: Date?
    let formatter: InsightsFormatter
    let onSelect: (InsightsRoute) -> Void

    @State private var selected: Date?

    private var current: Date { getStartOfMonth(startDay: monthStartDaySetting()) }
    private var canGoBack: Bool { firstDay.map { $0 < month } ?? false }
    private var canGoForward: Bool { month < monthPeriodStart(after: current, months: 12) }

    var body: some View {
        let calendar = RecurringCalendar.month(.shared, containing: month)
        let day = calendar.day(selected).flatMap { $0.payments.isEmpty ? nil : $0 }

        Group {
            if #available(iOS 16.0, *) {
                // iPad and the unfolded Duo have room for the list beside the calendar, so the two share their edges.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        monthSide(calendar, day: day)
                            .frame(maxWidth: .infinity)

                        listSide(calendar, day: day)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(minWidth: 600, idealWidth: 600, maxWidth: .infinity)

                    stacked(calendar, day: day)
                }
            } else {
                stacked(calendar, day: day)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stacked(_ calendar: RecurringCalendar, day: RecurringCalendar.Day?) -> some View {
        VStack(spacing: 20) {
            monthSide(calendar, day: day)
            listSide(calendar, day: day)
        }
    }

    private func monthSide(_ calendar: RecurringCalendar, day: RecurringCalendar.Day?) -> some View {
        VStack(spacing: 20) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    InsightsCardTitle(verbatim: day.map { CachedFormatter.date(template: "EEEEdMMM").string(from: $0.date) }
                        ?? InsightsPeriod(type: 2, start: calendar.interval.start).title)

                    RecurringAmountLine(calendar: calendar, day: day, formatter: formatter)
                }

                Spacer(minLength: 0)

                step("chevron.left", "Previous Month", by: -1, isOn: canGoBack)
                step("chevron.right", "Next Month", by: 1, isOn: canGoForward)
            }

            RecurringPeriodView(calendar: calendar, formatter: formatter, selected: $selected, onSelect: onSelect)

            ConversionNote(report: calendar.report)
        }
        .padding(.horizontal, 20)
    }

    private func listSide(_ calendar: RecurringCalendar, day: RecurringCalendar.Day?) -> some View {
        VStack(spacing: 20) {
            if let day {
                rows(day.payments)
            } else {
                if !calendar.due.isEmpty {
                    group(calendar.isCurrent ? String(localized: "Upcoming") : calendar.heading.caption, calendar.due)
                }

                if calendar.paid > 0 {
                    group(String(localized: "paid"), calendar.payments.filter(\.isPaid).reversed())
                }
            }
        }
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, by months: Int, isOn: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selected = nil
            month = monthPeriodStart(after: month, months: months)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color.PrimaryText.opacity(isOn ? 1 : 0.25))
                .frame(width: 36, height: 36)
                .background(Color.PrimaryText.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel(Text(label))
    }

    private func group(_ title: String, _ payments: [RecurringPayment]) -> some View {
        VStack(spacing: 4) {
            VStack(spacing: 4) {
                HStack {
                    Text(verbatim: title.uppercased())

                    Spacer()

                    Text(verbatim: formatter.string(RecurringCalendar.total(payments)))
                        .layoutPriority(1)
                }
                .font(.app(.callout, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Line()
                    .stroke(Color.Outline, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            }
            .padding(.horizontal, 20)

            rows(payments)
        }
    }

    private func rows(_ payments: [RecurringPayment]) -> some View {
        VStack(spacing: 0) {
            ForEach(payments) { RecurringPaymentRow(payment: $0) }
        }
        .padding(.horizontal, 10)
    }
}

/// A year of small months, from a custom range too long to show them.
struct RecurringYearDetail: View {
    let year: Date
    let formatter: InsightsFormatter
    let onSelect: (InsightsRoute) -> Void

    var body: some View {
        let interval = Calendar.current.dateInterval(of: .year, for: year) ?? DateInterval(start: year, duration: 1)
        let calendar = RecurringCalendar.make(.shared, kind: .year, interval: interval)

        VStack(alignment: .leading, spacing: 20) {
            RecurringAmountLine(calendar: calendar, formatter: formatter)

            RecurringPeriodView(calendar: calendar, formatter: formatter, selected: .constant(nil), onSelect: onSelect)
        }
        .padding(.horizontal, 20)
    }
}
