//
//  MacOnboarding.swift
//  DimeMac
//
//  The Mac's first launch: a welcome, then either a quiet wait while iCloud brings in someone's data, or setup for
//  someone new (accounts and primary currency, categories, reminders), ending on their first transaction.
//  What it remembers is kept on this Mac only.
//

import Combine
import CoreData
import SwiftUI
import UserNotifications

/// Main thread only.
final class MacOnboarding: ObservableObject {
    enum Step: Int, Comparable {
        case welcome, importing, accounts, categories, reminders

        static func < (lhs: Step, rhs: Step) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    static let doneKey = "macOnboardingDone"
    static let seededCategoriesKey = "macOnboardingSeededCategories"
    static let seededDateKey = "macOnboardingSeededDate"

    @Published var step: Step = .welcome
    @Published private(set) var isActive: Bool
    /// Transactions on this Mac so far, shown while iCloud brings them in.
    @Published private(set) var transactionCount = 0

    private let data: DataController
    private var cancellables = Set<AnyCancellable>()
    /// After Get Started with nothing here yet: how long to look for iCloud data before offering setup.
    private var lookUntil: Date?
    /// When the count last changed while importing, to finish once it settles if iCloud never says it's done.
    private var lastChange = Date()
    /// A screenshot run stays on its step.
    private var isPinnedForScreenshots = false
    /// Whether the first look at the open store has happened. Data already here then is this Mac's own.
    private var hasLookedAtStore = false
    /// What setup saved, so going Back and on again doesn't save it twice, and so it can be taken back if the
    /// person's data turns up from iCloud after all.
    private var savedAccounts: [NSManagedObjectID] = []
    private var savedAdjustments: [NSManagedObjectID] = []
    /// Transactions on this Mac right after setup saved, so later arrivals from iCloud stand out.
    private var countAfterSave: Int?

    init(data: DataController) {
        self.data = data
        isActive = !(dimeDefaults?.bool(forKey: Self.doneKey) ?? false) && !MacDemo.isRequested
        #if DEBUG
        // `-macOnboarding welcome|importing|accounts|categories|reminders` opens on that step, for screenshots.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-macOnboarding") {
            isActive = true
            let name = index + 1 < arguments.count ? arguments[index + 1] : ""
            step = ["importing": .importing, "accounts": .accounts, "categories": .categories, "reminders": .reminders][name] ?? .welcome
            isPinnedForScreenshots = true
        }
        #endif

