//
//  Onboarding.swift
//  dime
//
//  What onboarding remembers and saves: whether it still has to be shown, the categories a new person starts
//  with, and the tip under their first log. Its pages are in WelcomeSheetView.
//

import CoreData
import Foundation
import SwiftUI

enum Onboarding {
    /// The pages, in order.
    enum Step: Int, Comparable {
        case welcome, accounts, categories, reminders

        static func < (lhs: Step, rhs: Step) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        #if DEBUG
        /// The page `-onboarding welcome|accounts|categories|reminders` starts on, for screenshots.
        static var requested: Step? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-onboarding"), index + 1 < arguments.count else { return nil }

            switch arguments[index + 1] {
            case "accounts": return .accounts
            case "categories": return .categories
            case "reminders": return .reminders
            default: return .welcome
            }
        }
        #endif
    }

    /// Posted once the home screen has replaced onboarding, to open New Transaction for the first log.
    static let logFirstTransaction = Notification.Name("DimeOnboardingLogFirstTransaction")

    /// Set at the first launch and cleared at Continue on Accounts. Someone who leaves before that sees onboarding
    /// again next time; anyone who got further, or who used Dime before this existed, doesn't.
    static let pendingKey = "onboardingPending"
    static let seededCategoriesKey = "onboardingSeededCategories"
    static let seededDateKey = "onboardingSeededCategoriesDate"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime") ?? .standard
    }

    static func isPending(in defaults: UserDefaults) -> Bool {
        let isFirstLaunch = defaults.object(forKey: "firstLaunch") as? Bool ?? true
        return isFirstLaunch || defaults.bool(forKey: pendingKey)
    }

    /// Whether this launch opens on onboarding.
    static var showsAtLaunch: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-onboarding") {
            return true
        }
        if arguments.contains("-skipOnboarding") {
            return false
        }
        // Screenshot runs with demo data meet onboarding at the first launch only, and never go through it.
        if DemoDataset(arguments: arguments) != nil {
            return defaults.object(forKey: "firstLaunch") as? Bool ?? true
        }
        #endif

        return isPending(in: defaults)
    }

    // MARK: Starting categories

    /// By their English names in `SuggestedCategory`, with the colours expense categories start in.
    static let startingExpenses: [(name: String, colour: String)] = [
        ("Food", "#EC7A58"),
        ("Transport", "#279AF4"),
        ("Rent", "#C56AF7"),
        ("Subscriptions", "#ED80A2"),
        ("Groceries", "#5FAF9F"),
        ("Utilities", "#F3BF56")
    ]
    static let startingIncomes = ["Paycheck"]
    static let incomeColour = "#76FBB0"

    @discardableResult
    static func addCategory(name: String, emoji: String, colour: String? = nil, income: Bool, in context: NSManagedObjectContext) -> Category {
        let request: NSFetchRequest<Category> = Category.fetchRequest()
        request.predicate = NSPredicate(format: "income = %d", income)
        let existing = (try? context.fetch(request)) ?? []

        let category = Category(context: context)
        category.id = UUID()
        category.name = name
        category.emoji = emoji
        category.dateCreated = Date.now
        category.income = income
        category.colour = income ? incomeColour : colour ?? Color.nextExpenseColour(used: existing.map(\.wrappedColour))
        category.order = (existing.map(\.order).max() ?? -1) + 1
        return category
    }

    /// Past Accounts, onboarding doesn't come back, so whoever leaves now still has categories to log with.
    static func passedAccounts(dataController: DataController = .shared, defaults: UserDefaults = Onboarding.defaults) {
        defaults.set(false, forKey: pendingKey)

        let context = dataController.container.viewContext
        let anyCategory: NSFetchRequest<Category> = Category.fetchRequest()
        // Imported, arrived from iCloud, or saved on an earlier pass through this step.
        guard defaults.object(forKey: seededDateKey) == nil,
              let count = try? context.count(for: anyCategory), count == 0
        else { return }

        var added: [Category] = []
        for (name, colour) in startingExpenses {
            guard let suggestion = SuggestedCategory.expenses.first(where: { $0.name == name }) else { continue }
            added.append(addCategory(name: NSLocalizedString(name, comment: "category name"), emoji: suggestion.emoji, colour: colour, income: false, in: context))
        }
        for name in startingIncomes {
            guard let suggestion = SuggestedCategory.incomes.first(where: { $0.name == name }) else { continue }
            added.append(addCategory(name: NSLocalizedString(name, comment: "category name"), emoji: suggestion.emoji, income: true, in: context))
        }

        dataController.save()
        defaults.set(added.compactMap { $0.id?.uuidString }, forKey: seededCategoriesKey)
        defaults.set(Date.now, forKey: seededDateKey)
    }

    /// Someone with Dime on another device can get here before their categories arrive from iCloud. When they do,
    /// a starting category that repeats one of them goes, unless something was logged in it.
    static func removeRepeatedStartingCategories(dataController: DataController = .shared, defaults: UserDefaults = Onboarding.defaults, now: Date = .now) {
        guard let seeded = defaults.stringArray(forKey: seededCategoriesKey), !seeded.isEmpty else { return }

        // The first import is long done by then, and later repeats are the person's own doing.
        guard let date = defaults.object(forKey: seededDateKey) as? Date, now.timeIntervalSince(date) < 24 * 60 * 60 else {
            defaults.removeObject(forKey: seededCategoriesKey)
            return
        }

        let request: NSFetchRequest<Category> = Category.fetchRequest()
        guard let all = try? dataController.container.viewContext.fetch(request) else { return }
        let ids = Set(seeded)
        let isSeeded: (Category) -> Bool = { $0.id.map { ids.contains($0.uuidString) } ?? false }
        let others = all.filter { !isSeeded($0) }
        // A starting category the person already put in a group is theirs now.
        let grouped = CategoryGroups.listedCategoryIDs(in: dataController.container.viewContext)

        for category in all where isSeeded(category) && category.transactionCount == 0 && !(category.id.map(grouped.contains) ?? false) {
            let isRepeated = others.contains {
                $0.income == category.income && ($0.wrappedName == category.wrappedName || $0.wrappedEmoji == category.wrappedEmoji)
            }
            if isRepeated {
                dataController.deleteCategory(category, fate: .move(to: nil))
            }
        }
    }
}

