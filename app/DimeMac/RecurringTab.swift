//
//  RecurringTab.swift
//  DimeMac
//
//  Insights' third way to look at spending: what repeats, on the days it falls. A month is a calendar with names and
//  amounts, a week seven taller days, and longer periods small months that open to theirs. Clicking a day lists its
//  charges. Beside the page, Next Up has the next few whatever the period.
//

import SwiftUI

extension Span {
    var recurringKind: RecurringCalendar.Kind {
        switch self {
        case .day: return .day
        case .week: return .week
        case .month: return .month
        case .quarter: return .quarter
        case .year: return .year
        case .custom: return .custom
        }
    }
}

struct RecurringTab<Control: View>: View {
    let content: InsightsContent
    let width: CGFloat
    /// The switch between categories, accounts and this, on the same line as what's left.
    @ViewBuilder let control: Control

    @EnvironmentObject private var model: MacModel
    /// How many months past the current one: Insights itself never goes past today.
    @State private var ahead = 0
    @State private var picked: Date?
    @State private var memo = Memo<Key, RecurringCalendar>()

    private struct Key: Equatable {
        let content: InsightsContent.Key
        let ahead: Int
    }

    private static var gap: CGFloat { 4 }
    private var canLookAhead: Bool { model.span == .month && model.offset == 0 }

    var body: some View {
        let calendar = shown
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                control
                Spacer(minLength: 0)
                if !calendar.isEmpty { summary(calendar) }
                if canLookAhead, !calendar.isEmpty { steps }
            }
            .padding(.bottom, 12)

