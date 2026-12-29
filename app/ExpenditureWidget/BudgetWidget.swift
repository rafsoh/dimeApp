//
//  BudgetWidget.swift
//  dime
//
//  Created by Rafael Soh on 17/8/22.
//

import CoreData
import SwiftUI
import WidgetKit

struct BudgetWidget: Widget {
    let kind: String = "BudgetWidget"

    var body: some WidgetConfiguration {
        IntentConfiguration(kind: kind, intent: BudgetWidgetConfigurationIntent.self, provider: BudgetWidgetProvider()) { entry in
            BudgetWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Budget")
        .description("Monitor how you are sticking to your budgets.")
        .supportedFamilies([.systemSmall])
    }
}

struct BudgetWidgetProvider: IntentTimelineProvider {
    typealias Intent = BudgetWidgetConfigurationIntent

    public typealias Entry = BudgetWidgetEntry

    func placeholder(in _: Context) -> BudgetWidgetEntry {
        BudgetWidgetEntry(date: Date(), budget: .sample, configuration: BudgetWidgetConfigurationIntent())
    }

    func getSnapshot(for configuration: BudgetWidgetConfigurationIntent, in context: Context, completion: @escaping (BudgetWidgetEntry) -> Void) {
        if context.isPreview && configuration.budget == nil {
            completion(BudgetWidgetEntry(date: Date(), budget: .sample, configuration: configuration, isSample: true))
        } else {
            completion(entry(for: configuration))
        }
    }

    func getTimeline(for configuration: BudgetWidgetConfigurationIntent, in _: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        DataController.shared.refreshRecordsForWidget()
        completion(Timeline(entries: [entry(for: configuration)], policy: .after(DataController.nextWidgetRefresh())))
    }

    private func entry(for configuration: BudgetWidgetConfigurationIntent) -> BudgetWidgetEntry {
        BudgetWidgetEntry(date: Date(), budget: BudgetWidgetData.category(identifier: configuration.budget?.identifier), configuration: configuration)
    }
}

struct BudgetWidgetEntry: TimelineEntry {
    let date: Date
    let budget: BudgetWidgetData?
    let configuration: BudgetWidgetConfigurationIntent
    var isSample = false

    var isConfigured: Bool {
        isSample || configuration.budget != nil
    }
}

/// A budget's current period, loaded the same way the Budgets tab loads it.
struct BudgetWidgetData {
    let name: String
    /// Nil for the overall budget.
    let emoji: String?
    let snapshot: BudgetSnapshot
    let segments: [BudgetMeterSegment]
    var conversion = ConversionReport()
    /// A group's budget: shown with a folder in this colour, as it has no emoji.
    var groupColour: String?

    var isOverall: Bool {
        emoji == nil && groupColour == nil
    }

    var url: URL? {
        isOverall || groupColour != nil ? URL(string: "dimeapp://budget") : URL(string: "dimeapp://budget?budget=\(name)")
    }

    /// "left of $200" or "over $200", so every budget widget shows what the budget is.
    var amountWord: String {
        let amount = BudgetFormatter.current.whole(snapshot.amount)
        return snapshot.isOver ? String(localized: "over \(amount)") : String(localized: "left of \(amount)")
    }

    /// Widgets leave out how long the period has to go, so a budget that's on track has no status line.
    var statusLine: Text? {
        switch snapshot.status {
        case .onTrack, .abovePace:
            return nil
        case .nearLimit, .over, .ended, .fresh:
            return snapshot.tileStatus()
        }
    }

    static var sample: BudgetWidgetData {
        let period = BudgetPeriod(type: 2, start: Calendar.current.date(byAdding: .day, value: -3, to: Date.now) ?? Date.now)
        let snapshot = BudgetSnapshot(amount: 200, spent: 74, period: period)
        return BudgetWidgetData(name: String(localized: "Food"), emoji: "🍔", snapshot: snapshot,
                            segments: [BudgetMeterSegment(id: "fill", share: snapshot.share, colour: Color(hex: "#FFAF44"))])
    }

    static func category(identifier: String?) -> BudgetWidgetData? {
        let dataController = DataController.shared
        let context = dataController.container.viewContext

        guard let identifier,
              let url = URL(string: identifier),
              let objectID = dataController.container.persistentStoreCoordinator.managedObjectID(forURIRepresentation: url),
              let object = try? context.existingObject(with: objectID)
        else { return nil }

        if let budget = object as? GroupBudget {
            return group(budget)
        }
        guard let budget = object as? Budget, !budget.isGone else { return nil }

        let period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate).current
        // A category still syncing, or deleted, counts nothing rather than everything.
        guard let category = budget.category else { return nil }
        let spending = transactions(in: period, category: category, accounts: budget.accountPredicate).total(using: dataController.currencyConverter)
        let carry = dataController.rolloverCarryIn(for: budget, scope: .category(category), at: period.start)
        let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)