        data.whenStoreOpened { [weak self] in
            DispatchQueue.main.async { self?.evaluate() }
        }
        let changes = NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: data.container.viewContext)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .map { _ in () }
        let current = NotificationCenter.default.publisher(for: DataController.dataIsCurrentNotification)
            .receive(on: RunLoop.main)
            .map { _ in () }
        let ticks = Timer.publish(every: 2, on: .main, in: .common).autoconnect().map { _ in () }
        changes.merge(with: current, ticks)
            .sink { [weak self] in self?.evaluate() }
            .store(in: &cancellables)
    }

    private func count(_ entity: String) -> Int {
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: entity)
        return (try? data.container.viewContext.count(for: request)) ?? 0
    }

    private var hasData: Bool {
        transactionCount > 0 || count("Category") > 0 || count("Account") > 0
    }

    /// Main thread.
    private func evaluate() {
        guard data.isStoreLoaded else { return }
        Self.removeRepeatedStartingCategories(data: data)
        guard isActive else {
            // Nothing left to watch once setup is over and its starting categories can no longer repeat.
            if dimeDefaults?.stringArray(forKey: Self.seededCategoriesKey)?.isEmpty ?? true { cancellables.removeAll() }
            return
        }

        guard !isPinnedForScreenshots else { return }
        let newCount = count("Transaction")
        if newCount != transactionCount {
            transactionCount = newCount
            lastChange = .now
        }

        // Data already in the store when it first opens was brought in before: nothing to set up or wait for.
        if !hasLookedAtStore {
            hasLookedAtStore = true
            if hasData {
                finish(setUp: false)
                return
            }
        }

        switch step {
        case .welcome:
            // Someone who already uses Dime: their data is arriving, so there's nothing to set up.
            if hasData { step = .importing }
        case .accounts where savedAccounts.isEmpty && countAfterSave == nil:
            // It arrived after the wait, before anything was saved: no setup after all.
            if hasData { step = .importing }
        case .accounts, .categories, .reminders:
            // It arrived after setup saved: take back what setup added, so balances aren't counted twice.
            if let baseline = countAfterSave, newCount > baseline { undoSetupForArrivedData() }
        case .importing:
            if hasData {
                let settled = Date.now.timeIntervalSince(lastChange) > 20
                if data.isDataCurrentWithICloud || settled { finish(setUp: false) }
            } else if !data.isCloudKitSyncEnabled || data.isDataCurrentWithICloud || Date.now > (lookUntil ?? .distantPast) {
                // iCloud has nothing for them (or can't be reached): they're new.
                step = .accounts
            }
        default:
            break
        }
    }

    func getStarted() {
        if hasData {
            step = .importing
        } else if data.isCloudKitSyncEnabled && !data.isDataCurrentWithICloud {
            lookUntil = Date.now.addingTimeInterval(15)
            step = .importing
        } else {
            step = .accounts
        }
    }

    func back() {
        switch step {
        case .categories: step = .accounts
        case .reminders: step = .categories
        default: step = .welcome
        }
    }

    // MARK: Saving

    /// Continue on Accounts. From here on, onboarding doesn't come back, so whoever leaves now still has
    /// accounts, a currency and categories to log with.
    func saveAccounts(currency: String, mainBalance: Double?, accounts: [MacOnboardingAccount]) {
        let code = currency.uppercased()
        dimeDefaults?.set(code, forKey: "currency")
        dimeDefaults?.set(true, forKey: Self.doneKey)

        // Back from Categories and Continue again: what was saved the first time is replaced, not added to.
        removeSaved()

        if let mainBalance, mainBalance != 0 {
            let adjustment = data.saveBalanceAdjustment(in: .main, difference: mainBalance, currencyCode: code, date: .now, note: "")
            savedAdjustments.append(adjustment.objectID)
        }
        for entry in accounts {
            let name = entry.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            let account = data.addAccount(named: name, symbol: entry.symbol)
            MacCurrency.stamp(account, with: code)
            savedAccounts.append(account.objectID)
            if let balance = AmountInput.parseSigned(entry.balance), balance != 0 {
                let adjustment = data.saveBalanceAdjustment(in: .account(account), difference: balance, currencyCode: code, date: .now, note: "")
                savedAdjustments.append(adjustment.objectID)
            }
        }
        seedStartingCategories()
        data.save()
        transactionCount = count("Transaction")
        countAfterSave = transactionCount
        MacCurrency.publishIfUnset(data)
        step = .categories
    }

    /// The categories a new person starts with, unless some are here already.
    private func seedStartingCategories() {
        guard dimeDefaults?.object(forKey: Self.seededDateKey) == nil, count("Category") == 0 else { return }
        var ids: [String] = []
        for (name, colour) in MacOnboardingCategories.startingExpenses {
            guard let suggestion = SuggestedCategory.expenses.first(where: { $0.name == name }) else { continue }
            ids.append(addCategory(name: name, emoji: suggestion.emoji, colour: colour, income: false).id?.uuidString ?? "")
        }
        for name in MacOnboardingCategories.startingIncomes {
            guard let suggestion = SuggestedCategory.incomes.first(where: { $0.name == name }) else { continue }
            ids.append(addCategory(name: name, emoji: suggestion.emoji, colour: nil, income: true).id?.uuidString ?? "")
        }
        dimeDefaults?.set(ids.filter { !$0.isEmpty }, forKey: Self.seededCategoriesKey)
        dimeDefaults?.set(Date.now, forKey: Self.seededDateKey)
    }

    private func removeSaved() {
        let context = data.container.viewContext
        for id in savedAdjustments + savedAccounts {
            if let object = try? context.existingObject(with: id), !object.isDeleted { context.delete(object) }
        }
        savedAdjustments = []
        savedAccounts = []
    }

    /// The person's data reached this Mac during setup: setup's accounts and balances go, its starting categories
    /// go where they repeat (`removeRepeatedStartingCategories`), and Dime shows their data.
    private func undoSetupForArrivedData() {
        removeSaved()
        data.save()
        countAfterSave = nil
        finish(setUp: false)
    }

    @discardableResult
    func addCategory(name: String, emoji: String, colour: String?, income: Bool) -> Category {
        let context = data.container.viewContext
        let request: NSFetchRequest<Category> = Category.fetchRequest()
        request.predicate = NSPredicate(format: "income = %d", income)
        let existing = (try? context.fetch(request)) ?? []

        let category = Category(context: context)
        category.id = UUID()
        category.name = NSLocalizedString(name, comment: "category name")
        category.emoji = emoji
        category.dateCreated = .now
        category.income = income
        category.colour = income ? MacOnboardingCategories.incomeColour
            : colour ?? MacOnboardingCategories.nextColour(used: existing.map(\.wrappedColour))
        category.order = (existing.map(\.order).max() ?? -1) + 1
        return category
    }

    func finish(setUp: Bool) {
        dimeDefaults?.set(true, forKey: Self.doneKey)
        if setUp { MacFirstLogTip.shared.waitForFirstLog() }
        isActive = false
    }

    /// Someone can finish setup before their categories arrive from iCloud. When they do, a starting category
    /// that repeats one of them goes, unless something was logged in it.
    static func removeRepeatedStartingCategories(data: DataController, now: Date = .now) {
        guard let seeded = dimeDefaults?.stringArray(forKey: seededCategoriesKey), !seeded.isEmpty else { return }
        guard let date = dimeDefaults?.object(forKey: seededDateKey) as? Date, now.timeIntervalSince(date) < 24 * 60 * 60 else {
            dimeDefaults?.removeObject(forKey: seededCategoriesKey)
            return
        }

        let request: NSFetchRequest<Category> = Category.fetchRequest()
        guard let all = try? data.container.viewContext.fetch(request) else { return }
        let ids = Set(seeded)
        let isSeeded: (Category) -> Bool = { $0.id.map { ids.contains($0.uuidString) } ?? false }
        let others = all.filter { !isSeeded($0) }
        // A starting category the person already put in a group is theirs now.
        let grouped = CategoryGroups.listedCategoryIDs(in: data.container.viewContext)
        var removed = false
        for category in all where isSeeded(category) && category.transactionCount == 0 && !(category.id.map(grouped.contains) ?? false) {
            let repeats = others.contains {
                $0.income == category.income && ($0.wrappedName == category.wrappedName || $0.wrappedEmoji == category.wrappedEmoji)
            }
            if repeats {
                data.deleteCategory(category, fate: .move(to: nil))
                removed = true
            }
        }
        if removed { data.save() }
    }
}

