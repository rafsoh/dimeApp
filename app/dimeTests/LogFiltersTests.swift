//
//  LogFiltersTests.swift
//  dimeTests
//
//  The iPhone Log's stacked filters: what each lets through, how they combine, and what typing in search suggests.
//

import CoreData
@testable import dime
import XCTest

final class LogFiltersTests: XCTestCase {
    private var context: NSManagedObjectContext { DataController.shared.container.viewContext }
    private var made: [NSManagedObject] = []
    private let converter = CurrencyConverter(mainCurrency: "USD")
    private let calendar = Calendar.current

    override func tearDownWithError() throws {
        made.forEach(context.delete)
        made = []
        try context.save()
    }

    @discardableResult
    private func make(_ note: String, amount: Double = 10, income: Bool = false, category: dime.Category? = nil, account: Account? = nil, on date: Date = .now.addingTimeInterval(-60)) -> Transaction {
        let transaction = Transaction(context: context)
        transaction.id = UUID()
        transaction.note = note
        transaction.amount = amount
        transaction.income = income
        transaction.category = category
        transaction.account = account
        transaction.date = date
        transaction.day = calendar.startOfDay(for: date)
        made.append(transaction)
        return transaction
    }

    /// Has its permanent ID already, as every category there is to pick does: filters hold on to it.
    private func category(_ name: String, income: Bool = false) -> dime.Category {
        let category = dime.Category(context: context)
        category.id = UUID()
        category.name = name
        category.emoji = "🧪"
        category.income = income
        category.order = 900
        category.dateCreated = .now
        made.append(category)
        try? context.obtainPermanentIDs(for: [category])
        return category
    }

    /// The notes that pass, among those made here.
    private func notes(_ filters: LogFilters, now: Date = .now) throws -> Set<String> {
        try context.save()
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = filters.predicate(in: context, now: now)
        return Set(try context.fetch(request)
            .filter { made.contains($0) && filters.passes($0, on: $0.wrappedDate, converter: converter) }
            .map(\.wrappedNote))
    }

    /// The total's size goes by how long the number is, not which digits are in it, so it holds still as it counts.
    func testTotalKeepsItsSizeAsItCounts() {
        func scale(_ text: String) -> CGFloat { NumberView.scale(toFit: text, in: 300, fontSize: 65) }
        XCTAssertEqual(scale("$111,111.11"), scale("$888,888.88"))
        XCTAssertLessThan(scale("$111,111.11"), scale("$11,111.11"))
        XCTAssertEqual(scale("$5"), 1)
        XCTAssertEqual(NumberView.scale(toFit: "$111,111.11", in: 0, fontSize: 65), 1)
    }

    func testKindsStackAndChoicesWithinOneAdd() throws {
        let food = category("zfood"), coffee = category("zcoffee")
        make("lunch #ztrip", amount: 30, category: food)
        make("dinner", amount: 80, category: food)
        make("latte #ztrip", amount: 5, category: coffee)
        make("no category", amount: 40)

        var filters = LogFilters()
        filters.base.categories = [.category(food.objectID)]
        XCTAssertEqual(try notes(filters), ["lunch #ztrip", "dinner"])
        filters.base.categories.insert(.category(coffee.objectID))
        XCTAssertEqual(try notes(filters), ["lunch #ztrip", "dinner", "latte #ztrip"])
        filters.base.tags = ["ztrip"]
        XCTAssertEqual(try notes(filters), ["lunch #ztrip", "latte #ztrip"])
        filters.base.minimum = 10
        XCTAssertEqual(try notes(filters), ["lunch #ztrip"])
        XCTAssertEqual(try notes({ var it = LogFilters(); it.base.categories = [.uncategorised]; return it }()), ["no category"])
    }

    func testAccountsAndTypes() throws {
        let account = Account(context: context)
        account.id = UUID()
        account.name = "zcard"
        made.append(account)
        make("main spending")
        make("card spending", account: account)
        make("card pay", income: true, account: account)

        var filters = LogFilters()
        filters.base.accounts = [account.key]
        XCTAssertEqual(filters.onlyAccount, account.key)
        XCTAssertEqual(try notes(filters), ["card spending", "card pay"])
        filters.toggle(.income)
        XCTAssertEqual(try notes(filters), ["card pay"])
        filters.base.accounts = [MainAccount.key]
        filters.toggle(.income)
        XCTAssertEqual(try notes(filters), ["main spending"])
    }

