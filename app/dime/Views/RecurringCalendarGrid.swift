//
//  RecurringCalendarGrid.swift
//  dime
//
//  The days of the recurring calendar, drawn the same on Insights and in its widget: square tiles in the colour of
//  what's due, and small months made of dots.
//

import SwiftUI

/// Sizes that go with a tile's own, so it looks the same on a small phone, in a sheet and in a widget.
private enum RecurringTile {
    /// A category tile's corner at the size a phone's tiles come out at.
    static func radius(_ side: CGFloat) -> CGFloat { side * 0.28 }
}

/// One day: what's due on it in its category's colour, or its number alone.
struct RecurringDayTile: View {
    let day: RecurringCalendar.Day
    let label: String
    /// What's been paid in a period in progress steps back behind what hasn't.
    var fadesPaid = false
    /// Tinted Home Screens draw by opacity, so a solid tile would hide what's on it.
    var isTinted = false
    /// The colour behind the calendar, for the ring around a count.
    var surface = Color.SettingsBackground

    @Environment(\.colorScheme) private var colorScheme

    private var isToday: Bool { day.isToday }

    private var fill: Color {
        if isToday { return Color.PrimaryText.opacity(isTinted ? 0.35 : 1) }
        guard let first = day.payments.first else { return Color.PrimaryText.opacity(colorScheme == .dark ? 0.055 : 0.035) }
        return Color(hex: first.colour).opacity(colorScheme == .dark ? 0.3 : 0.25)
    }

    private var ink: Color { isToday && !isTinted ? Color.PrimaryBackground : Color.PrimaryText }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { proxy in
                    tile(min(proxy.size.width, proxy.size.height))
                }
            }
    }

    private func tile(_ side: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: RecurringTile.radius(side), style: .continuous)
            .fill(fill)
            .overlay {
                if let first = day.payments.first {
                    VStack(spacing: side * 0.02) {
                        Text(verbatim: label)
                            .font(.app(size: side * 0.24, weight: .bold))
                            .foregroundColor(ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        icon(first, side)
                    }
                    .padding(.horizontal, side * 0.06)
                } else {
                    Text(verbatim: label)
                        .font(.app(size: side * (label.count > 2 ? 0.24 : 0.3), weight: .semibold))
                        .foregroundColor(isToday ? ink : Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, side * 0.06)
                }
            }
            .opacity(fadesPaid && day.isPast && !day.payments.isEmpty ? 0.5 : 1)
            .overlay(alignment: .topTrailing) {
                if day.payments.count > 1 { count(side) }
            }
            .frame(width: side, height: side)
    }

    @ViewBuilder
    private func icon(_ payment: RecurringPayment, _ side: CGFloat) -> some View {
        if let emoji = payment.emoji {
            Text(verbatim: emoji)
                .font(.system(size: side * 0.4))
        } else {
            Image(systemName: Uncategorised.symbol(income: false))
                .font(.app(size: side * 0.3, weight: .bold))
                .foregroundColor(isToday ? ink : Color(hex: payment.colour))
                .frame(height: side * 0.46)
        }
    }

    /// How many are due, on the tile's corner.
    private func count(_ side: CGFloat) -> some View {
        let size = max(14, side * 0.36)
        return Text(verbatim: day.payments.count.formatted())
            .font(.app(size: size * 0.64, weight: .bold))
            .foregroundColor(isTinted ? Color.PrimaryText : Color.PrimaryBackground)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: size, height: size)
            .background(Color.PrimaryText.opacity(isTinted ? 0.35 : 1), in: Circle())
            .padding(2)
            .background(isTinted ? Color.clear : surface, in: Circle())
            .offset(x: 5, y: -5)
    }
}

/// "M T W T F S S", over a calendar's columns.
struct RecurringWeekdays: View {
    var spacing: CGFloat = 6
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(RecurringCalendar.weekdayLetters(RecurringCalendar.displayCalendar).enumerated()), id: \.offset) { _, letter in
                Text(verbatim: letter)
                    .font(.app(size: size, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Every day of a section in rows of seven.
struct RecurringGrid<Tile: View>: View {
    let section: RecurringCalendar.Section
    var spacing: CGFloat = 6
    @ViewBuilder let tile: (RecurringCalendar.Day) -> Tile

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(Array(section.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: spacing) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day {
                            tile(day)
                        } else {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
}

/// A small month: a square for each day, coloured where something is due.
struct RecurringMiniMonth: View {
    let section: RecurringCalendar.Section
    var spacing: CGFloat = 2
    var fadesPaid = false

    var body: some View {
        RecurringGrid(section: section, spacing: spacing) { day in
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: RecurringTile.radius(proxy.size.width), style: .continuous)
                            .fill(fill(day))
                    }
                }
                .opacity(day.isOutside ? 0 : 1)
        }
        .accessibilityHidden(true)
    }

    private func fill(_ day: RecurringCalendar.Day) -> Color {
        guard let first = day.payments.first else { return Color.PrimaryText.opacity(day.isToday ? 1 : 0.07) }
        if day.isToday { return Color.PrimaryText }
        return Color(hex: first.colour).opacity(fadesPaid && day.isPast ? 0.45 : 1)
    }
}
