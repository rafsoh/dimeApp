import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date = Date()
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry()], policy: .never))
    }
}

@main
struct WatchExpenseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DimeWatchExpense", provider: Provider()) { _ in
            Image(systemName: "plus.circle.fill")
                .resizable().scaledToFit()
                .accessibilityLabel("New expense")
                .widgetURL(URL(string: "dimewatch://expense"))
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("New expense")
        .description("Enter an amount in Dime.")
        .supportedFamilies([.accessoryCircular])
    }
}
