import SwiftUI
import WidgetKit

private struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: WatchGlance?
}

/// The phone's latest totals, with an entry at each moment a day, week, month or budget period ends, so a
/// finished period never shows on the face.
private struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: Date(), glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        let glance = WatchGlanceStore.load()
        completion(GlanceEntry(date: Date(), glance: glance ?? (context.isPreview ? .sample : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date()
        let glance = WatchGlanceStore.load()
        let dates = [now] + (glance?.changes(after: now) ?? []).prefix(8)
        completion(Timeline(entries: dates.map { GlanceEntry(date: $0, glance: glance) }, policy: .atEnd))
    }
}

private extension WidgetFamily {
    var glance: GlanceFamily {
        switch self {
        case .accessoryCorner: return .corner
        case .accessoryRectangular: return .rectangular
        case .accessoryInline: return .inline
        default: return .circular
        }
    }
}

private struct AddWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        AddGlanceView(glance: entry.glance, date: entry.date, family: family.glance)
            .widgetURL(URL(string: "dimewatch://expense"))
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct SpendingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        Group {
            if let glance = entry.glance {
                SpendingGlanceView(glance: glance, date: entry.date, family: family.glance)
            } else {
                GlanceWaiting(family: family.glance, symbol: "creditcard")
            }
        }
        .widgetURL(URL(string: "dimewatch://log"))
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct BudgetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        Group {
            if let glance = entry.glance {
                BudgetGlanceView(glance: glance, date: entry.date, family: family.glance)
            } else {
                GlanceWaiting(family: family.glance, symbol: "chart.pie")
            }
        }
        .widgetURL(URL(string: "dimewatch://log"))
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

/// Keeps the original kind, so a "New expense" complication already on a face stays there.
struct AddTransactionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DimeWatchExpense", provider: GlanceProvider()) { entry in
            AddWidgetView(entry: entry)
        }
        .configurationDisplayName("New Transaction")
        .description("Open the keypad to log an expense, income or transfer.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular])
    }
}

struct SpendingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DimeWatchSpending", provider: GlanceProvider()) { entry in
            SpendingWidgetView(entry: entry)
        }
        .configurationDisplayName("Spending")
        .description("What you've spent today, with this week and this month.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct OverallBudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DimeWatchBudget", provider: GlanceProvider()) { entry in
            BudgetWidgetView(entry: entry)
        }
        .configurationDisplayName("Overall Budget")
        .description("What's left of your overall budget this period.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct DimeWatchWidgets: WidgetBundle {
    var body: some Widget {
        AddTransactionWidget()
        SpendingWidget()
        OverallBudgetWidget()
    }
}