struct MacOnboardingAccount: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var symbol: String
    var balance = ""
}

enum MacOnboardingCategories {
    /// As on the iPhone: by their English names in `SuggestedCategory`, with the colours they start in.
    static let startingExpenses: [(name: String, colour: String)] = [
        ("Food", "#EC7A58"), ("Transport", "#279AF4"), ("Rent", "#C56AF7"),
        ("Subscriptions", "#ED80A2"), ("Groceries", "#5FAF9F"), ("Utilities", "#F3BF56"),
    ]
    static let startingIncomes = ["Paycheck"]
    static let incomeColour = "#76FBB0"

    static let palette = ["#279AF4", "#EC7A58", "#A6678A", "#C56AF7", "#6E7BF1", "#F3BF56", "#ED80A2", "#F6D24A",
                          "#E34D63", "#61C7FA", "#7014F5", "#EB7068", "#84B4EB", "#4088AD", "#B8D6FA", "#C38D5D",
                          "#A0ACF9", "#7CB0AA", "#F6D489", "#88997A", "#F1AF8A", "#2D4B7B", "#5FAF9F", "#D46D7F"]

    static func nextColour(used: [String]) -> String {
        palette.first { !used.contains($0) } ?? palette[used.count % palette.count]
    }
}

// MARK: - Tip under the first log

/// "Nice start", above a new person's first log. It waits for that log, and goes once they close it.
/// Main thread only.
final class MacFirstLogTip: ObservableObject {
    static let shared = MacFirstLogTip()
    private static let key = "macFirstLogTip"

    @Published private(set) var isActive: Bool

    private init() {
        isActive = dimeDefaults?.bool(forKey: Self.key) ?? false
    }

    func waitForFirstLog() {
        dimeDefaults?.set(true, forKey: Self.key)
        isActive = true
    }

    func dismiss() {
        dimeDefaults?.removeObject(forKey: Self.key)
        isActive = false
    }
}

struct FirstLogTipCard: View {
    @ObservedObject private var tip = MacFirstLogTip.shared
    let hasLogs: Bool