            if calendar.isEmpty {
                RecurringEmpty()
            } else {
                switch calendar.layout {
                case .list: list(calendar)
                case .week: days(calendar, height: 136)
                case .days: days(calendar, height: 84)
                case .months: months(calendar)
                case .years: years(calendar)
                }
                if calendar.report.excludedCount > 0 {
                    Text("\(calendar.report.excludedCount) transactions have no exchange rate yet and are left out").dmText(.detail).foregroundStyle(DM.secondary).padding(.top, 8)
                }
            }
        }
        .onChange(of: model.period) { old, new in
            picked = nil
            // Opening a month to come from its quarter or year sets both at once.
            if new.span != .month || new.offset != 0 || old.span == .month { ahead = 0 }
        }
    }

    private var shown: RecurringCalendar {
        guard canLookAhead, ahead > 0 else { return content.calendar }
        return memo(Key(content: InsightsContent.Key(revision: model.revision, period: model.period, filters: model.insightsFilters), ahead: ahead)) {
            content.recurringCalendar(model, in: model.interval(.month, offset: ahead), kind: .month)
        }
    }

    // MARK: Heading

    private func money(_ amount: Double, showCents: Bool = true) -> String {
        MoneyText.string(amount, currencyCode: model.mainCurrency, showCents: showCents)
    }

    /// "$455.97 left this month · $8,808/year".
    private func summary(_ calendar: RecurringCalendar) -> some View {
        let heading = calendar.heading
        let isWide = width >= 620
        return HStack(spacing: 5) {
            if canLookAhead, ahead > 0 {
                Text(verbatim: model.periodLabel(calendar.interval).sentenceCased).dmText(.body, .medium).foregroundStyle(DM.ink)
                Text(verbatim: "·").dmText(.body).foregroundStyle(DM.secondary)
            }
            if calendar.payments.isEmpty {
                Text("Nothing due").dmText(.body).foregroundStyle(DM.secondary)
            } else {
                MoneyText(amount: heading.amount, currencyCode: model.mainCurrency, weight: .semibold, style: .body)
                Text(verbatim: heading.caption).dmText(.body).foregroundStyle(DM.secondary)
            }
            if isWide, ahead == 0, calendar.yearly > 0 {
                Text(verbatim: "·").dmText(.body).foregroundStyle(DM.secondary)
                Text("\(money(calendar.yearly, showCents: false))/year").dmText(.body).foregroundStyle(DM.secondary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var steps: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", help: String(localized: "Previous Month")) { step(-1) }
                .disabled(ahead == 0)
            IconButton(symbol: "chevron.right", help: String(localized: "Next Month")) { step(1) }
                .disabled(ahead >= 12)
                .clickProbe("recurringNext")
        }
    }

    private func step(_ by: Int) {
        picked = nil
        ahead = min(max(ahead + by, 0), 12)
    }

    // MARK: Days

    @ViewBuilder private func days(_ calendar: RecurringCalendar, height: CGFloat) -> some View {
        if let section = calendar.sections.first {
            let isWeek = calendar.layout == .week
            let count = isWeek ? max(section.days.count, 1) : 7
            let cell = (width - Self.gap * CGFloat(count - 1)) / CGFloat(count)
            VStack(spacing: Self.gap) {
                HStack(spacing: Self.gap) {
                    ForEach(Array(weekdays(section, isWeek: isWeek).enumerated()), id: \.offset) { _, name in
                        Text(verbatim: name).dmText(.detail, .medium).foregroundStyle(DM.secondary).lineLimit(1)
                            .padding(.leading, 8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: 20)
                .accessibilityHidden(true)
                // A week's own days in one row, whatever weekday they start on.
                ForEach(Array((isWeek ? [section.days.map(Optional.some)] : section.weeks).enumerated()), id: \.offset) { _, week in
                    HStack(spacing: Self.gap) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                RecurringDayCell(day: day, label: RecurringCalendar.label(day, in: section, calendar: model.calendar), height: height, width: cell,
                                                 rows: isWeek ? 5 : 3, fadesPaid: calendar.isCurrent, isPicked: picked == day.date) {
                                    picked = picked == day.date ? nil : day.date
                                } onClose: {
                                    if picked == day.date { picked = nil }
                                }
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func weekdays(_ section: RecurringCalendar.Section, isWeek: Bool) -> [String] {
        if isWeek { return section.days.map { $0.date.formatted(.dateTime.weekday(.abbreviated)) } }
        let names = model.calendar.shortStandaloneWeekdaySymbols
        return names.indices.map { names[($0 + model.calendar.firstWeekday - 1) % names.count] }
    }

    @ViewBuilder private func list(_ calendar: RecurringCalendar) -> some View {
        VStack(spacing: 0) {
            ForEach(calendar.payments) { RecurringLine(payment: $0, note: $0.cadence) }
            if calendar.payments.isEmpty {
                // Nothing today: what's coming instead.
                ForEach(calendar.upcoming.prefix(5)) { RecurringLine(payment: $0, note: $0.subtitle) }
            }
        }
        .padding(.horizontal, -DM.rowInset)
    }

    // MARK: Months and years

    private func months(_ calendar: RecurringCalendar) -> some View {
        let isYear = calendar.sections.count > 4
        let gap: CGFloat = 24
        let columns = isYear ? min(6, max(3, Int((width + gap) / (118 + gap)))) : 3
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: columns), alignment: .leading, spacing: gap) {
            ForEach(calendar.sections) { section in
                RecurringMonthButton(section: section, showsNumbers: !isYear, fadesPaid: calendar.isCurrent) { open(month: section.name) }
            }
        }
    }

    private func years(_ calendar: RecurringCalendar) -> some View {
        let largest = calendar.sections.map(\.total).max() ?? 0
        return VStack(spacing: 0) {
            ForEach(calendar.sections.reversed()) { section in
                Button { open(year: section.name) } label: {
                    HStack(spacing: 16) {
                        Text(verbatim: section.name.formatted(.dateTime.year())).dmText(.body, .medium).foregroundStyle(DM.ink)
                        Meter(share: largest > 0 ? section.total / largest : 0, colour: DM.ink)
                        MoneyText(amount: section.total, currencyCode: model.mainCurrency, weight: .medium, style: .body)
                            .frame(minWidth: 88, alignment: .trailing)
                    }
                    .modifier(RecurringHover())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, -DM.rowInset)
    }

    private func open(month: Date) {
        let calendar = model.calendar
        let current = model.namedMonth(startingAt: model.interval(.month, offset: 0).start)
        let months = calendar.dateComponents([.month], from: current, to: month).month ?? 0
        model.span = .month
        model.offset = min(months, 0)
        // One still to come is a step ahead of the current one.
        ahead = min(max(months, 0), 12)
    }

    private func open(year: Date) {
        let calendar = model.calendar
        let years = calendar.component(.year, from: year) - calendar.component(.year, from: .now)
        model.span = .year
        model.offset = min(years, 0)
    }
}

// MARK: - Day

private struct RecurringDayCell: View {
    let day: RecurringCalendar.Day
    let label: String
    let height: CGFloat
    let width: CGFloat
    /// How many charges have room for their names.
    let rows: Int
    let fadesPaid: Bool
    let isPicked: Bool
    let action: () -> Void
    let onClose: () -> Void

    @EnvironmentObject private var model: MacModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DMScale.key, store: dimeDefaults) private var scale = 1.0
    @State private var isHovered = false

    /// Room for a name, rather than the emoji alone.
    private var isWide: Bool { width >= 76 }
    private var ink: Color { day.isToday ? DM.inkReversed : DM.ink }
    private var quiet: Color { day.isToday ? DM.inkReversed.opacity(0.7) : DM.secondary }

    private var fill: Color {
        if day.isToday { return DM.ink }
        guard let first = day.payments.first else { return DM.trackFuture }
        return Color(dimeColour: first.colour).opacity(isHovered ? 0.3 : 0.2)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
        let face = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(verbatim: label).dmText(.detail, day.payments.isEmpty ? .medium : .semibold)
                    .foregroundStyle(day.payments.isEmpty && !day.isToday ? DM.secondary : ink)
                Spacer(minLength: 0)
                if day.payments.count > 1, day.hasAmount, isWide {
                    Text(verbatim: MoneyText.string(day.total, currencyCode: model.mainCurrency, showCents: false)).dmText(.detail, .medium).foregroundStyle(ink)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            charges
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: (height * DMScale.clamped(scale)).rounded())
        .background(fill, in: shape)
        .overlay { if isPicked { shape.strokeBorder(DM.ink, lineWidth: 2) } }
        .opacity(fadesPaid && day.isPast && !day.payments.isEmpty && !isPicked ? 0.55 : 1)
        .contentShape(shape)

        if day.payments.isEmpty {
            face.accessibilityHidden(true)
        } else {
            Button(action: action) { face }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .animation(DMMotion.hover, value: isHovered)
                .floatingPanel(isPresented: Binding(get: { isPicked }, set: { if !$0 { onClose() } })) {
                    RecurringDayPanel(day: day).environmentObject(model)
                }
                .accessibilityLabel(Text(verbatim: spoken))
                .clickProbe("recurringDay")
        }
    }

    @ViewBuilder private var charges: some View {
        let shown = day.payments.prefix(rows)
        if day.payments.count == 1, isWide, let only = day.payments.first {
            VStack(alignment: .leading, spacing: 0) {
                name(only)
                if let amount = only.amount {
                    Text(verbatim: MoneyText.string(amount, currencyCode: model.mainCurrency)).dmText(.detail).foregroundStyle(quiet).minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
        } else if isWide {
            VStack(alignment: .leading, spacing: 0) {
                let rest = day.payments.count - shown.count
                // With more than fit, the last line says how many.
                ForEach(rest > 0 ? shown.dropLast() : shown) { name($0) }
                if rest > 0 { Text("\(rest + 1) more").dmText(.detail).foregroundStyle(quiet) }
            }
            .lineLimit(1)
        } else {
            HStack(spacing: 2) {
                if let first = day.payments.first { icon(first, 20) }
                if day.payments.count > 1 { Text(verbatim: "+\((day.payments.count - 1).formatted())").dmText(.detail).foregroundStyle(quiet) }
            }
            .lineLimit(1)
        }
    }

    private func name(_ payment: RecurringPayment) -> some View {
        HStack(spacing: 4) {
            icon(payment, 14)
            Text(verbatim: payment.name).dmText(.detail, .medium).foregroundStyle(ink).truncationMode(.tail)
        }
    }

    @ViewBuilder private func icon(_ payment: RecurringPayment, _ slot: CGFloat) -> some View {
        if let emoji = payment.emoji {
            EmojiGlyph(emoji: emoji, slot: slot)
        } else {
            AccountSymbol(symbol: Uncategorised.symbol(income: false), slot: slot).foregroundStyle(quiet)
        }
    }

    private var spoken: String {
        let date = day.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let amount = day.hasAmount ? MoneyText.string(day.total, currencyCode: model.mainCurrency) : ""
        return ([date] + day.payments.map(\.name) + [amount]).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What a day has on it. Clicking one shows it in the Log.
private struct RecurringDayPanel: View {
    let day: RecurringCalendar.Day
    @EnvironmentObject private var model: MacModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(verbatim: day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).dmText(.heading).foregroundStyle(DM.ink)
                Spacer(minLength: 0)
                if day.payments.count > 1, day.hasAmount {
                    MoneyText(amount: day.total, currencyCode: model.mainCurrency, weight: .semibold, style: .body)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 28)
            VStack(spacing: 0) {
                ForEach(day.payments) { payment in
                    RecurringLine(payment: payment, note: payment.isPaid ? String(localized: "paid").sentenceCased : payment.cadence)
                }
            }
        }
        .padding(8)
        .frame(width: 300)
    }
}

// MARK: - Rows

private struct RecurringHover: ViewModifier {
    /// Reached with the keyboard: filled like a hovered row.
    var isFocused = false
    @State private var isHovered = false
    @Environment(\.dmOnCard) private var onCard
    @DMMetric private var height = DM.row

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, DM.rowInset)
            .frame(height: height)
            .background(isHovered || isFocused ? (onCard ? DM.hoverOnCard : DM.hover) : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

/// A charge with when or how often. Clicking shows it in the Log.
struct RecurringLine: View {
    let payment: RecurringPayment
    let note: String
    @EnvironmentObject private var model: MacModel
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            guard let object = payment.object, let transaction = try? model.context.existingObject(with: object) as? Transaction, !transaction.isGone else { return NSSound.beep() }
            model.showInLog(transaction)
        } label: {
            HStack(spacing: 12) {
                if let emoji = payment.emoji {
                    EmojiTile(emoji: emoji, colour: payment.colour)
                } else {
                    SymbolTile(symbol: Uncategorised.symbol(income: false))
                }
                HStack(spacing: 8) {
                    Text(verbatim: payment.name).dmText(.body, .medium).foregroundStyle(DM.ink).help(payment.name)
                    Text(verbatim: note).dmText(.body).foregroundStyle(DM.secondary).layoutPriority(1)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let amount = payment.amount {
                    MoneyText(amount: amount, currencyCode: model.mainCurrency, weight: .medium, style: .body).layoutPriority(1)
                } else {
                    Text(verbatim: "—").dmText(.body).foregroundStyle(DM.secondary)
                }
            }
            .modifier(RecurringHover(isFocused: isFocused))
        }
        .buttonStyle(.plain)
        // A day's panel opens with its first row focused, and the system's ring would box it in.
        .focused($isFocused)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .clickProbe("recurringLine")
    }
}

// MARK: - Small months

private struct RecurringMonthButton: View {
    let section: RecurringCalendar.Section
    let showsNumbers: Bool
    let fadesPaid: Bool
    let action: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text(verbatim: section.name.formatted(.dateTime.month(.abbreviated)).sentenceCased).dmText(.body, .medium).foregroundStyle(DM.ink)
                    Spacer(minLength: 0)
                    Text(verbatim: section.total > 0 ? MoneyText.string(section.total, currencyCode: model.mainCurrency, showCents: false) : "–")
                        .dmText(.detail).foregroundStyle(DM.secondary)
                }
                .lineLimit(1)
                VStack(spacing: showsNumbers ? 3 : 2) {
                    ForEach(Array(section.weeks.enumerated()), id: \.offset) { _, week in
                        HStack(spacing: showsNumbers ? 3 : 2) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, day in square(day) }
                        }
                    }
                }
            }
            .padding(8)
            .background(isHovered ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Its text and squares line up with the page; the hover reaches past them.
        .padding(-8)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: "\(section.name.formatted(.dateTime.month(.wide).year())), \(MoneyText.string(section.total, currencyCode: model.mainCurrency))"))
        .clickProbe("recurringMonth")
    }

    @ViewBuilder private func square(_ day: RecurringCalendar.Day?) -> some View {
        let isDrawn = day.map { !$0.isOutside } ?? false
        RoundedRectangle(cornerRadius: showsNumbers ? 6 : 3, style: .continuous)
            .fill(isDrawn ? fill(day) : .clear)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if showsNumbers, isDrawn, let day {
                    Text(verbatim: day.date.formatted(.dateTime.day())).dmText(.axis)
                        .foregroundStyle(day.isToday ? DM.inkReversed : (day.payments.isEmpty ? DM.tertiary : DM.ink))
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
            }
            .opacity(fadesPaid && (day?.isPast ?? false) && !(day?.payments.isEmpty ?? true) ? 0.5 : 1)
            .help(day.flatMap(tip) ?? "")
    }

    private func fill(_ day: RecurringCalendar.Day?) -> Color {
        guard let day else { return .clear }
        if day.isToday { return DM.ink }
        // A step darker under the pointer, where the hover is the same grey as an empty day.
        guard let first = day.payments.first else { return isHovered ? DM.track : DM.trackFuture }
        // With a number on it, as soft as a calendar's days; without one, the colour itself.
        return Color(dimeColour: first.colour).opacity(showsNumbers ? 0.3 : 1)
    }

    /// "Dec 12: Internet, $59.99".
    private func tip(_ day: RecurringCalendar.Day) -> String? {
        guard !day.payments.isEmpty else { return nil }
        let names = day.payments.map(\.name) + (day.hasAmount ? [MoneyText.string(day.total, currencyCode: model.mainCurrency)] : [])
        return day.date.formatted(.dateTime.month(.abbreviated).day()) + ": " + names.joined(separator: ", ")
    }
}

// MARK: - Nothing yet

private struct RecurringEmpty: View {
    @EnvironmentObject private var model: MacModel

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DM.track).frame(width: 48, height: 48)
                .overlay(DimeIcon("repeat", size: 24).foregroundStyle(DM.secondary))
                .padding(.bottom, 12)
            Text("Nothing Recurring").dmText(.heading).foregroundStyle(DM.ink)
            Text("Rent, bills and subscriptions show here once they repeat.").dmText(.body).foregroundStyle(DM.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 4)
            Button("New Recurring Expense") { model.startNew(EditorRequest(repeats: true)) }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}