// MARK: - Tip under the first log

/// "Nice start", under a new person's first log. It waits for that log, then goes for good the next time Dime opens.
final class FirstLogTip: ObservableObject {
    static let shared = FirstLogTip()
    static let stateKey = "firstLogTip"

    private enum State: String {
        case waiting, shown
    }

    @Published private(set) var isActive: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = Onboarding.defaults) {
        self.defaults = defaults
        isActive = defaults.string(forKey: Self.stateKey) == State.waiting.rawValue
        if !isActive {
            defaults.removeObject(forKey: Self.stateKey)
        }

        #if DEBUG
        // `-firstLogTip` shows it on any log, for screenshots.
        if ProcessInfo.processInfo.arguments.contains("-firstLogTip") {
            isActive = true
        }
        #endif
    }

    /// At the end of onboarding.
    func waitForFirstLog() {
        defaults.set(State.waiting.rawValue, forKey: Self.stateKey)
        isActive = true
    }

    func didShow() {
        guard isActive else { return }
        defaults.set(State.shown.rawValue, forKey: Self.stateKey)
    }

    func dismiss() {
        defaults.removeObject(forKey: Self.stateKey)
        isActive = false
    }

    /// Leaving Dime: once seen, it isn't there on the way back.
    func appWentToBackground() {
        if defaults.string(forKey: Self.stateKey) == State.shown.rawValue {
            dismiss()
        }
    }
}

struct FirstLogTipCard: View {
    @ObservedObject private var tip = FirstLogTip.shared

    var body: some View {
        if tip.isActive {
            FirstLogTipContent(tip: tip)
        }
    }
}

private struct FirstLogTipContent: View {
    let tip: FirstLogTip

    /// Balances set during onboarding are in the log too, but they aren't a first log.
    @FetchRequest private var logs: FetchedResults<Transaction>

    init(tip: FirstLogTip) {
        self.tip = tip
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.predicate = BalanceAdjustmentPredicate.excluded
        request.fetchLimit = 1
        _logs = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        if !logs.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nice start")
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)

                    Text("Tap a log to edit it, or swipe left to delete it. Add a Dime widget to your Home Screen to log in one tap.")
                        .font(.app(.subheadline))
                        .foregroundColor(Color.SubtitleText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        tip.dismiss()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.app(.footnote, weight: .semibold))
                        .foregroundColor(Color.SubtitleText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // A full-size target around a small mark, without pushing the text away from it.
                .padding(-14)
                .accessibilityLabel("Dismiss")
            }
            .padding(16)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: .settingsSectionRadius, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .transition(.opacity)
            .onAppear {
                tip.didShow()
            }
        }
    }
}