    var body: some View {
        if tip.isActive && hasLogs {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nice start").font(.system(size: 13, weight: .semibold))
                    Text("Double-click a transaction or press Return to edit it, and press Delete to remove it. Dime is in your menu bar too, so you can log an expense without opening this window.")
                        .font(.system(size: 12.5)).foregroundStyle(DM.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { tip.dismiss() } label: {
                    DimeIcon("xmark", size: 13).foregroundStyle(DM.tertiary).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(DM.track, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// MARK: - Views

struct MacOnboardingView: View {
    @ObservedObject var onboarding: MacOnboarding
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController

    var body: some View {
        Group {
            switch onboarding.step {
            case .welcome: WelcomeStep(onboarding: onboarding)
            case .importing: ImportingStep(onboarding: onboarding)
            case .accounts: AccountsStep(onboarding: onboarding)
            case .categories: CategoriesStep(onboarding: onboarding)
            case .reminders: RemindersStep(onboarding: onboarding) {
                onboarding.finish(setUp: true)
                // Their first log, straight away.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.editor = EditorRequest() }
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DM.background)
        .background(WindowConfigurator())
        .ignoresSafeArea(.container, edges: .top)
        .toggleStyle(DimeSwitchStyle())
        .animation(.easeInOut(duration: 0.2), value: onboarding.step)
    }
}

/// A step's frame: its name centred at the top, its content in a column, and its buttons along the bottom.
private struct StepFrame<Content: View, Leading: View, Center: View, Trailing: View>: View {
    var title = ""
    @ViewBuilder var content: Content
    @ViewBuilder var leading: Leading
    /// A secondary action, such as New Account, centred on the window rather than in the space between the
    /// leading and trailing buttons, which differ in width.
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .frame(height: 52)
                .frame(maxWidth: .infinity)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                leading
                Spacer()
                trailing
            }
            .overlay { center }
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .frame(height: 68)
        }
    }
}

extension StepFrame where Center == EmptyView {
    init(title: String = "", @ViewBuilder content: () -> Content, @ViewBuilder leading: () -> Leading,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, content: content, leading: leading, center: { EmptyView() }, trailing: trailing)
    }
}

private struct LinkButton: View {
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { DimeIcon(icon, size: 12) }
                Text(title)
            }
            .font(.system(size: 13))
            .foregroundStyle(DM.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct WelcomeStep: View {
    @ObservedObject var onboarding: MacOnboarding

    var body: some View {
        StepFrame {
            VStack(spacing: 0) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                Text("Dime").font(.system(size: 30, weight: .bold)).padding(.top, 14)
                Text("The simple, private expense tracker").font(.system(size: 14)).foregroundStyle(DM.secondary).padding(.top, 4)
                HStack(alignment: .top, spacing: 40) {
                    feature(icon: "list.bullet.rectangle.portrait", colour: "#EC7A58", title: "Log in seconds",
                            detail: "Press ⌘N, or add from the menu bar without opening Dime.")
                    feature(icon: "chart.bar.xaxis", colour: "#279AF4", title: "See where it goes",
                            detail: "Spending by day, category and account, over any period.")
                    feature(icon: "target", colour: "#1DB173", title: "Plan ahead",
                            detail: "Budgets, savings goals and debts, in any currency.")
                }
                .fixedSize()
                .padding(.top, 40)
                HStack(spacing: 6) {
                    Image(systemName: "lock").font(.system(size: 11))
                    Text("No sign-up, no ads. Your data stays in your iCloud.")
                }
                .font(.system(size: 12.5))
                .foregroundStyle(DM.tertiary)
                .padding(.top, 36)
            }
        } leading: {
            EmptyView()
        } trailing: {
            Button("Get Started") { onboarding.getStarted() }
                .buttonStyle(PrimaryButtonStyle(wide: true))
                .keyboardShortcut(.defaultAction)
        }
    }

    private func feature(icon: String, colour: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(dimeColour: colour).opacity(0.16))
                .frame(width: 36, height: 36)
                .overlay(DimeIcon(icon, size: 18).foregroundStyle(Color(dimeColour: colour)))
            Text(title).font(.system(size: 13.5, weight: .semibold)).padding(.top, 12)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
        // Each column is as wide as its text, not a third of the row: equal frames with left-aligned text that
        // stops short leave empty space on the right, which pulled the block off centre under the icon.
        .frame(width: Self.columnWidth(title: title, detail: detail), alignment: .leading)
    }

    /// The widest line of the title, or of the detail once wrapped to at most 200 pt, so three fit the narrowest window.
    private static func columnWidth(title: String, detail: String) -> CGFloat {
        let maximum: CGFloat = 200
        let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: 12.5)
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            NSAttributedString(string: text, attributes: [.font: font])
                .boundingRect(with: NSSize(width: maximum, height: .greatestFiniteMagnitude),
                              options: [.usesLineFragmentOrigin, .usesFontLeading]).width
        }
        return min(maximum, ceil(max(36, width(title, titleFont), width(detail, detailFont))) + 1)
    }
}

private struct ImportingStep: View {
    @ObservedObject var onboarding: MacOnboarding

