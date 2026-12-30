//
//  MacDemo.swift
//  DimeMac
//
//  `-demoData empty -macDemo` fills the in-memory demo store with the data the Mac designs show: a week of
//  everyday spending ending today, six months of history, four accounts, budgets, two goals and two debts. For
//  screenshots only; it never runs against a real store.
//

import CoreData
import Foundation

enum MacDemo {
    static var isRequested: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        // Only with a real demo dataset, which opens an in-memory store: never seed anyone's own data. Release
        // builds never open the demo store, so the demo is off there whatever the arguments.
        #if DEBUG
        return arguments.contains("-macDemo") && DemoDataset(arguments: arguments) != nil
        #else
        return false
        #endif
    }

    /// `-storeShots` (with `-macDemo`) tunes the demo for the App Store screenshots: the week ends today, so the
    /// Log and Insights show seven full days whatever day the shots are taken, the week has more entries, and
    /// budgets are on track, and the main window opens at its default 1280 × 800 pt. Light or dark comes from
    /// `-demoColourScheme 1|2`, which the shared demo seed reads.
    static var isStoreShots: Bool {
        isRequested && ProcessInfo.processInfo.arguments.contains("-storeShots")
    }

    /// `-macTeaser` (with `-macDemo`) fills every day of the month and leaves rent out, so one bar doesn't dwarf the rest.
    static var isTeaser: Bool { isRequested && ProcessInfo.processInfo.arguments.contains("-macTeaser") }

    /// `-macDemoSet none` leaves the store empty, as for someone new. `-macDemoSet edge` adds what breaks layouts: long
    /// names, very large and foreign amounts, right-to-left text and wide emoji.
    private static var set: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-macDemoSet"), index + 1 < arguments.count else { return "" }
        return arguments[index + 1]
    }

    /// Settings the demo depends on, set before anything reads them.
    static func prepareDefaults() {
        guard isRequested else { return }
        dimeDefaults?.set("USD", forKey: "currency")
        dimeDefaults?.removeObject(forKey: CurrencyPreferences.recentCurrenciesKey)
        dimeDefaults?.set(1, forKey: "firstWeekday")
        dimeDefaults?.set(true, forKey: "showCents")
        dimeDefaults?.set(true, forKey: IncomeTracking.key)
        dimeDefaults?.set(false, forKey: AutoCategoryQueue.enabledKey)
        #if DEBUG
        AutoCategorizer.demoChooser = DemoCategoryChooser()
        #endif
        if isStoreShots {
            // The week starts tomorrow's weekday, so it runs from six days ago to today.
            // Shots can be taken at any hour, so the app's clock is moved to a time zone where it's about 9 PM:
            // the whole day's entries then sit under Today, at the times they were written for.
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC") ?? .current
            var offset = (21 - utc.component(.hour, from: Date())) * 3600
            if offset > 14 * 3600 { offset -= 86_400 } else if offset < -12 * 3600 { offset += 86_400 }
            // Set for the whole process (TZ), not only NSTimeZone.default: the seed and the formatters must agree.
            let hours = offset / 3600
            let name = hours > 0 ? "Etc/GMT-\(hours)" : "Etc/GMT+\(-hours)"
            setenv("TZ", name, 1)
            tzset()
            NSTimeZone.resetSystemTimeZone()
            if let zone = TimeZone(identifier: name) { NSTimeZone.default = zone }
            let today = Calendar.current.component(.weekday, from: Date())
            dimeDefaults?.set(today % 7 + 1, forKey: "firstWeekday")
        }
    }

    @MainActor
    static func seed(_ data: DataController) {
        if set == "none" { return }
        let context = data.container.viewContext
        let calendar = Calendar.current
        let now = Date()
        var order: Int64 = 0

        func category(_ name: String, _ emoji: String, _ colour: String, income: Bool = false) -> Category {
            let category = Category(context: context)
            category.id = UUID()
            category.name = name
            category.emoji = emoji
            category.colour = colour
            category.income = income
            category.order = order
            category.dateCreated = now
            order += 1
            return category
        }

        let food = category("Food", "🍜", "#EC7A58")
        let groceries = category("Groceries", "🛒", "#5FAF9F")
        let transport = category("Transport", "🚇", "#279AF4")
        let coffee = category("Coffee", "☕", "#C38D5D")
        let health = category("Health", "💊", "#E34D63")
        let fun = category("Entertainment", "🎬", "#ED80A2")
        let shopping = category("Shopping", "🛍️", "#C56AF7")
        let bills = category("Bills", "🏠", "#6E7BF1")
        let gifts = isTeaser ? category("Gifts", "🎁", "#E0A63A") : shopping
        let subscriptions = isTeaser ? category("Subscriptions", "🎧", "#4FB6C2") : fun
        let pets = isTeaser ? category("Pets", "🐶", "#A5785A") : shopping
        let trips = isTeaser ? category("Travel", "✈️", "#5B8DEF") : transport
        let salary = category("Salary", "💼", "#1DB173", income: true)

        let card = data.addAccount(named: "Card", symbol: "creditcard")
        let cash = data.addAccount(named: "Cash", symbol: "banknote")
        cash.startingBalance = 64.69
        let travel = data.addAccount(named: "Travel", symbol: "airplane")
        travel.currencyCode = "JPY"
        travel.startingBalance = 150_000

        /// `daysAgo` days before today at the time given, or a little before now for something logged today.
        func date(daysAgo: Int, hour: Int, minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            return min(at, now.addingTimeInterval(-Double(60 * (5 + hour))))
        }

        func add(_ note: String, _ category: Category, _ amount: Double, _ account: Account? = nil, daysAgo: Int, hour: Int, minute: Int = 0, income: Bool = false) {
            _ = data.insertTransaction(note: note, category: category, income: income, amount: amount, currencyCode: "USD",
                                       account: account, date: date(daysAgo: daysAgo, hour: hour, minute: minute))
        }

        // This week, as in the designs.
        add("Thai with Mia", food, 33.35, daysAgo: 0, hour: 19, minute: 40)
        add("Taxi home", transport, 14.45, daysAgo: 0, hour: 9, minute: 5)
        add("Oat latte", coffee, 4.80, cash, daysAgo: 0, hour: 8, minute: 20)
        _ = data.saveTransfer(from: .main, to: .account(cash), amount: 100, currencyCode: "USD",
                              date: date(daysAgo: 0, hour: 8, minute: 5), note: "ATM")
        add("Vitamins", health, 93.70, daysAgo: 1, hour: 11)
        add("Metro top-up", transport, 8.65, daysAgo: 1, hour: 9, minute: 5)
        add("Ramen", food, 18.40, card, daysAgo: 2, hour: 12, minute: 30)
        add("Cinema", fun, 19.20, card, daysAgo: 2, hour: 21, minute: 30)
        add("Pizza night", food, 61.75, daysAgo: 3, hour: 19, minute: 40)
        add("Metro card", transport, 8.65, daysAgo: 4, hour: 8, minute: 40)
        add("Flat white", coffee, 4.60, cash, daysAgo: 4, hour: 8, minute: 10)
        add("Bulk groceries", groceries, 39.75, daysAgo: 5, hour: 17, minute: 15)
        add("Headphones", shopping, 126.50, card, daysAgo: 8, hour: 14)
        add("Groceries", groceries, 82.30, card, daysAgo: 9, hour: 18)
        add("Dinner out", food, 72.60, card, daysAgo: 10, hour: 20)
        add("Dentist", health, 92.20, card, daysAgo: 11, hour: 10)
        if isTeaser {
            add("Sunday market", groceries, 46.20, card, daysAgo: 6, hour: 11)
            add("Brunch with Sam", food, 41.30, card, daysAgo: 6, hour: 13)
            add("Gift for Mum", gifts, 58.90, card, daysAgo: 7, hour: 15)
            add("Sushi lunch", food, 22.40, card, daysAgo: 7, hour: 12, minute: 45)
            add("Bookstore", shopping, 34.90, card, daysAgo: 4, hour: 17, minute: 30)
            add("Grocery run", groceries, 54.18, card, daysAgo: 2, hour: 18, minute: 25)
            for monthsAgo in 0...6 {
                guard let start = calendar.date(byAdding: .month, value: -monthsAgo, to: calendar.dateInterval(of: .month, for: now)?.start ?? now) else { continue }
                let regular: [(String, Category, Double, Int)] = [("Internet", bills, 45.0, 5), ("Electricity", bills, 62.0, 13), ("Music", subscriptions, 11.99, 2),
                                                      ("Films & series", subscriptions, 17.99, 9), ("Cloud storage", subscriptions, 9.99, 17), ("Newspaper", subscriptions, 14.0, 20)]
                for (note, category, amount, day) in regular {
                    guard let at = calendar.date(byAdding: .hour, value: 24 * day + 10, to: start), at < now else { continue }
                    _ = data.insertTransaction(note: note, category: category, income: false, amount: amount, currencyCode: "USD", date: at)
                }
            }
        }
        if isStoreShots {
            // A fuller week for the store, every day with something on it.
            add("Bagel & coffee", coffee, 7.25, cash, daysAgo: 1, hour: 8, minute: 15)
            add("Grocery run", groceries, 54.18, card, daysAgo: 1, hour: 18, minute: 25)
            add("Bubble tea", coffee, 6.50, cash, daysAgo: 2, hour: 15, minute: 10)
            add("Freelance design", salary, 650, daysAgo: 3, hour: 10, minute: 30, income: true)
            add("Music subscription", fun, 11.99, card, daysAgo: 3, hour: 7)
            add("Sushi lunch", food, 22.40, card, daysAgo: 3, hour: 12, minute: 45)
            add("Bookstore", shopping, 34.90, card, daysAgo: 4, hour: 17, minute: 30)
            add("Farmers market", groceries, 27.60, cash, daysAgo: 5, hour: 10, minute: 20)
            add("Yoga class", health, 18.00, daysAgo: 5, hour: 7, minute: 30)
            add("Brunch with Sam", food, 41.30, card, daysAgo: 6, hour: 11, minute: 30)
            add("Train to the coast", transport, 24.80, daysAgo: 6, hour: 9, minute: 10)
            add("Ice cream", food, 8.75, cash, daysAgo: 6, hour: 16, minute: 40)
        }

        // Six months of history before that: pay on the 1st, rent on the 3rd, and steady everyday spending.
        var seed: UInt64 = 42
        func random(_ range: ClosedRange<Double>) -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Double(seed >> 11) / Double(1 << 53)
            return ((range.lowerBound + unit * (range.upperBound - range.lowerBound)) * 100).rounded() / 100
        }
        for monthsAgo in 0...6 {
            guard let month = calendar.date(byAdding: .month, value: -monthsAgo, to: calendar.dateInterval(of: .month, for: now)?.start ?? now) else { continue }
            let payday = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: month) ?? month
            if payday < now {
                _ = data.insertTransaction(note: "Salary", category: salary, income: true, amount: 4200, currencyCode: "USD", date: payday)
            }
            if let rent = calendar.date(byAdding: .day, value: 2, to: payday), rent < now, monthsAgo > 0, !isTeaser {
                _ = data.insertTransaction(note: "Rent", category: bills, income: false, amount: 1650, currencyCode: "USD", date: rent)
            }
        }
        var everyday: [(String, Category, ClosedRange<Double>)] = [
            ("Lunch", food, 9...24), ("Groceries", groceries, 30...95), ("Metro", transport, 3...12), ("Coffee", coffee, 3.5...6),
            ("Dinner", food, 25...70), ("Pharmacy", health, 8...40), ("Movies", fun, 12...30), ("Online order", shopping, 20...120),
        ]
        if isTeaser {
            everyday = [
                ("Ramen", food, 15...24), ("Dinner with Mia", food, 38...74), ("Tacos", food, 12...22), ("Sushi", food, 24...48),
                ("Weekly shop", groceries, 48...92), ("Farmers market", groceries, 14...36), ("Bakery", groceries, 6...14),
                ("Metro", transport, 3...12), ("Taxi", transport, 11...26), ("Oat latte", coffee, 4.5...6.5), ("Flat white", coffee, 4...6),
                ("Pharmacy", health, 8...34), ("Yoga class", health, 18...22), ("Cinema", fun, 14...28), ("Concert", fun, 38...64),
                ("Bookstore", shopping, 14...38), ("New jacket", shopping, 60...110), ("Plants", shopping, 12...34),
                ("Birthday gift", gifts, 22...54), ("Dog food", pets, 24...42), ("Train tickets", trips, 26...58),
            ]
        }
        for daysAgo in 12...185 {
            let count = Int(random(isTeaser ? 1.6...4.2 : 1...3.99))
            for index in 0..<count {
                let item = everyday[Int(random(0...Double(everyday.count) - 0.01))]
                add(item.0, item.1, random(item.2), daysAgo: daysAgo, hour: 9 + index * 4, minute: 15)
            }
        }
        // What was there before Dime, so Main's balance reflects real savings.
        if let start = calendar.date(byAdding: .month, value: -7, to: now) {
            _ = data.insertTransaction(note: "Opening balance", category: salary, income: true, amount: 6200, currencyCode: "USD", date: start)
        }

        // Budgets.
        func budget(_ category: Category, _ amount: Double, type: Int16) {
            let budget = Budget(context: context)
            budget.id = UUID()
            budget.category = category
            budget.amount = amount
            budget.type = type
            // Distinct creation times keep the budgets in the same order on every page and every launch.
            budget.dateCreated = now.addingTimeInterval(Double(order))
            order += 1
            let component: Calendar.Component = type == 2 ? .weekOfYear : .month
            budget.startDate = calendar.dateInterval(of: component, for: now)?.start ?? now
        }
        // The store shots show budgets mostly on track, not three in the red.
        let roomy = isStoreShots
        let overall = MainBudget(context: context)
        overall.amount = 2500
        overall.type = 3
        overall.startDate = calendar.dateInterval(of: .month, for: now)?.start ?? now
        budget(food, roomy ? 800 : 400, type: 3)
        budget(groceries, roomy ? 550 : 500, type: 3)
        budget(coffee, roomy ? 25 : 15, type: 2)
        budget(health, roomy ? 350 : 80, type: 3)
        budget(transport, 250, type: 3)
        budget(fun, 150, type: 3)
        budget(shopping, roomy ? 650 : 406, type: 3)

        // Goals and debts.
        let deadline = calendar.date(byAdding: .month, value: 4, to: now)
        _ = data.addGoal(named: "Japan trip", symbol: "airplane", target: 3000, repeatsMonthly: false, deadline: deadline, alreadySaved: 1800)
        _ = data.addGoal(named: "Emergency fund", symbol: "umbrella", target: 10_000, repeatsMonthly: false, deadline: nil, alreadySaved: 4250)
        let carLoan = data.addDebt(named: "Car loan", symbol: "car", owed: 20_000, yearlyRate: 3.2, payment: 420)
        let studyLoan = data.addDebt(named: "Study loan", symbol: "graduationcap", owed: 20_000, yearlyRate: 0, payment: 300)
        let older = calendar.date(byAdding: .month, value: -8, to: now) ?? now
        _ = data.saveTransfer(from: .main, to: .account(carLoan), amount: 7600, currencyCode: "USD", date: older, note: "Car loan")
        _ = data.saveTransfer(from: .main, to: .account(studyLoan), amount: 14_200, currencyCode: "USD", date: older, note: "Study loan")
        _ = data.insertTransaction(note: "Opening balance", category: salary, income: true, amount: 21_800, currencyCode: "USD", date: older)

        if set == "edge" {
            let family = category("Family holidays, birthdays and school trips", "👨‍👩‍👧‍👦", "#279AF4")
            let arabic = category("مطاعم ومقاهي", "🇸🇦", "#E34D63")
            let savings = data.addAccount(named: "Joint savings account for the new house", symbol: "house")
            savings.startingBalance = 1_234_567_890.12
            let won = data.addAccount(named: "Seoul", symbol: "airplane")
            won.currencyCode = "KRW"
            won.startingBalance = 987_654_321
            add("Deposit for the house, first of three payments to the solicitor before completion", family, 12_345_678.90, savings, daysAgo: 0, hour: 7)
            add("عشاء مع العائلة في مطعم البحر", arabic, 245.50, daysAgo: 0, hour: 7, minute: 30)
            _ = data.insertTransaction(note: "Hanok stay", category: family, income: false, amount: 1_850_000, currencyCode: "KRW",
                                       account: won, date: date(daysAgo: 0, hour: 6, minute: 45))
            _ = data.insertTransaction(note: "Bakery", category: food, income: false, amount: 12.40, currencyCode: "EUR",
                                       date: date(daysAgo: 0, hour: 6, minute: 30))
            add("", food, 0.01, daysAgo: 0, hour: 6, minute: 15)
            budget(family, 9_999_999, type: 3)
            budget(arabic, 1000, type: 4)
            _ = data.addGoal(named: "Round-the-world trip with the whole family", symbol: "airplane", target: 2_500_000, repeatsMonthly: false,
                             deadline: deadline, alreadySaved: 1_234_567.89)
        }

        // `-demoGroups` puts Food, Groceries and Coffee in a group with its own budget, as on the iPhone.
        if ProcessInfo.processInfo.arguments.contains("-demoGroups") {
            let editor = CategoryGroupEditor(context: context)
            if let made = try? editor.makeGroup(name: "Eating & drinking", colour: nil, categories: [food, groceries, coffee]) {
                _ = editor.makeBudget(for: made.group, amount: 1400, type: 3,
                                      startDate: calendar.dateInterval(of: .month, for: now)?.start ?? now, accountScope: nil)
            }
        }

        data.save()
        data.refreshExchangeRates(force: true)
    }
}

#if DEBUG
/// Answers for Apple Intelligence, which build machines don't have: anything with "ticket" in it is Transport.
private struct DemoCategoryChooser: AutoCategoryChooser {
    func chooseCategory(for note: String, income: Bool, from options: [AutoCategoryOption]) async throws -> String? {
        try await Task.sleep(for: .seconds(2))
        return note.localizedCaseInsensitiveContains("ticket") ? options.first { $0.name == "Transport" }?.name : nil
    }
}
#endif