        return BudgetWidgetData(name: budget.wrappedName, emoji: budget.wrappedEmoji, snapshot: snapshot,
                            segments: [BudgetMeterSegment(id: "fill", share: snapshot.share, colour: Color(hex: budget.wrappedColour))],
                            conversion: spending.report)
    }

    /// A group's budget, counting its categories now. Nil once the group is gone or hidden.
    private static func group(_ budget: GroupBudget) -> BudgetWidgetData? {
        let dataController = DataController.shared
        guard !budget.isGone, let entry = dataController.visibleGroupBudgets().first(where: { $0.budget == budget }) else { return nil }

        let period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate).current
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = budgetPredicate(from: period.start, to: period.end, scope: .members(entry.members), accounts: budget.accountPredicate)
        let transactions = dataController.results(for: request)
        let spending = transactions.total(using: dataController.currencyConverter)
        let carry = dataController.rolloverCarryIn(for: budget, scope: .members(entry.members), at: period.start)
        let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)

        return BudgetWidgetData(name: entry.group.wrappedName, emoji: nil, snapshot: snapshot,
                                segments: groupBudgetSegments(transactions, members: entry.members, denominator: max(snapshot.amount, snapshot.spent)),
                                conversion: spending.report, groupColour: entry.group.wrappedColour(members: entry.members))
    }

    static func overall() -> BudgetWidgetData? {
        let dataController = DataController.shared

        guard let budget = dataController.results(for: dataController.fetchRequestForMainBudget()).first else { return nil }

        let period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate).current
        let transactions = transactions(in: period, category: nil, accounts: budget.accountPredicate)
        let spending = transactions.total(using: dataController.currencyConverter)
        let carry = dataController.rolloverCarryIn(for: budget, category: nil, at: period.start)
        let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)

        return BudgetWidgetData(name: String(localized: "Overall"), emoji: nil, snapshot: snapshot,
                            segments: budgetStripSegments(transactions, denominator: max(snapshot.amount, snapshot.spent)),
                            conversion: spending.report)
    }

    private static func transactions(in period: BudgetPeriod, category: Category?, accounts: NSPredicate?) -> [Transaction] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = budgetPredicate(from: period.start, to: period.end, category: category, accounts: accounts)
        return DataController.shared.results(for: request)
    }
}

struct BudgetWidgetEntryView: View {
    let entry: BudgetWidgetProvider.Entry

    var body: some View {
        if !entry.isConfigured {
            WidgetBudgetMessage("Select budget in widget options")
        } else if let budget = entry.budget {
            BudgetTileWidgetView(budget: budget)
        } else {
            WidgetBudgetMessage("Budget no longer exists - please select new budget from widget options.")
        }
    }
}

/// The small home screen widget, laid out like a tile on the Budgets tab.
struct BudgetTileWidgetView: View {
    let budget: BudgetWidgetData
    let formatter = BudgetFormatter.current

    var body: some View {
        let snapshot = budget.snapshot

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                if let emoji = budget.emoji {
                    Text(emoji)
                        .font(.app(.subheadline))
                } else if let colour = budget.groupColour {
                    Image(systemName: "folder.fill")
                        .font(.app(.footnote, weight: .semibold))
                        .foregroundColor(Color(hex: colour))
                        .widgetAccent()
                }
                Text(budget.name)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                if snapshot.isOver {
                    Spacer(minLength: 4)
                    WidgetBudgetOverIcon()
                }
            }

            Spacer(minLength: 0)

            BudgetAmountText(amount: snapshot.difference, font: .app(.title, weight: .semibold), formatter: formatter, prefix: budget.conversion.approximatePrefix)
                .widgetAmount()

            Text(budget.amountWord)
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .widgetPrivate()

            if let statusLine = budget.statusLine {
                statusLine
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)
                    .widgetPrivate()
            }

            BudgetMeter(segments: budget.segments, tick: snapshot.showsTick ? snapshot.period.elapsed : nil, height: 10)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .budgetWidgetBackground()
        .widgetURL(budget.url)
    }
}

struct WidgetBudgetMessage: View {
    let message: LocalizedStringKey

    init(_ message: LocalizedStringKey) {
        self.message = message
    }