    var body: some View {
        StepFrame {
            VStack(spacing: 0) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                if onboarding.transactionCount > 0 {
                    Text("Bringing in your data from iCloud").font(.system(size: 15, weight: .semibold)).padding(.top, 20)
                    Text("You already use Dime on another device. Everything will be here in a moment, so there’s nothing to set up.")
                        .font(.system(size: 13)).foregroundStyle(DM.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 5)
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(onboarding.transactionCount.formatted()) transaction\(onboarding.transactionCount == 1 ? "" : "s") so far")
                            .monospacedDigit()
                    }
                    .font(.system(size: 12)).foregroundStyle(DM.secondary)
                    .padding(.top, 20)
                } else {
                    Text("Checking iCloud for your data").font(.system(size: 15, weight: .semibold)).padding(.top, 20)
                    ProgressView().controlSize(.small).padding(.top, 16)
                }
            }
            .padding(.bottom, 40)
        } leading: {
            EmptyView()
        } trailing: {
            EmptyView()
        }
    }
}

private struct AccountsStep: View {
    @ObservedObject var onboarding: MacOnboarding
    @EnvironmentObject private var model: MacModel

    @State private var currency = dimeDefaults?.string(forKey: "currency") ?? Locale.current.currency?.identifier ?? "USD"
    @State private var mainBalance = ""
    @State private var added: [MacOnboardingAccount] = []
    /// The account name being typed, so New Account goes straight to the new row's name.
    @FocusState private var focusedName: UUID?
    @State private var suggestions = [
        MacOnboardingAccount(name: String(localized: "Cash"), symbol: "banknote"),
        MacOnboardingAccount(name: String(localized: "Debit Card"), symbol: "creditcard"),
        MacOnboardingAccount(name: String(localized: "Credit Card"), symbol: "creditcard"),
        MacOnboardingAccount(name: String(localized: "Savings"), symbol: "building.columns"),
    ]

