import SwiftUI
import WidgetKit

/// The complications' faces, shared by the widget extension and the app's preview screen. The family is passed in
/// because only a real widget can read it from the environment.
enum GlanceFamily {
    case circular, corner, rectangular, inline
}

extension WatchGlance {
    /// For the face gallery and placeholders.
    static var sample: WatchGlance {
        let later = Date().addingTimeInterval(24 * 60 * 60)
        return WatchGlance(currency: Locale.current.currency?.identifier ?? "USD", digits: 2,
                           today: .init(spent: 18.4, until: later), week: .init(spent: 142, until: later),
                           month: .init(spent: 640, until: later),
                           budget: .init(amount: 1200, spent: 640, until: later), hidesAmounts: true, made: Date())
    }
}

private extension View {
    func amountPrivacy(_ glance: WatchGlance) -> some View {
        privacySensitive(glance.hidesAmounts)
    }
}

/// Before the phone has sent anything: a nudge to open Dime there.
struct GlanceWaiting: View {
    let family: GlanceFamily
    let symbol: String

    var body: some View {
        switch family {
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.title3.weight(.semibold)).widgetAccentable()
            }
        case .corner:
            Image(systemName: symbol).font(.title3.weight(.semibold)).widgetAccentable()
                .widgetLabel("Open Dime on iPhone")
        case .rectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("Dime", systemImage: symbol).font(.headline).widgetAccentable()
                Text("Open Dime on your iPhone to show spending here.")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .inline:
            Label("Open Dime on iPhone", systemImage: symbol)
        }
    }
}

/// Spending today, with this week and this month on the larger faces.
struct SpendingGlanceView: View {
    let glance: WatchGlance
    let date: Date
    let family: GlanceFamily

    private func amount(_ total: WatchGlance.Total) -> String {
        glance.money(glance.spent(total, at: date), approximate: total.approximate && date < total.until)
    }

    var body: some View {
        let today = amount(glance.today)
        switch family {
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("TODAY").font(.system(size: 9, weight: .semibold, design: .rounded)).widgetAccentable()
                    Text(today)
                        .font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.4)
                        .amountPrivacy(glance)
                }
                .padding(.horizontal, 3)
            }
            .accessibilityElement(children: .combine)
        case .corner:
            Image(systemName: "creditcard.fill").font(.title3.weight(.semibold)).widgetAccentable()
                .widgetLabel {
                    Text("\(today) today").amountPrivacy(glance)
                }
        case .rectangular:
            VStack(alignment: .leading, spacing: 0) {
                Text("Spent today").font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary).widgetAccentable()
                Text(today)
                    .font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .amountPrivacy(glance)
                Text("\(amount(glance.week)) week · \(amount(glance.month)) month")
                    .font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .amountPrivacy(glance)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .inline:
            Text("\(today) spent today").amountPrivacy(glance)
        }
    }
}

/// The overall budget: what's left, on a gauge of how much is gone.
struct BudgetGlanceView: View {
    let glance: WatchGlance
    let date: Date
    let family: GlanceFamily

    var body: some View {
        switch glance.budget(at: date) {
        case .current(let budget):
            current(budget)
        case .noBudget:
            message(symbol: "chart.pie", short: "Budget", long: "Set an overall budget in Dime on your iPhone.")
        case .ended:
            message(symbol: "arrow.clockwise", short: "Open Dime", long: "New budget period. Open Dime on your iPhone to update.")
        }
    }

    @ViewBuilder
    private func current(_ budget: WatchGlance.Budget) -> some View {
        let left = glance.money(abs(budget.left), approximate: budget.approximate)
        let word = budget.isOver ? "over" : "left"
        switch family {
        case .circular:
            Gauge(value: budget.share) {
                Text(budget.isOver ? "OVER" : "LEFT").font(.system(size: 8, weight: .semibold, design: .rounded))
            } currentValueLabel: {
                Text(left).monospacedDigit().minimumScaleFactor(0.4).amountPrivacy(glance)
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
            .accessibilityLabel("\(left) \(word) in your budget")
        case .corner:
            Text(left).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.5)
                .amountPrivacy(glance)
                .widgetCurvesContent()
                .widgetLabel {
                    Gauge(value: budget.share) {
                        Text("Budget")
                    }
                    .gaugeStyle(.accessoryLinear)
                    .widgetAccentable()
                }
        case .rectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Budget").font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary).widgetAccentable()
                Text("\(left) \(word)")
                    .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .amountPrivacy(glance)
                Gauge(value: budget.share) {
                    Text("Budget")
                } currentValueLabel: {
                    Text("")
                } minimumValueLabel: {
                    Text("")
                } maximumValueLabel: {
                    Text(glance.money(budget.amount))
                }
                .gaugeStyle(.accessoryLinear)
                .amountPrivacy(glance)
                .widgetAccentable()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .inline:
            Text("\(left) \(word) of \(glance.money(budget.amount))").amountPrivacy(glance)
        }
    }

    @ViewBuilder
    private func message(symbol: String, short: LocalizedStringKey, long: LocalizedStringKey) -> some View {
        switch family {
        case .circular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).widgetAccentable()
                    Text(short).font(.system(size: 9, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
            }
        case .corner:
            Image(systemName: symbol).font(.title3.weight(.semibold)).widgetAccentable().widgetLabel(short)
        case .rectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Budget").font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary).widgetAccentable()
                Text(long).font(.system(size: 14, design: .rounded)).lineLimit(3).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .inline:
            Label(short, systemImage: symbol)
        }
    }
}

/// The quickest way in: a plus that opens the keypad. The rectangle adds today's spending, for the Smart Stack.
struct AddGlanceView: View {
    let glance: WatchGlance?
    let date: Date
    let family: GlanceFamily

    var body: some View {
        switch family {
        case .circular:
            Image(systemName: "plus.circle.fill")
                .resizable().scaledToFit()
                .widgetAccentable()
                .accessibilityLabel("New transaction")
        case .corner:
            Image(systemName: "plus").font(.title2.weight(.bold)).widgetAccentable()
                .widgetLabel("Dime")
                .accessibilityLabel("New transaction")
        case .rectangular:
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").font(.system(size: 34)).widgetAccentable()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Add").font(.system(size: 17, weight: .semibold, design: .rounded))
                    if let glance {
                        let today = glance.today
                        Text("\(glance.money(glance.spent(today, at: date), approximate: today.approximate && date < today.until)) today")
                            .font(.system(size: 14, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .privacySensitive(glance.hidesAmounts)
                    } else {
                        Text("Dime").font(.system(size: 14, design: .rounded)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("New transaction")
        case .inline:
            Label("New transaction", systemImage: "plus")
        }
    }
}