    var body: some View {
        Text(message)
            .font(.app(size: 14, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundColor(Color.SubtitleText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .budgetWidgetBackground()
    }
}

/// The lock screen rectangle: name, what's left with the tile's status, and a linear gauge.
struct BudgetAccessoryRectangleView: View {
    let budget: BudgetWidgetData
    let formatter = BudgetFormatter.current

    var body: some View {
        let snapshot = budget.snapshot

        VStack(alignment: .leading, spacing: 2) {
            Text([budget.emoji, budget.name].compactMap { $0 }.joined(separator: " "))
                .font(.app(size: 15, weight: .semibold))
                .lineLimit(1)

            Text(String(localized: "\(budget.conversion.approximatePrefix)\(formatter.money(snapshot.difference)) \(budget.amountWord)"))
                .font(.app(size: 14, weight: .regular))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .widgetPrivate()

            if #available(iOS 16.0, *) {
                Gauge(value: snapshot.share) {
                    Text("Percent Spent")
                }
                .gaugeStyle(.accessoryLinear)
                .widgetAccent()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessoryWidgetBackground()
        .widgetURL(budget.url)
    }
}

struct BudgetAccessoryCircleView: View {
    let budget: BudgetWidgetData

    var body: some View {
        if #available(iOS 16.0, *) {
            Gauge(value: budget.snapshot.share) {
                if let emoji = budget.emoji {
                    Text(emoji)
                } else if budget.groupColour != nil {
                    Image(systemName: "folder.fill")
                } else {
                    Image(systemName: "dollarsign.circle.fill")
                }
            } currentValueLabel: {
                Text("\(Int((budget.snapshot.share * 100).rounded()))%")
            }
            .gaugeStyle(.accessoryCircular)
            .accessoryWidgetBackground()
            .widgetURL(budget.url)
        }
    }
}

struct BudgetAccessoryMessage: View {
    let message: LocalizedStringKey
    var circular = false

    var body: some View {
        ZStack {
            if circular, #available(iOS 16.0, *) {
                AccessoryWidgetBackground()
            }

            Text(message)
                .font(.app(size: circular ? 8 : 12, weight: .semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .accessoryWidgetBackground()
    }
}

/// A category's emoji on a tint of its colour, like the rows in the log.
struct WidgetEmojiTile: View {
    let emoji: String
    let colour: String
    let size: CGFloat
    /// An SF Symbol shown in place of the emoji, for transactions without a category.
    var symbol: String?
    /// The tinted square behind the emoji. Quick Add tiles are already tinted, so they leave it out.
    var showsBackground = true

    var body: some View {
        Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.app(size: size * 0.42, weight: .bold))
                    .foregroundColor(Color(hex: colour))
                    .widgetAccent()
            } else {
                Text(emoji)
                    .font(.system(size: size * 0.5))
            }
        }
        .frame(width: size, height: size)
        .background(Color(hex: colour).opacity(showsBackground ? 0.25 : 0), in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The dark capsule with a plus that the app uses for adding a transaction.
struct WidgetNewExpenseButton: View {
    var body: some View {
        Link(destination: URL(string: "dimeapp://newExpense")!) {
            WidgetTintReader { tinted in
                Label("widget-log-button", systemImage: "plus")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.LightIcon)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .widgetAccent()
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    // Tinted styles draw by opacity, so a solid capsule would hide the label: it becomes a faint one.
                    .background(tinted ? Color.PrimaryText.opacity(0.18) : Color.DarkBackground, in: Capsule())
            }
        }
    }
}

/// The over-budget mark. Its white-on-red palette would be one solid circle in tinted styles, so there it's a plain symbol.
struct WidgetBudgetOverIcon: View {
    var body: some View {
        WidgetTintReader { tinted in
            if tinted {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.app(.body, weight: .semibold))
                    .widgetAccent()
                    .accessibilityLabel("Over budget")
            } else {
                BudgetOverIcon()
            }
        }
    }
}

/// Whether widgets blur amounts while the iPhone is locked, on the Lock Screen and in StandBy.
/// On unless it's turned off in Settings › Authentication.
enum WidgetPrivacy {
    static let key = "widgetsHideAmountsWhenLocked"

    static var hidesAmounts: Bool {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: key) as? Bool ?? true
    }
}

/// Hands its content whether iOS is drawing the widget in one tint (the tinted and clear Home Screen styles).
/// There every colour becomes white, kept only by its opacity, and backgrounds are removed.
struct WidgetTintReader<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        if #available(iOS 16.0, *) {
            WidgetRenderingModeReader(content: content)
        } else {
            content(false)
        }
    }
}

@available(iOS 16.0, *)
private struct WidgetRenderingModeReader<Content: View>: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let content: (Bool) -> Content

    var body: some View {
        content(renderingMode == .accented)
    }
}

extension View {
    /// An amount: it takes the accent in tinted Home Screen styles and is blurred while locked.
    func widgetAmount() -> some View {
        widgetAccent().widgetPrivate()
    }

    /// Blurred on the Lock Screen and in StandBy until the iPhone is unlocked, unless the user turned that off.
    func widgetPrivate() -> some View {
        privacySensitive(WidgetPrivacy.hidesAmounts)
    }

    /// Takes the accent colour in tinted Home Screen styles, rather than the primary white.
    @ViewBuilder func widgetAccent() -> some View {
        if #available(iOS 16.0, *) {
            widgetAccentable()
        } else {
            self
        }
    }

    @ViewBuilder func budgetWidgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(for: .widget) { Color.PrimaryBackground }
        } else {
            padding(15).background(Color.PrimaryBackground)
        }
    }

    @ViewBuilder func accessoryWidgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(for: .widget) { Color.clear }
        } else {
            self
        }
    }
}