    private var currencies: [(String, String)] {
        let codes = Set(Locale.commonISOCurrencyCodes).union([currency])
        return codes.map { code in (code, "\(Locale.current.localizedString(forCurrencyCode: code) ?? code) (\(code))") }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    var body: some View {
        StepFrame(title: "Accounts") {
            #if DEBUG
            let _ = fillForScreenshots()
            #endif
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    group {
                        HStack(spacing: 12) {
                            tile(text: MoneyText.symbol(for: currency), colour: "#1DB173")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Primary currency").font(.system(size: 13))
                                Text("Used for Main and for totals across your accounts.").font(.system(size: 11.5)).foregroundStyle(DM.secondary)
                            }
                            Spacer(minLength: 12)
                            MenuField(options: currencies, selection: $currency).frame(width: OnboardingCard.fieldWidth + 60)
                        }
                        .padding(.vertical, OnboardingCard.inset)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        header("Accounts")
                        group {
                            OnboardingAccountRow(symbol: "wallet.bifold", name: .constant(MainAccount.name), balance: $mainBalance,
                                                 currency: currency, focusedName: $focusedName)
                            ForEach($added) { $entry in
                                Rectangle().fill(DM.line).frame(height: 1)
                                OnboardingAccountRow(symbol: entry.symbol, name: $entry.name, balance: $entry.balance, currency: currency,
                                                     id: entry.id, focusedName: $focusedName) {
                                    withAnimation(.easeOut(duration: 0.2)) { remove(entry) }
                                }
                                .transition(.opacity)
                            }
                        }
                        Text("Anything not in another account is in Main. You can rename Main, but not delete it.")
                            .font(.system(size: 11.5)).foregroundStyle(DM.secondary).padding(.leading, OnboardingCard.inset)
                    }

                    if !suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            header("Suggested")
                            group {
                                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                                    if index > 0 { Rectangle().fill(DM.line).frame(height: 1) }
                                    SuggestedAccountRow(suggestion: suggestion) {
                                        withAnimation(.easeOut(duration: 0.2)) {
                                            suggestions.removeAll { $0.id == suggestion.id }
                                            added.append(suggestion)
                                        }
                                    }
                                    .transition(.opacity)
                                }
                            }
                        }
                    }
                }
                .frame(width: 520)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        } leading: {
            Button("Back") { onboarding.back() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
        } center: {
            LinkButton(title: "New Account", icon: "plus") {
                let account = MacOnboardingAccount(name: "", symbol: "wallet.bifold")
                added.append(account)
                DispatchQueue.main.async { focusedName = account.id }
            }
        } trailing: {
            Button("Continue") {
                onboarding.saveAccounts(currency: currency, mainBalance: AmountInput.parseSigned(mainBalance), accounts: added)
            }
            .buttonStyle(PrimaryButtonStyle(wide: true))
            .keyboardShortcut(.defaultAction)
        }
    }

    #if DEBUG
    /// `-macOnboardingSample`: three accounts with long names and large balances, for screenshots of the page.
    private func fillForScreenshots() {
        guard ProcessInfo.processInfo.arguments.contains("-macOnboardingSample"), added.isEmpty, mainBalance.isEmpty else { return }
        DispatchQueue.main.async {
            mainBalance = "12450.75"
            suggestions.removeAll { $0.symbol == "banknote" || $0.symbol == "building.columns" }
            added = [
                MacOnboardingAccount(name: String(localized: "Cash"), symbol: "banknote", balance: "180"),
                MacOnboardingAccount(name: "Joint everyday account with Sam", symbol: "building.columns", balance: "-1250000.5"),
                MacOnboardingAccount(name: String(localized: "Savings"), symbol: "building.columns", balance: ""),
            ]
        }
    }
    #endif

    private func remove(_ entry: MacOnboardingAccount) {
        added.removeAll { $0.id == entry.id }
        if ["banknote", "creditcard", "building.columns"].contains(entry.symbol), !entry.name.isEmpty {
            suggestions.append(MacOnboardingAccount(name: entry.name, symbol: entry.symbol))
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(DM.secondary).padding(.leading, OnboardingCard.inset)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, OnboardingCard.inset)
            .background(DM.background, in: RoundedRectangle(cornerRadius: OnboardingCard.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: OnboardingCard.radius, style: .continuous).strokeBorder(DM.line, lineWidth: 1))
    }

    private func tile(text: String, colour: String) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(dimeColour: colour).opacity(0.16))
            .frame(width: 28, height: 28)
            .overlay(Text(text).font(.system(size: 13, weight: .bold)).foregroundStyle(Color(dimeColour: colour)))
    }
}

/// The onboarding cards' one spacing system: content 12 pt from every edge of a row (28 pt icons and fields in
/// 52 pt rows), and every amount field the same width, so their right edges line up and nothing moves when a row
/// is added or removed.
enum OnboardingCard {
    static let inset: CGFloat = 12
    static let radius: CGFloat = 12
    static let fieldWidth: CGFloat = 140
}

/// An account in onboarding: its icon, name and starting balance. Hovering over the icon of one that can be removed
/// turns it into a remove button; the row's context menu and VoiceOver offer Remove too.
private struct OnboardingAccountRow: View {
    let symbol: String
    @Binding var name: String
    @Binding var balance: String
    let currency: String
    var id: UUID?
    var focusedName: FocusState<UUID?>.Binding
    var onRemove: (() -> Void)?
    @State private var isHovering = false

    /// While the pointer is over the row or its name is being typed.
    private var showsRemove: Bool { isHovering || (id != nil && focusedName.wrappedValue == id) }