    func testDatesAndDaysOfTheWeek() throws {
        // Friday 6 March 2026, then the Saturday, then a Saturday in April.
        let friday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 6, hour: 12)))
        let saturday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: friday))
        let april = try XCTUnwrap(calendar.date(byAdding: .day, value: 28, to: saturday))
        make("friday", on: friday)
        make("saturday", on: saturday)
        make("april", on: april)
        let later = try XCTUnwrap(calendar.date(byAdding: .year, value: 1, to: april))

        var filters = LogFilters()
        filters.base.weekdays = [calendar.component(.weekday, from: saturday)]
        XCTAssertTrue(filters.needsReading)
        XCTAssertEqual(try notes(filters, now: later), ["saturday", "april"])

        let march = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        filters.show(.custom(march ... calendar.startOfDay(for: saturday)))
        XCTAssertEqual(try notes(filters, now: later), ["saturday"])
        filters.base.weekdays = []
        filters.show(.day(calendar.startOfDay(for: friday)))
        XCTAssertEqual(try notes(filters, now: later), ["friday"])
        // Nothing past now.
        filters.show(nil)
        XCTAssertEqual(try notes(filters, now: friday.addingTimeInterval(60)), ["friday"])
    }

    func testUpcomingAndDatesLetGoOfEachOther() throws {
        make("past")
        make("ahead", on: .now.addingTimeInterval(86_400))
        var filters = LogFilters()
        filters.show(.day(calendar.startOfDay(for: .now)))
        filters.toggleUpcoming()
        XCTAssertNil(filters.dates)
        XCTAssertEqual(try notes(filters), ["ahead"])
        filters.show(.day(calendar.startOfDay(for: .now)))
        XCTAssertFalse(filters.isUpcoming)
        XCTAssertFalse(filters.isEmpty)
        filters.show(nil)
        XCTAssertTrue(filters.isEmpty)
    }

    func testSearchNarrowsUpcoming() throws {
        make("znetflix past")
        make("znetflix ahead", on: .now.addingTimeInterval(86_400))
        make("zrent ahead", on: .now.addingTimeInterval(86_400))
        try context.save()
        var filters = LogFilters()
        filters.toggleUpcoming()

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = FutureListView.predicate(filters: filters, search: FilteredSearchView.Query("znetflix").predicate, in: context)
        XCTAssertEqual(try context.fetch(request).map(\.wrappedNote), ["znetflix ahead"])
    }

    func testTheResultAddsUpWhatPasses() throws {
        make("a #zsum", amount: 20)
        make("b #zsum", amount: 5)
        make("c #zsum", amount: 100, income: true)
        try context.save()
        var filters = LogFilters()
        filters.base.tags = ["zsum"]
        var result = LogFilterResult.read(filters, in: context, converter: converter)
        XCTAssertEqual([Double(result.count), result.spent.value, result.income.value], [3, 25, 100])
        XCTAssertNil(result.ids)
        filters.base.minimum = 10
        result = LogFilterResult.read(filters, in: context, converter: converter)
        XCTAssertEqual([Double(result.count), result.spent.value, result.income.value], [2, 20, 100])
        XCTAssertEqual(result.ids?.count, 2)
    }

    func testDeletedCategoriesLetGo() throws {
        let gone = category("zgone")
        try context.save()
        var filters = LogFilters()
        filters.base.categories = [.category(gone.objectID), .uncategorised]
        made.removeAll { $0 == gone }
        context.delete(gone)
        try context.save()
        XCTAssertEqual(filters.withoutMissing(in: context, accounts: []).base.categories, [.uncategorised])
    }

    // MARK: Search

    private func amounts(_ text: String) -> [Double?]? {
        LogFilterSuggestions.amounts(in: text, currencyCode: "USD", locale: Locale(identifier: "en_US")).map { [$0.from, $0.to] }
    }

    func testAmountsInWordsAndSigns() {
        XCTAssertEqual(amounts("over 50"), [50, nil])
        XCTAssertEqual(amounts("Over $1,200.50"), [1200.5, nil])
        XCTAssertEqual(amounts("> 50"), [50, nil])
        XCTAssertEqual(amounts("<=20"), [nil, 20])
        XCTAssertEqual(amounts("under 20"), [nil, 20])
        XCTAssertEqual(amounts("20-50"), [20, 50])
        XCTAssertNil(amounts("50"))
        XCTAssertNil(amounts("over the moon"))
        XCTAssertNil(amounts("2026-12-01"))
        XCTAssertNil(amounts("-50"))
    }

    func testNamesMatchFromTheStartOfAWord() {
        XCTAssertTrue(LogFilterSuggestions.matches("Eating Out", "out"))
        XCTAssertTrue(LogFilterSuggestions.matches("Café", "cafe"))
        XCTAssertTrue(LogFilterSuggestions.matches("外食費", "食"))
        XCTAssertFalse(LogFilterSuggestions.matches("Transport", "port"))
    }

    func testShortNamesInOtherScriptsAreSuggested() {
        XCTAssertTrue(LogFilterSuggestions.names("Transfer", "tra"))
        XCTAssertFalse(LogFilterSuggestions.names("Transfer", "tr"))
        XCTAssertTrue(LogFilterSuggestions.names("支出", "支出"))
        XCTAssertTrue(LogFilterSuggestions.names("이체", "이체"))
        XCTAssertTrue(LogFilterSuggestions.names("今後の予定", "今後"))
        XCTAssertFalse(LogFilterSuggestions.names("今後の予定", "今"))
        XCTAssertFalse(LogFilterSuggestions.names("Расход", "ра"))
    }

    func testSuggestionsAddToWhatIsOn() throws {
        let food = category("zfood")
        try context.save()
        var filters = LogFilters()
        filters.base.tags = ["ztrip"]
        func find(_ text: String, _ filters: LogFilters) -> [LogFilterSuggestion] {
            LogFilterSuggestions.find(text, adding: filters, in: context, accounts: [.main], tags: [NoteTag("ztrip"), NoteTag("zwork")], tracksIncome: true, currency: "USD")
        }
        let found = try XCTUnwrap(find("zfo", filters).first)
        XCTAssertEqual(found.title, "zfood")
        XCTAssertEqual(found.filters.base.categories, [.category(food.objectID)])
        XCTAssertEqual(found.filters.base.tags, ["ztrip"])
        // Already on, so not offered again.
        XCTAssertTrue(find("zfo", found.filters).isEmpty)
        XCTAssertEqual(find("#z", filters).map(\.title), ["#zwork"])
        XCTAssertEqual(find("over 50", filters).first?.isCertain, true)
    }

    /// What the Log's search finds, among what's made here.
    private func searched(_ text: String) throws -> Set<NSManagedObjectID> {
        try context.save()
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = FilteredSearchView.Query(text).predicate
        return Set(try context.fetch(request).filter { made.contains($0) }.map(\.objectID))
    }

    func testSearchingForTransferFindsTransfers() throws {
        let account = Account(context: context)
        account.id = UUID()
        account.name = "zsavings"
        made.append(account)
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 6, day: 12, hour: 12)))
        let id = UUID()
        let out = make("", amount: 500, on: day)
        let into = make("", amount: 500, income: true, account: account, on: day)
        out.transferID = id
        into.transferID = id
        let noted = make("zrent", amount: 200, on: day)
        noted.transferID = UUID()
        let adjustment = make("", amount: 5, on: day)
        adjustment.transferID = adjustment.id
        make("zlunch", on: day)
        let mentioned = make("ztransfer fee", on: day)
        try context.save()

        let transfers = Set([out, into, noted].map(\.objectID))
        XCTAssertEqual(try searched("transfer"), transfers.union([mentioned.objectID]))
        XCTAssertEqual(try searched("Transfers"), transfers)
        XCTAssertEqual(try searched("transf"), transfers.union([mentioned.objectID]))
        XCTAssertEqual(try searched(String(localized: "Transfer")).intersection(transfers), transfers)
        // With a date beside it.
        XCTAssertEqual(try searched("transfers 2024"), transfers)
        XCTAssertTrue(try searched("transfers 2023").isEmpty)
        // Two letters say too little to bring up every transfer.
        XCTAssertTrue(try searched("tr").isDisjoint(with: transfers))
    }

    func testTransferWordsInOtherLanguages() {
        XCTAssertTrue(TransactionTransferSearch.matches("trasferimenti", words: ["Trasferimento", "Trasferimenti"]))
        XCTAssertTrue(TransactionTransferSearch.matches("prevod", words: ["Převod", "Převody"]))
        XCTAssertTrue(TransactionTransferSearch.matches("转账", words: ["转账"]))
        XCTAssertFalse(TransactionTransferSearch.matches("转", words: ["转账"]))
        XCTAssertFalse(TransactionTransferSearch.matches("ment", words: ["Virement"]))
        XCTAssertFalse(TransactionTransferSearch.matches("transfer fee", words: ["Transfer"]))
        XCTAssertFalse(TransactionTransferSearch.matches(" ", words: ["Transfer"]))
    }

    // MARK: What the total says, and the dates it starts from

    func testCaptionLeavesOutWhatIsSaidElsewhere() throws {
        let food = category("zfood"), coffee = category("zcoffee")
        try context.save()
        func caption(_ filters: LogFilters) -> String { filters.caption(in: context, accounts: [.main], currency: "USD") }

        var filters = LogFilters()
        filters.show(LogDateFilter(InsightsPeriod(type: 2, start: calendar.startOfDay(for: .now))))
        filters.kinds = [.expense]
        XCTAssertEqual(caption(filters), "")

        filters.base.categories = [.category(food.objectID), .category(coffee.objectID)]
        XCTAssertEqual(caption(filters), "zcoffee, zfood")
        filters.base.tags = ["ztrip"]
        XCTAssertEqual(caption(filters), "zcoffee, zfood +1")
    }

    @MainActor
    func testOpeningSuggestsDatesThatOnlyCountWithSomethingElse() {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let saved = defaults?.object(forKey: "logInsightsTimeFrame")
        defer { defaults?.set(saved, forKey: "logInsightsTimeFrame") }
        // The total's menu counts from 1: this week is 2.
        defaults?.set(2, forKey: "logInsightsTimeFrame")

        let model = LogFilterModel()
        model.open()
        XCTAssertEqual(model.filters.dates?.frame, .week)
        XCTAssertFalse(model.isFiltering)
        model.close()
        XCTAssertTrue(model.filters.isEmpty)

        // Kept once there's something to go with them.
        model.open()
        model.filters.base.tags = ["ztrip"]
        XCTAssertTrue(model.isFiltering)
        model.close()
        XCTAssertEqual(model.filters.dates?.frame, .week)
        XCTAssertTrue(model.isFiltering)

        // Dates picked by hand count by themselves.
        model.clear()
        model.open()
        model.show(.day(calendar.startOfDay(for: .now)))
        XCTAssertTrue(model.isFiltering)
        model.close()
        XCTAssertTrue(model.isFiltering)

        // The total's all time suggests none.
        model.clear()
        defaults?.set(5, forKey: "logInsightsTimeFrame")
        model.open()
        XCTAssertTrue(model.filters.isEmpty)
    }

    /// The dates from before a filter are still there after it, however it's removed.
    @MainActor
    func testRemovingFiltersKeepsTheDates() {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let saved = defaults?.object(forKey: "logInsightsTimeFrame")
        defer { defaults?.set(saved, forKey: "logInsightsTimeFrame") }
        defaults?.set(5, forKey: "logInsightsTimeFrame")
        let month = LogDateFilter(InsightsPeriod(type: 2, start: InsightsPeriod.start(containing: .now, type: 2, firstDayOfMonth: 1)))

        let model = LogFilterModel()
        model.open()
        model.show(month)
        model.filters.base.tags = ["ztrip"]
        model.clear(keepsDates: true)
        XCTAssertTrue(model.filters.base.isEmpty)
        XCTAssertEqual(model.filters.dates, month)
        // With nothing else left to clear, they go as well.
        model.clear(keepsDates: true)
        XCTAssertTrue(model.filters.isEmpty)

        // Upcoming has none, and gives them back.
        model.show(month)
        model.toggleUpcoming()
        XCTAssertNil(model.filters.dates)
        model.toggleUpcoming()
        XCTAssertEqual(model.filters.dates, month)
        model.toggleUpcoming()
        model.clear(keepsDates: true)
        XCTAssertEqual(model.filters.dates, month)

        // Suggested ones still don't count by themselves, after closing and opening again too.
        defaults?.set(2, forKey: "logInsightsTimeFrame")
        model.clear()
        XCTAssertEqual(model.filters.dates?.frame, .week)
        model.filters.base.tags = ["ztrip"]
        model.close()
        model.open()
        model.filters.base.tags = []
        XCTAssertEqual(model.filters.dates?.frame, .week)
        XCTAssertFalse(model.isFiltering)
        model.close()
        XCTAssertTrue(model.filters.isEmpty)
    }

    /// One account picked from Balances shows its balance, which takes no dates.
    @MainActor
    func testOpeningFromBalancesSuggestsNoDates() {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let frame = defaults?.object(forKey: "logInsightsTimeFrame"), type = defaults?.object(forKey: "logInsightsType")
        defer {
            defaults?.set(frame, forKey: "logInsightsTimeFrame")
            defaults?.set(type, forKey: "logInsightsType")
        }
        defaults?.set(2, forKey: "logInsightsTimeFrame")
        defaults?.set(LogInsightsView.balancesType, forKey: "logInsightsType")

        let model = LogFilterModel()
        model.open()
        XCTAssertNil(model.filters.dates)
        model.filters.base.accounts = [MainAccount.key]
        model.close()
        var account = LogFilters()
        account.base.accounts = [MainAccount.key]
        XCTAssertEqual(model.filters, account)
    }

    func testHeadlinePicturesCategories() throws {
        let food = category("zfood"), coffee = category("zcoffee"), rent = category("zrent")
        try context.save()
        func headline(_ filters: LogFilters) -> LogFilters.Headline {
            filters.headline(in: context, accounts: [.main], currency: "USD")
        }
        var filters = LogFilters()
        filters.base.categories = [.category(food.objectID), .category(coffee.objectID)]
        filters.show(.day(.now))
        XCTAssertEqual(headline(filters).text, "zcoffee, zfood")
        XCTAssertEqual(headline(filters).categories.map(\.name), ["zcoffee", "zfood"])
        filters.base.categories.insert(.category(rent.objectID))
        filters.base.accounts = [MainAccount.key]
        XCTAssertEqual(headline(filters).text, "3 categories · \(MainAccount.name)")
        filters.base.categories = []
        XCTAssertEqual(headline(filters).text, MainAccount.name)
    }

    // MARK: Insights

    func testInsightsKeepsOneAccountApart() {
        var filters = LogFilters()
        filters.base.accounts = ["one"]
        filters.show(.day(.now))
        XCTAssertTrue(filters.insightsNarrowing.isEmpty)
        filters.base.accounts = ["one", "two"]
        XCTAssertEqual(filters.insightsNarrowing.base.accounts, ["one", "two"])
        filters.base.accounts = ["one"]
        filters.base.tags = ["trip"]
        XCTAssertEqual(filters.insightsNarrowing.base.tags, ["trip"])
        XCTAssertTrue(filters.insightsNarrowing.base.accounts.isEmpty)
    }

    func testInsightsOpensOnTheLogsDates() {
        var filters = LogFilters()
        let month = InsightsPeriod(type: 2, start: InsightsPeriod.start(containing: .now, type: 2, firstDayOfMonth: 1))
        filters.show(.period(month))
        XCTAssertEqual(filters.insightsPeriod(firstDay: nil, firstDayOfMonth: 1), month)

        // Insights has no days of its own.
        let today = calendar.startOfDay(for: .now)
        filters.show(.day(today))
        let week = filters.insightsPeriod(firstDay: nil, firstDayOfMonth: 1)
        XCTAssertEqual(week.type, 1)
        XCTAssertTrue(week.start <= today && today < week.end)

        filters.show(nil)
        let first = calendar.date(byAdding: .day, value: -40, to: today)!
        let all = filters.insightsPeriod(firstDay: first, firstDayOfMonth: 1)
        XCTAssertTrue(all.isCustom)
        XCTAssertEqual(all.start, first)
        XCTAssertEqual(all.dayCount, 41)
    }

    func testOnlyWhatInsightsHasGoesThere() {
        var filters = LogFilters()
        filters.kinds = [.expense]
        XCTAssertTrue(filters.fitsInsights)
        filters.kinds = [.expense, .transfer]
        XCTAssertFalse(filters.fitsInsights)
        filters.kinds = []
        filters.toggleUpcoming()
        XCTAssertFalse(filters.fitsInsights)
    }

    /// The dashboard, its bars and what they're made of all count only what passes.
    @MainActor
    func testInsightsCountsWhatPasses() throws {
        let food = category("zfood"), coffee = category("zcoffee")
        let day = calendar.startOfDay(for: .now)
        make("lunch", amount: 30, category: food, on: day)
        make("latte", amount: 5, category: coffee, on: day)
        make("cinema", amount: 40, on: day)
        try context.save()

        InsightsFilter.current = LogFilters()
        InsightsFilter.current.base.categories = [.category(food.objectID), .category(coffee.objectID)]
        defer { InsightsFilter.current = LogFilters() }

        let period = InsightsPeriod.custom(day...day)
        let data = InsightsDashboardData(period: period, dataController: .shared, incomeTracking: true, firstDay: day)
        XCTAssertTrue(data.isNarrowed)
        XCTAssertEqual(data.spent, 35, accuracy: 0.001)
        XCTAssertEqual(data.spentSide.stack.map(\.values), [[30], [5]])
        XCTAssertNil(data.setAside)

        InsightsFilter.current.base.minimum = 10
        let large = InsightsDashboardData(period: period, dataController: .shared, incomeTracking: true, firstDay: day)
        XCTAssertEqual(large.spent, 30, accuracy: 0.001)
        XCTAssertTrue(large.spentSide.stack.isEmpty)
    }
}