    var body: some View {
        HStack(spacing: 12) {
            if let onRemove {
                Button(action: onRemove) {
                    ZStack {
                        SymbolTile(symbol: symbol, size: 28).opacity(showsRemove ? 0 : 1)
                        RoundedRectangle(cornerRadius: 28 * 0.3, style: .continuous)
                            .fill(DM.track)
                            .frame(width: 28, height: 28)
                            .overlay(DimeIcon("xmark", size: 12).foregroundStyle(DM.ink))
                            .opacity(showsRemove ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove")
                .accessibilityLabel(name.isEmpty ? "Remove account" : "Remove \(name)")
            } else {
                SymbolTile(symbol: symbol, size: 28)
            }
            if id != nil {
                TextField("Account name", text: $name).textFieldStyle(.plain).font(.system(size: 13))
                    .focused(focusedName, equals: id)
            } else {
                Text(name).font(.system(size: 13))
            }
            Spacer(minLength: 12)
            AmountField(text: $balance, currencyCode: currency, allowsNegative: true)
                .frame(width: OnboardingCard.fieldWidth)
                .accessibilityLabel(name.isEmpty ? "Balance" : "\(name) balance")
        }
        .padding(.vertical, OnboardingCard.inset)
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
        .contextMenu {
            if let onRemove { Button("Remove", role: .destructive, action: onRemove) }
        }
        .accessibilityAction(named: "Remove") { onRemove?() }
    }
}

/// A suggested account: click anywhere on the row to add it. The plus sits where the amount fields end.
private struct SuggestedAccountRow: View {
    let suggestion: MacOnboardingAccount
    let onAdd: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onAdd) {
            HStack(spacing: 12) {
                SymbolTile(symbol: suggestion.symbol, size: 28)
                Text(suggestion.name).font(.system(size: 13))
                Spacer()
                DimeIcon("plus", size: 14)
                    .foregroundStyle(isHovering ? DM.ink : DM.secondary)
                    .frame(width: 28, height: 28, alignment: .trailing)
            }
            .padding(.vertical, OnboardingCard.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
        .accessibilityLabel("Add \(suggestion.name)")
    }
}

private struct CategoriesStep: View {
    @ObservedObject var onboarding: MacOnboarding
    @EnvironmentObject private var data: DataController
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)]) private var categories: FetchedResults<Category>
    @State private var showsNew = false

    private struct Chip: Identifiable {
        let id: String
        let name: String
        let emoji: String
        let colour: String?
        let income: Bool
        var category: Category?
    }

    var body: some View {
        StepFrame(title: "Categories") {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    section("Expenses", income: false)
                    section("Income", income: true)
                }
                .frame(width: 560, alignment: .leading)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        } leading: {
            Button("Back") { onboarding.back() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
        } center: {
            LinkButton(title: "New Category", icon: "plus") { showsNew = true }
        } trailing: {
            Button("Continue") { onboarding.step = .reminders }
                .buttonStyle(PrimaryButtonStyle(wide: true))
                .keyboardShortcut(.defaultAction)
        }
        .sheet(isPresented: $showsNew) {
            NewCategorySheet { name, emoji, income in
                onboarding.addCategory(name: name, emoji: emoji, colour: nil, income: income)
                data.save()
            }
        }
    }

    private func section(_ title: String, income: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(DM.secondary)
            ChipFlow(spacing: 8) {
                ForEach(chips(income: income)) { chip in
                    ChipButton(name: chip.name, emoji: chip.emoji, colour: chip.colour, isOn: chip.category != nil) {
                        toggle(chip)
                    }
                }
            }
        }
    }

    /// The suggestions, each on when there's a category like it, then the person's other categories.
    private func chips(income: Bool) -> [Chip] {
        var remaining = categories.filter { $0.income == income && !$0.isDeleted }
        var chips: [Chip] = []
        for suggestion in income ? SuggestedCategory.incomes : SuggestedCategory.expenses {
            let name = NSLocalizedString(suggestion.name, comment: "category name")
            if let index = remaining.firstIndex(where: { $0.wrappedEmoji == suggestion.emoji || $0.wrappedName == name }) {
                let category = remaining.remove(at: index)
                chips.append(Chip(id: "suggestion-" + suggestion.name, name: category.wrappedName, emoji: category.wrappedEmoji,
                                  colour: category.wrappedColour, income: income, category: category))
            } else {
                let colour = income ? nil : MacOnboardingCategories.startingExpenses.first { $0.name == suggestion.name }?.colour
                chips.append(Chip(id: "suggestion-" + suggestion.name, name: name, emoji: suggestion.emoji, colour: colour, income: income))
            }
        }
        return chips + remaining.map {
            Chip(id: "own-" + $0.objectID.uriRepresentation().absoluteString, name: $0.wrappedName, emoji: $0.wrappedEmoji,
                 colour: $0.wrappedColour, income: income, category: $0)
        }
    }

    private func toggle(_ chip: Chip) {
        if let category = chip.category {
            // One with transactions in it, say from an import, stays.
            guard category.transactionCount == 0 else { return }
            data.deleteCategory(category, fate: .move(to: nil))
        } else {
            onboarding.addCategory(name: chip.name, emoji: chip.emoji, colour: chip.colour, income: chip.income)
        }
        data.save()
    }
}

private struct ChipButton: View {
    let name: String
    let emoji: String
    let colour: String?
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    private var tint: Color { colour.map { Color(dimeColour: $0) } ?? DM.secondary }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(emoji).font(.system(size: 15))
                SteadyText(name, size: 13, weight: .regular, selectedWeight: .medium, isSelected: isOn, verbatim: true).foregroundStyle(DM.ink)
                // One 12 pt slot for both symbols, so a chip keeps its width when it's turned on or off.
                ZStack {
                    DimeIcon("plus", size: 11).foregroundStyle(DM.tertiary).opacity(isOn ? 0 : 1)
                    DimeIcon("checkmark", size: 11).foregroundStyle(tint).opacity(isOn ? 1 : 0)
                }
                .frame(width: 12, height: 12)
            }
            .animation(.easeOut(duration: 0.15), value: isOn)
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(height: 30)
            .background(isOn ? tint.opacity(0.16) : (hovering ? DM.selection : DM.track), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Lays chips out in lines, wrapping like text.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

private struct NewCategorySheet: View {
    let onAdd: (String, String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var income = false

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !emoji.trimmingCharacters(in: .whitespaces).isEmpty
    }

    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Text("New Category").font(.system(size: 13, weight: .semibold))
            // The emoji is a tile that opens the picker, centred above the name, not a text field to type into.
            EmojiTileButton(emoji: $emoji, size: 64)
            VStack(spacing: 10) {
                Segmented(options: [(false, "Expense"), (true, "Income")], selection: $income, fills: true)
                FieldBox(isFocused: nameFocused) {
                    TextField("Name", text: $name)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .onSubmit { if canAdd { add() } }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 320)
        .background(DM.background)
        .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }

    private func add() {
        onAdd(name.trimmingCharacters(in: .whitespaces), emoji, income)
        dismiss()
    }
}

private struct RemindersStep: View {
    @ObservedObject var onboarding: MacOnboarding
    let onFinish: () -> Void

    @AppStorage("macDailyReminder") private var savedReminder = false
    @AppStorage("macDailyReminderTime") private var savedMinutes = 20 * 60
    @State private var dailyReminder = true
    @State private var minutes = 20 * 60

    private func timeText(_ minutes: Int) -> String {
        (Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
            .formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        StepFrame(title: "Reminders") {
            VStack(alignment: .leading, spacing: 24) {
                // The check-in as it will arrive.
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Log today’s spending").font(.system(size: 13, weight: .semibold))
                        Text("Take a moment to add what you spent today.").font(.system(size: 13))
                    }
                    Spacer(minLength: 12)
                    Text(timeText(minutes)).font(.system(size: 12)).foregroundStyle(DM.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(DM.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DM.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                .opacity(dailyReminder ? 1 : 0.4)

                VStack(alignment: .leading, spacing: 6) {
                    VStack(spacing: 0) {
                        SettingsRow(title: "Daily check-in", detail: "A nudge to log the day’s spending") {
                            Toggle("Daily check-in", isOn: $dailyReminder).labelsHidden()
                        }
                        Divider().overlay(DM.line)
                        SettingsRow(title: "Time") {
                            MenuField(options: stride(from: 6 * 60, through: 23 * 60, by: 30).map { ($0, timeText($0)) },
                                      selection: $minutes)
                                .frame(width: 120)
                                .disabled(!dailyReminder)
                                .opacity(dailyReminder ? 1 : 0.5)
                        }
                    }
                    .padding(.horizontal, OnboardingCard.inset)
                    .background(DM.background, in: RoundedRectangle(cornerRadius: OnboardingCard.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: OnboardingCard.radius, style: .continuous).strokeBorder(DM.line, lineWidth: 1))
                    Text("If Dime is on your iPhone too, you can keep reminders there and leave these off.")
                        .font(.system(size: 11.5)).foregroundStyle(DM.secondary).padding(.leading, OnboardingCard.inset)
                }
                Spacer()
            }
            .frame(width: 520)
            .padding(.top, 12)
        } leading: {
            Button("Back") { onboarding.back() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
        } trailing: {
            Button("Not Now", action: onFinish).buttonStyle(SecondaryButtonStyle())
            Button("Turn On Reminders") {
                savedMinutes = minutes
                // On only if the Mac lets Dime send notifications; Not Allowed leaves Settings as it was.
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    DispatchQueue.main.async {
                        if granted {
                            savedReminder = true
                            ReminderSettings.schedule(on: true, minutes: minutes)
                        }
                        onFinish()
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle(wide: true))
            .keyboardShortcut(.defaultAction)
            .disabled(!dailyReminder)
        }
    }
}
