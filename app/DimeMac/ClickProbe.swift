//
//  ClickProbe.swift
//  DimeMac
//
//  Debug only. `-demoData empty -macDemo -macClickProbe` makes the app click every control in each page's title row
//  and print whether anything happened, then quit. It covers the same ground as HeaderClickUITests for Macs that
//  can't sign a UI test runner. The clicks are ordinary mouse events put in the app's own queue, so they go through
//  the window's hit testing, where a title bar can swallow them. Add `-legacyToolbar` to try the old window.
//  It also does whole tasks, such as adding with filters on, and checks that what was added can be seen.
//

import AppKit
import SwiftUI

extension View {
    /// Lets the click probe find this control. Does nothing in Release.
    @ViewBuilder func clickProbe(_ name: String) -> some View {
        #if DEBUG
        if ClickProbe.isRequested { background(ProbeMarker(name: name)) } else { self }
        #else
        self
        #endif
    }
}

#if DEBUG
private final class MarkerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct ProbeMarker: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = MarkerView()
        ClickProbe.markers.append((name, WeakView(view)))
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WeakView {
    weak var view: NSView?
    init(_ view: NSView) { self.view = view }
}

@MainActor
enum ClickProbe {
    nonisolated static var isRequested: Bool {
        (ProcessInfo.processInfo.arguments.contains("-macClickProbe") || tourFolder != nil) && MacDemo.isRequested
    }

    /// `-macTour <folder>` walks through every page instead: it saves pictures of the window there, and switches between
    /// open rows quickly for a screen recording. "TOUR: …" lines say what's on screen when.
    nonisolated static var tourFolder: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-macTour"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    fileprivate static var markers: [(name: String, view: WeakView)] = []
    private static var hasStarted = false
    private static var menusOpened = 0
    private static var openMenu: NSMenu?
    private static var worked = 0
    private static var failed = 0

    static func startIfRequested(model: MacModel) {
        guard isRequested, !hasStarted else { return }
        hasStarted = true
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                menusOpened += 1
                openMenu = note.object as? NSMenu
            }
        }
        Task { @MainActor in
            if let tourFolder {
                await tour(model: model, folder: tourFolder)
                say("TOUR DONE")
                exit(0)
            }
            await run(model: model)
            say("PROBE DONE: \(worked) worked, \(failed) did nothing")
            exit(failed == 0 ? 0 : 1)
        }
    }

    private static func run(model: MacModel) async {
        await wait(3)
        guard let window = markers.compactMap({ $0.view.view?.window }).first else {
            failed += 1
            return say("PROBE: no window")
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await wait(0.5)
        say("PROBE: toolbar \(window.toolbar == nil ? "none" : "present"), active \(NSApp.isActive), key \(window.isKeyWindow)")

        for (width, hidesSidebar) in [(1280.0, false), (1280, true), (700, true), (700, false)] {
            window.setContentSize(NSSize(width: width, height: 640))
            await wait(1)
            await checkEveryPage("\(Int(width)) wide", model: model, window: window, hidesSidebar: hidesSidebar)
        }
        window.setContentSize(NSSize(width: 1100, height: 640))
        await wait(1)
        await checkFramesStayPut(model: model)
        await checkTasks(model: model, window: window)
        await checkJourneys(model: model, window: window)

        window.toggleFullScreen(nil)
        for _ in 0..<30 where !window.styleMask.contains(.fullScreen) { await wait(0.5) }
        await wait(2)
        if window.styleMask.contains(.fullScreen) {
            await checkEveryPage("full screen", model: model, window: window, hidesSidebar: true)
        } else {
            failed += 1
            say("PROBE: couldn't enter full screen")
        }
    }

    // MARK: Whole tasks

    /// Does things from start to finish with real clicks and keys, and checks that what was asked for is what happened
    /// and can be seen.
    private static func checkTasks(model: MacModel, window: NSWindow) async {
        let data = model.data
        func all() -> [Transaction] { model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture) }
        func named(_ name: String) -> Transaction? { all().first { $0.wrappedNote == name } }
        func isSeen(_ transaction: Transaction?) -> Bool {
            transaction.map { model.page == .log && model.logOrder.contains($0.objectID) && model.selectedID == $0.objectID } ?? false
        }
        func reset(_ page: MacPage = .log) async {
            model.closeOpenRow?()
            (model.logFilters, model.insightsFilters, model.search, model.span, model.offset) = (Filters(), Filters(), "", .month, 0)
            model.select(nil)
            await go(to: page, model)
        }
        /// Fills in New Transaction once it's open, and adds it with Return.
        func add(_ name: String, _ task: String, expecting check: @escaping () -> Bool) async {
            await expect("\(task): form opens") { window.attachedSheet != nil }
            guard let sheet = window.attachedSheet else { return }
            await expect("\(task): amount is ready to type in") { sheet.firstResponder is NSTextView }
            await wait(0.4)
            enter("12", in: sheet)
            enter("\t", in: sheet, code: 48)
            await wait(0.2)
            enter(name, in: sheet)
            await wait(0.2)
            enter("\r", in: sheet, code: 36)
            await expect("\(task): added and in sight") { window.attachedSheet == nil && named(name) != nil && check() }
        }
        say("TASKS: main window \(model.mainWindow === window), key \(window.isKeyWindow)")
        guard let card = data.accounts(of: .everyday).first(where: { $0.wrappedName == "Card" }),
              let food = data.getAllCategories(income: false).first(where: { $0.wrappedName == "Food" }) else {
            failed += 1
            return say("MISSING: demo account or category")
        }

        // Adding.
        await reset()
        model.offset = -60
        await wait(0.6)
        await click("newTransactionEmpty", "Task, New in an empty month", window) { window.attachedSheet != nil }
        await add("Probe empty month", "Task, add in an empty month") { model.offset == -60 && isSeen(named("Probe empty month")) }

        await reset()
        model.logFilters = Filters(accounts: [card.key], categories: [.category(food.objectID)])
        await wait(0.5)
        command("n", window)
        await add("Probe filtered", "Task, add with filters on") {
            isSeen(named("Probe filtered")) && model.logFilters.accounts == [card.key] && named("Probe filtered")?.category == food && named("Probe filtered")?.account == card
        }

        await reset()
        model.search = "Groceries"
        await wait(0.5)
        command("n", window)
        await add("Probe searched", "Task, add while searching") { isSeen(named("Probe searched")) && model.search.isEmpty }

        // A second New can't throw away what's being typed.
        await reset()
        command("n", window)
        await expect("Task, New opens") { window.attachedSheet != nil }
        await wait(0.4)
        let request = model.editor?.id
        if let sheet = window.attachedSheet {
            enter("7", in: sheet)
            command("n", sheet)
            command("3", sheet)
            await wait(0.6)
            await expect("Task, New again keeps the first") { model.editor?.id == request && request != nil && model.page == .log }
            enter("\u{1b}", in: sheet, code: 53)
            await expect("Task, Esc closes it") { window.attachedSheet == nil && model.editor == nil }
        }

        // Deleting.
        await reset()
        await click("logRow", "Task, select a row", window) { model.selectedID != nil }
        let rows = model.logOrder
        // The menu bar follows the selection a moment later.
        await wait(0.5)
        describeMenu("before delete", model, window)
        realCommand(51)
        await expect("Task, delete selects the next") { rows.count > 1 && model.logOrder == Array(rows.dropFirst()) && model.selectedID == rows[1] }
        if model.logOrder == rows {
            // Whether it's the shortcut or the item itself.
            describeMenu("after delete did nothing", model, window)
            let menu = NSApp.mainMenu?.items.first { $0.submenu?.title == String(localized: "Transaction") }?.submenu
            if let index = menu?.items.lastIndex(where: { !$0.isSeparatorItem }) { menu?.performActionForItem(at: index) }
            await wait(0.6)
        }
        say("TASKS: \(rows.count) rows, now \(model.logOrder.count), selected row \(model.selectedID.flatMap(model.logOrder.firstIndex(of:)).map(String.init) ?? "none")")
        await go(to: .accounts, model)
        let count = all().count
        realCommand(51)
        await wait(0.6)
        await expect("Task, delete on another page leaves the Log alone") { all().count == count }
        await go(to: .log, model)
        model.offset = -1
        await wait(0.5)
        say("TASKS: undo is \(window.undoManager?.undoMenuItemTitle ?? "missing")")
        command("z", window)
        await expect("Task, undo shows what came back") { all().count == count + 1 && model.offset == 0 && model.selectedID.map(model.logOrder.contains) ?? false }

        // Editing.
        await reset()
        if let row = model.logOrder.first(where: { model.transaction(with: $0)?.isTransfer == false }) {
            model.openRequest = row
            await wait(1)
            say("TASKS: typing in \(window.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "nothing")")
            enter("Probe typed ", in: window)
            await wait(0.5)
            await expect("Task, a space in a name stays in it") { (window.firstResponder as? NSTextView)?.string.contains("Probe typed ") ?? false }
            describeMenu("before duplicate", model, window)
            command("d", window)
            await expect("Task, duplicate takes what was just typed") { all().filter { $0.wrappedNote.contains("Probe typed") }.count == 2 }
            say("TASKS: named so: \(all().filter { $0.wrappedNote.contains("Probe") }.map(\.wrappedNote))")
        }
        await reset()
        if let row = model.logOrder.first(where: { model.transaction(with: $0)?.isTransfer == false }) {
            model.openRequest = row
            await wait(1)
            enter("Probe return ", in: window)
            await wait(0.3)
            enter("\r", in: window, code: 36)
            await expect("Task, Return saves and closes") { model.closeOpenRow == nil && all().contains { $0.wrappedNote.contains("Probe return") } }
        }
        if let day = model.calendar.date(byAdding: .day, value: 3, to: .now) {
            await reset()
            let future = data.newTransaction(note: "Probe upcoming", category: food, income: false, amount: 5, currencyCode: "USD", account: nil,
                                             date: day, repeatType: 0, repeatCoefficient: 1, delay: false)
            await wait(0.6)
            model.edit(future)
            await expect("Task, edit an upcoming one") { window.attachedSheet != nil }
            model.editor = nil
            await wait(0.8)
        }

        // Selecting several.
        await reset()
        tap("logRow", 1, window, at: 0.01)
        tap("logRow", 2, window, at: 0.01)
        await expect("Task, clicking pictures selects both") { model.selection == Set(model.logOrder[1 ... 2]) }
        tap("logRow", 2, window, at: 0.01)
        await expect("Task, clicking one again lets it go") { model.selection == [model.logOrder[1]] }
        model.select(nil)
        await wait(0.3)
        await click("logDay", "Task, a day's heading selects the day", window) { !model.selection.isEmpty && model.selection == Set(model.logOrder.prefix(model.selection.count)) }
        model.select(nil)
        await wait(0.3)
        drag("logRow", from: 0, to: 3, window)
        await expect("Task, dragging selects the rows it passes") { model.selection == Set(model.logOrder.prefix(4)) }
        let expenses = model.logOrder.compactMap { model.transaction(with: $0) }.filter { !$0.isTransfer && !$0.income }.prefix(3)
        model.logSelection.selected = Set(expenses.map(\.objectID))
        let homes = expenses.map(\.accountChoice.key)
        let days = expenses.map(\.wrappedDate)
        await wait(0.5)
        await clickToOpen("bulkCategory", "Task, category for several", window)
        await clickToOpen("bulkAccount", "Task, account for several", window)
        await clickToOpen("bulkDate", "Task, date for several", window)
        FloatingPanel.closeCurrent()
        await wait(0.4)
        model.setAccount(.account(card), of: Array(expenses), undoManager: window.undoManager)
        await expect("Task, several move to another account") { expenses.allSatisfy { $0.accountChoice.key == card.key } }
        await wait(0.3)
        command("z", window)
        await expect("Task, undo moves them back") { expenses.map(\.accountChoice.key) == homes }
        if let day = model.calendar.date(byAdding: .day, value: -1, to: days.min() ?? .now) {
            await wait(0.3)
            model.setDay(day, of: Array(expenses), undoManager: window.undoManager)
            await expect("Task, several move to another day") { expenses.allSatisfy { model.calendar.isDate($0.wrappedDate, inSameDayAs: day) } }
            await wait(0.3)
            command("z", window)
            await expect("Task, undo puts their days back") { expenses.map(\.wrappedDate) == days }
        }

        // A tag: started with its button, picked from the list, then filtered to and searched for.
        await reset()
        let untagged = model.logOrder.count
        model.editor = EditorRequest()
        await expect("Tag, form opens") { window.attachedSheet != nil }
        if let sheet = window.attachedSheet {
            func typed() -> String? { (sheet.firstResponder as? NSTextView)?.string }
            await expect("Tag, amount is ready to type in") { typed() != nil }
            await wait(0.4)
            enter("7", in: sheet)
            await click("addTag", "Tag, its button types a #", sheet) { typed() == "#" }
            await wait(0.5)
            enter("probetrip", in: sheet)
            await expect("Tag, the rest of its name goes after it") { typed() == "#probetrip" }
            await expect("Tag, a new one is offered") { shown("suggestion").count == 1 }
            if let list = shown("suggestion").first?.window {
                await click("suggestion", "Tag, a click adds it", list) { typed() == "#probetrip " && !shown("suggestion").contains { $0.window?.isVisible == true } }
            }
            say("PROBE: after the click the field has \"\(typed() ?? "no keyboard")\", \(shown("suggestion").filter { $0.window?.isVisible == true }.count) suggestions in sight, key window is the sheet: \(NSApp.keyWindow === sheet)")
            say("PROBE: macOS \(ProcessInfo.processInfo.operatingSystemVersionString), inline predictions \((sheet.firstResponder as? NSTextView).map { "\($0.inlinePredictionType.rawValue), corrects spelling \($0.isAutomaticSpellingCorrectionEnabled)" } ?? "unknown")")
            await wait(0.4)
            enter("Probe tagged", in: sheet)
            await expect("Tag, typing goes on after it") { typed() == "#probetrip Probe tagged" }
            enter("\r", in: sheet, code: 36)
        }
        func tagged() -> Transaction? { named("#probetrip Probe tagged") }
        await expect("Tag, added and in sight") { window.attachedSheet == nil && isSeen(tagged()) }
        await expect("Tag, its title leaves it out") { tagged().map(model.title) == "Probe tagged" && model.tags.first?.key == "probetrip" }
        await click("filter", "Tag, the filter panel lists it", window) { !shown("filterTag").isEmpty }
        await wait(0.4)
        if let panel = shown("filterTag").first?.window {
            await click("filterTag", "Tag, filtering to it", panel) { model.logFilters.tags == ["probetrip"] && model.logOrder == [tagged()?.objectID].compactMap { $0 } }
        }
        FloatingPanel.closeCurrent()
        await wait(0.4)
        await click("removeFilter", "Tag, its chip's cross shows everything again", window) { model.logFilters.isEmpty && model.logOrder.count == untagged + 1 }
        model.search = "#probet"
        await expect("Tag, a search with # finds it") { model.logOrder == [tagged()?.objectID].compactMap { $0 } }
        model.search = ""
        if let made = tagged() { data.deleteTransaction(made) }
        await wait(0.4)

        // Stacking filters, each with real clicks in the panel.
        await reset()
        let everything = model.logOrder.count
        await click("filter", "Task, filter panel opens", window) { !shown("filterCategory").isEmpty }
        await wait(0.4)
        if let panel = shown("filterCategory").first?.window {
            tap("filterCategory", 0, panel)
            await expect("Task, one category ticked") { model.logFilters.categories.count == 1 }
            tap("filterCategory", 1, panel)
            await expect("Task, a second category stacks") { model.logFilters.categories.count == 2 && panel.isVisible }
            tap("filterAccount", 1, panel)
            await expect("Task, an account stacks on them") { model.logFilters.accounts.count == 1 && model.logOrder.count < everything }
            tap("filterDay", 2, panel)
            await expect("Task, a day of the week stacks too") {
                let day = model.logFilters.weekdays.first
                return day != nil && model.logOrder.compactMap { model.transaction(with: $0) }.allSatisfy { model.calendar.component(.weekday, from: $0.wrappedDate) == day }
            }
        }
        FloatingPanel.closeCurrent()
        await wait(0.4)
        await click("clearFilters", "Task, Clear takes them all off", window) { model.logFilters.isEmpty && model.logOrder.count == everything }
        model.logFilters = Filters(categories: [.category(food.objectID)], minimum: 5)
        await wait(0.4)
        await click("removeFilter", "Task, a chip's cross takes off only that", window) { model.logFilters == Filters(minimum: 5) || model.logFilters == Filters(categories: [.category(food.objectID)]) }
        await click("addFilter", "Task, Filter in the row opens the panel", window) { !shown("filterCategory").isEmpty }
        FloatingPanel.closeCurrent()
        await wait(0.4)

        await checkViews(model: model, window: window, food: food)

        // From a month to its year and back, without the panel.
        await reset(.insights)
        await click("periodKinds", "Task, Year in the header", window, across: 0.92) { model.span == .year && model.offset == 0 }
        await click("periodKinds", "Task, Week in the header", window, across: 0.08) { model.span == .week && model.offset == 0 }
        model.span = .month
        model.offset = -1
        await wait(0.4)
        await click("periodKinds", "Task, last month's quarter", window, across: 0.6) {
            model.span == .quarter && model.interval().contains(model.interval(.month, offset: -1).start)
        }

        // Looking at several categories together.
        await reset(.insights)
        tap("insightsTick", 0, window, at: 0.5)
        await expect("Task, a category's picture ticks it") { model.insights.ticked.count == 1 && model.insights.opened == nil }
        tap("insightsTick", 2, window, at: 0.5)
        await expect("Task, a second one joins it") { model.insights.ticked.count == 2 }
        await wait(0.4)
        await click("insightsTickedLog", "Task, both show in the Log", window) { model.page == .log && model.logFilters.categories.count == 2 && !model.logOrder.isEmpty }
        await reset(.insights)
        model.insights.ticked = []
        await wait(0.4)
        if !shown("insightsPlace").isEmpty {
            tap("insightsPlace", 0, window)
            await expect("Task, a name finds its transactions") { model.page == .log && !model.search.isEmpty && !model.logOrder.isEmpty }
        }

        // Going from one page to another.
        await reset()
        await go(to: .plan, model)
        realCommand(33)
        await expect("Task, ⌘[ goes back") { model.page == .log }
        realCommand(30)
        await expect("Task, ⌘] goes forward") { model.page == .plan }
        if let old = model.transactions(in: model.interval(.month, offset: -3)).first(where: { !$0.isTransfer }) {
            await reset(.insights)
            model.showInLog(old)
            await expect("Task, Show in Log finds an older one") { model.offset == -3 && isSeen(old) }
        }
        await reset(.accounts)
        // Goals come after the everyday accounts.
        model.selectedAccountKey = data.accounts(of: .goal).first?.key ?? ""
        await wait(0.8)
        await click("moveMoney", "Task, Add Money", window) { window.attachedSheet != nil }
        if let sheet = window.attachedSheet {
            let before = all().count
            await wait(0.4)
            enter("25", in: sheet)
            await wait(0.3)
            enter("\r", in: sheet, code: 36)
            await expect("Task, money added to a goal") { window.attachedSheet == nil && all().count == before + 2 }
            await wait(0.5)
            command("z", window)
            await expect("Task, undo takes it out again") { all().count == before }
        }

        // A click just after a row opens never opens what has slid in where the next row was.
        await reset(.insights)
        model.insights.opened = nil
        await wait(0.8)
        if let next = shown("insightsRow").dropFirst(2).first {
            tap("insightsRow", 0, window)
            // At where the third row was, by the time the first has opened over it.
            tap(next, window)
            await wait(1)
            await expect("Task, a quick second click opens no transaction") { model.insights.opened != nil && shown("logOpen").isEmpty }
            model.insights.opened = nil
            await wait(0.6)
        }

        // An account that's gone doesn't leave the Log filtered to nothing.
        await reset()
        let temporary = data.addAccount(named: "Probe account")
        data.save()
        model.logFilters.accounts = [temporary.key]
        await wait(0.4)
        await go(to: .plan, model)
        model.logFilters = Filters()
        data.deleteAccount(temporary, fate: .delete)
        await wait(0.4)
        model.goBack()
        await expect("Task, back without a deleted account's filter") { model.page == .log && model.logFilters.isEmpty && !model.logOrder.isEmpty }
        await reset()
    }

    /// Whole journeys over more than one page or period: searching everything, transfers, picked dates, budgets.
    private static func checkJourneys(model: MacModel, window: NSWindow) async {
        let data = model.data
        func all() -> [Transaction] { model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture) }
        func isSeen(_ transaction: Transaction) -> Bool {
            model.page == .log && model.logOrder.contains(transaction.objectID) && model.selectedID == transaction.objectID
        }
        func reset(_ page: MacPage = .log) async {
            model.closeOpenRow?()
            (model.logFilters, model.insightsFilters, model.search, model.span, model.offset) = (Filters(), Filters(), "", .month, 0)
            model.select(nil)
            await go(to: page, model)
        }
        guard let card = data.accounts(of: .everyday).first(where: { $0.wrappedName == "Card" }),
              let food = data.getAllCategories(income: false).first(where: { $0.wrappedName == "Food" }),
              let past = model.calendar.date(byAdding: .month, value: -5, to: .now),
              let day = model.calendar.date(byAdding: .day, value: 4, to: .now) else {
            failed += 1
            return say("MISSING: journeys' account or category")
        }
        func new(_ name: String, on date: Date) -> Transaction {
            data.newTransaction(note: name, category: food, income: false, amount: 8, currencyCode: "USD", account: nil,
                                date: date, repeatType: 0, repeatCoefficient: 1, delay: false)
        }

        // A search finds something from months ago, and narrows to the month on screen.
        await reset()
        let old = new("Probe journey old", on: past)
        let recent = new("Probe journey recent", on: .now)
        model.search = "Probe journey"
        await expect("Journey, a search finds every period's") { model.logOrder == [recent.objectID, old.objectID] }
        await click("searchScope", "Journey, narrowed to the month", window, across: 0.85) { model.searchesPeriod && model.logOrder == [recent.objectID] }
        await click("searchScope", "Journey, back to all time", window, across: 0.1) { !model.searchesPeriod && model.logOrder.count == 2 }
        await click("previousPeriod", "Journey, another month while searching looks there", window) { model.offset == -1 && model.searchesPeriod && model.logOrder.isEmpty }
        model.search = ""
        await expect("Journey, the next search starts with everything") { !model.searchesPeriod }

        // Several changed in one period, undone from another.
        await reset()
        model.setCategory(food, of: [recent], undoManager: window.undoManager)
        let other = data.getAllCategories(income: false).first { $0 != food }
        if let other {
            model.setCategory(other, of: [recent], undoManager: window.undoManager)
            model.offset = -3
            await wait(0.5)
            command("z", window)
            await expect("Journey, undo shows what it changed back") { recent.category == food && isSeen(recent) }
        }

        // Added ahead of time while looking at dates of its own.
        model.show(DayRange(past, .now, calendar: model.calendar))
        await wait(0.4)
        let ahead = new("Probe journey ahead", on: day)
        model.show(ahead)
        await expect("Journey, an upcoming one shows from picked dates") { model.span == .month && model.selectedID == ahead.objectID }

        // A transfer, changed where it is.
        await reset()
        data.saveTransfer(editing: nil, from: .main, to: .account(card), amount: 40, currencyCode: "USD", date: .now,
                          note: "Probe transfer", repeatType: 0, repeatCoefficient: 1) { _ in }
        await wait(0.6)
        if let transfer = all().first(where: { $0.wrappedNote == "Probe transfer" && model.logOrder.contains($0.objectID) }) {
            func sides() -> [Double] { [transfer.wrappedAmount, transfer.transferCounterpart?.wrappedAmount ?? -1] }
            model.openRequest = transfer.objectID
            await expect("Journey, a transfer opens to edit") { model.closeOpenRow != nil }
            await wait(0.8)
            enter("Probe renamed ", in: window)
            await wait(0.3)
            enter("\r", in: window, code: 36)
            await expect("Journey, a transfer's note is saved on both sides") {
                transfer.wrappedNote.contains("Probe renamed") && transfer.transferCounterpart?.wrappedNote == transfer.wrappedNote && sides() == [40, 40]
            }
            await wait(0.4)
            command("z", window)
            await expect("Journey, undo puts both sides back") { transfer.wrappedNote == "Probe transfer" && transfer.transferCounterpart?.wrappedNote == "Probe transfer" }

            let form = TransactionForm()
            form.load(EditorRequest(editing: transfer.objectID), model: model, data: data)
            form.draft.amountText = "55"
            (form.draft.accountKey, form.draft.toAccountKey) = (form.draft.toAccountKey, form.draft.accountKey)
            let saved = form.save(undoManager: window.undoManager)
            await expect("Journey, a transfer's amount and direction change on both sides") {
                saved && sides() == [55, 55] && transfer.transferAccounts?.from?.key == card.key && transfer.transferAccounts?.to == .main
            }
            await wait(0.3)
            command("z", window)
            await expect("Journey, undo turns it round again") { sides() == [40, 40] && transfer.transferAccounts?.from == .main && transfer.transferAccounts?.to?.key == card.key }
            await wait(0.3)
            if let undo = window.undoManager, undo.canRedo { undo.redo() }
            await expect("Journey, redo changes it again") { sides() == [55, 55] }
            await wait(0.3)
            command("z", window)
            await wait(0.4)

            // Its day, from the selection bar.
            let date = transfer.wrappedDate
            if let earlier = model.calendar.date(byAdding: .day, value: -1, to: date) {
                model.setDay(earlier, of: [transfer], undoManager: window.undoManager)
                await expect("Journey, a transfer's sides move day together") {
                    model.calendar.isDate(transfer.wrappedDate, inSameDayAs: earlier) && transfer.transferCounterpart.map { model.calendar.isDate($0.wrappedDate, inSameDayAs: earlier) } ?? false
                }
                await wait(0.3)
                command("z", window)
                await expect("Journey, undo moves both back") { transfer.wrappedDate == date && transfer.transferCounterpart?.wrappedDate == date }
            }
        } else {
            failed += 1
            say("MISSING: the journeys' transfer")
        }

        // The next one starts in the account the last one used.
        await reset()
        AccountPreferences.record(.account(card))
        let next = TransactionForm()
        next.load(EditorRequest(), model: model, data: data)
        await expect("Journey, a new one starts in the last used account") { next.draft.accountKey == card.key }
        AccountPreferences.record(.main)

        // From a budget to what it was spent on.
        await reset(.plan)
        tap("planRow", 0, window)
        await wait(0.8)
        await click("budgetLog", "Journey, a budget's transactions show in the Log", window) { model.page == .log && model.logFilters.categories.count == 1 }
        await click("goBack", "Journey, back to the plan", window) { model.page == .plan }

        // Budgets in another order, and an earlier month of the overall one.
        await reset(.plan)
        func budgets() -> [NSManagedObjectID] { PlanContent(model: model).budgets.map(\.id) }
        let order = budgets()
        if order.count > 1, let row = marker("planRow") {
            await drag(row, by: row.bounds.height, window)
            await expect("Journey, a budget is dragged below the next") { budgets() == [order[1], order[0]] + order.dropFirst(2) }
            if let row = marker("planRow") { await drag(row, by: row.bounds.height, window) }
            await expect("Journey, and back") { budgets() == order }
            await expect("Journey, dragging doesn't open it") { marker("planOpen") == nil }
        }
        await click("overallHistory", "Journey, the overall budget's history opens", window) { marker("overallOpen") != nil }
        await wait(0.4)
        await click("budgetPeriod", "Journey, an earlier period shows in the Log", window) { model.page == .log && model.span == .month && model.offset == -1 && !model.logOrder.isEmpty }
        await click("goBack", "Journey, back to the plan again", window) { model.page == .plan }

        // The menu's pages bring a minimised window back.
        await reset()
        window.miniaturize(nil)
        for _ in 0 ..< 20 where !window.isMiniaturized { await wait(0.1) }
        realCommand(20)
        await expect("Journey, a page picked while minimised opens the window") { !window.isMiniaturized && model.page == .plan }
        window.deminiaturize(nil)
        await wait(1)
        window.makeKeyAndOrderFront(nil)
        await reset()
        for made in [old, recent, ahead] where !made.isGone { data.deleteTransaction(made) }
        await wait(0.3)
    }

    /// Waits up to two seconds for something to be so.
    private static func expect(_ name: String, _ check: () -> Bool) async {
        var isSo = check()
        for _ in 0 ..< 20 where !isSo {
            await wait(0.1)
            isSo = check()
        }
        if isSo { worked += 1 } else { failed += 1 }
        say("\(isSo ? "CLICKED" : "DEAD"): \(name)")
    }

    /// What the Transaction menu can do now, to tell a shortcut that didn't arrive from an item that's off.
    private static func describeMenu(_ moment: String, _ model: MacModel, _ window: NSWindow) {
        let menu = NSApp.mainMenu?.items.first { $0.submenu?.title == String(localized: "Transaction") }?.submenu
        say("TASKS: menus \(NSApp.mainMenu?.items.map { "\($0.submenu?.title ?? $0.title) \($0.submenu?.items.count ?? 0)" } ?? [])")
        if let menu {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
        }
        // The View menu too, to tell a stale Transaction menu from menus that don't follow the app at all.
        let view = NSApp.mainMenu?.items.first { $0.submenu?.title == String(localized: "View") }?.submenu
        view?.update()
        say("TASKS: view menu \(view?.items.map { "\($0.title) \($0.isEnabled ? "on" : "off")" } ?? []), page \(model.page), offset \(model.offset), back \(model.canGoBack)")
        let items = menu?.items.map { item in
            "\(item.title) \(item.isEnabled ? "on" : "off") \(item.keyEquivalent.unicodeScalars.map { String($0.value, radix: 16) }.joined())"
        }
        say("TASKS: \(moment), key is main \(NSApp.keyWindow === model.mainWindow), sheet \(window.attachedSheet != nil), acts on \(model.menuTransactions.count), menu \(items ?? [])")
    }

    private static func command(_ key: String, _ window: NSWindow, code: UInt16 = 0) {
        press(key, in: window, code: code, flags: .command)
    }

    /// ⌘ with a key by its place on the keyboard, made the way the keyboard does. A made-up ⌘⌫ carries the wrong
    /// character for the menu to match, so it would look broken when a real one isn't.
    private static func realCommand(_ code: CGKeyCode) {
        for isDown in [true, false] {
            guard let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: isDown) else { continue }
            key.flags = .maskCommand
            guard let event = NSEvent(cgEvent: key) else { continue }
            say("TASKS: real key \(code), characters \(event.charactersIgnoringModifiers?.unicodeScalars.map { String($0.value, radix: 16) } ?? [])")
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func enter(_ text: String, in window: NSWindow, code: UInt16 = 0) {
        for character in text { press(String(character), in: window, code: code, flags: []) }
    }

    private static func press(_ key: String, in window: NSWindow, code: UInt16, flags: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                                            isARepeat: false, keyCode: code) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    // MARK: Tour

    private static func tour(model: MacModel, folder: String) async {
        await wait(3)
        guard let window = markers.compactMap({ $0.view.view?.window }).first else { return say("TOUR: no window") }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await wait(0.5)
        func shot(_ name: String, of shown: NSWindow? = nil, after delay: Double = 0.6) async {
            await wait(delay)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l\((shown ?? window).windowNumber)", "\(folder)/\(name).png"]
            try? process.run()
            while process.isRunning { await wait(0.05) }
        }

        await go(to: .log, model)
        // Upcoming alone, closed, open, and in a narrow window; also at twice the size.
        if ProcessInfo.processInfo.arguments.contains("-demoUpcoming") {
            func both(_ name: String) async {
                await shot(name)
                guard let view = window.contentView?.superview,
                      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                    bytesPerRow: 0, bitsPerPixel: 0) else { return }
                bitmap.size = view.bounds.size
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name)-2x.png"))
            }
            await both("upcoming-closed")
            model.showsUpcoming = true
            await both("upcoming-open")
            window.setContentSize(NSSize(width: 700, height: 640))
            await wait(0.6)
            await both("upcoming-open-narrow")
            model.showsUpcoming = false
            await both("upcoming-closed-narrow")
            return
        }
        await point(at: "logRow", 1, window)
        await shot("log-hover")
        tap("logRow", 1, window)
        await shot("log-selected")
        tap("logRow", 1, window, times: 2)
        await shot("log-open")
        say("TOUR: name field \(editorPlace(window))")
        await rapidly("logRow", "Log", [4, 2, 5, 1, 3], window)
        await shot("log-after")
        model.closeOpenRow?()
        model.select(nil)
        await wait(0.6)
        await point(at: "logRow", 2, window, at: 0.015)
        await shot("log-picture-hover")
        await point(at: "logDay", 1, window)
        await shot("log-day-hover")
        say("TOUR: dragging from \(Date().timeIntervalSince1970)")
        drag("logRow", from: 4, to: 7, window)
        await shot("log-several")
        tap("bulkDate", 0, window)
        await wait(0.6)
        await shot("log-several-date", of: window.childWindows?.last)
        FloatingPanel.closeCurrent()
        await wait(0.3)
        model.select(nil)
        tap("logRow", 1, window)
        window.makeFirstResponder(nil)

        // A search over everything, and a transfer open to edit.
        model.closeOpenRow?()
        model.select(nil)
        model.search = "gro"
        await wait(0.4)
        await shot("log-search")
        model.search = ""
        await wait(0.4)
        if let transfer = model.logOrder.first(where: { model.transaction(with: $0).map(TransactionForm.canEdit) == true && model.transaction(with: $0)?.isTransfer == true })
            ?? model.transactions(in: DateInterval(start: .distantPast, end: .now)).first(where: { $0.isTransfer && TransactionForm.canEdit($0) })?.objectID {
            if let shown = model.transaction(with: transfer) { model.show(shown) }
            await wait(0.4)
            model.openRequest = model.selectedID
            await wait(0.8)
            await shot("log-transfer-open")
            model.closeOpenRow?()
            await wait(0.4)
        }
        model.editor = EditorRequest()
        await wait(0.8)
        await shot("editor-empty", of: window.attachedSheet)
        model.editor = nil
        await wait(0.6)

        // Adding from an empty period: the form starts in that period.
        model.offset = -60
        await wait(0.6)
        tap("newTransactionEmpty", 0, window)
        await wait(0.6)
        await shot("log-empty-new", of: window.attachedSheet)
        model.editor = nil
        model.offset = 0
        await wait(0.6)

        await go(to: .insights, model)
        await point(at: "insightsRow", 1, window)
        await shot("insights-hover")
        await rapidly("insightsRow", "Insights", [0, 2, 1, 3, 0], window)
        say("TOUR: after quick clicks, \(model.insights.opened == nil ? "DEAD: no category is open" : "the last category is open")")
        await shot("insights-open")
        // A busy machine can take a while to draw what the last of those clicks opened.
        for _ in 0 ..< 40 where shown("insightsEntry").isEmpty { await wait(0.1) }
        tap("insightsEntry", 0, window)
        await shot("insights-entry-open")
        say("TOUR: name field \(editorPlace(window))")
        await click("goBack", "back from Insights", window) { model.page == .log }
        await click("goForward", "forward to Insights", window) { model.page == .insights && model.insights.opened != nil }
        await shot("insights-returned")
        // Another length of period is there at once, with the open category closed: each pair looks the same. The last
        // pair doesn't, as the bars move from one month to the next.
        for (span, name) in [(Span.week, "week"), (.quarter, "quarter"), (.month, "month")] {
            model.show(span)
            await shot("insights-to-\(name)-first", after: 0.05)
            await shot("insights-to-\(name)-settled")
            tap("insightsRow", 0, window)
            await wait(0.6)
        }
        model.offset = -1
        await shot("insights-step-first", after: 0.05)
        await shot("insights-step-settled")
        model.offset = 0
        await wait(0.6)
        model.showInLog(.uncategorised)
        await shot("log-filtered")
        await click("goBack", "back from Show in Log", window) { model.page == .insights && model.insightsFilters.isEmpty }
        model.insights.opened = nil
        await wait(0.6)
        if let line = shown("insightsLine").first, let scroll = line.enclosingScrollView, let document = scroll.documentView {
            document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.height : 0))
            await wait(0.4)
        }
        tap("insightsLine", 0, window)
        await shot("insights-largest-open")
        await rapidly("insightsLine", "Insights largest", [2, 0, 3, 1], window)

        await go(to: .log, model)
        if let food = model.data.getAllCategories(income: false).first(where: { $0.wrappedName == "Food" }),
           let shopping = model.data.getAllCategories(income: false).first(where: { $0.wrappedName != "Food" }) {
            model.logFilters = Filters(accounts: [AccountChoice.main.key, model.everydayChoices.last?.key ?? ""],
                                       categories: [.category(food.objectID), .category(shopping.objectID)], minimum: 5)
            await shot("log-stacked")
            await click("filter", "tour, filter panel", window) { !shown("filterCategory").isEmpty }
            if let panel = shown("filterCategory").first?.window { await shot("log-filter-panel", of: panel) }
            FloatingPanel.closeCurrent()
            await wait(0.3)
            model.insightsFilters = model.logFilters
            await go(to: .insights, model)
            await shot("insights-stacked")
            model.logFilters = Filters()
            model.insightsFilters = Filters()
            await wait(0.3)
            for row in [0, 1, 3] {
                tap("insightsTick", row, window, at: 0.5)
                await wait(0.3)
            }
            await shot("insights-several")
            model.insights.ticked = []
            let size = window.frame
            window.setContentSize(NSSize(width: 1440, height: 1000))
            await shot("insights-wide")
            if let scroll = markers.filter({ $0.name == "insightsPlace" }).compactMap(\.view.view).first(where: { $0.window != nil })?.enclosingScrollView, let document = scroll.documentView {
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? 420 : document.bounds.height - 420))
                await wait(0.4)
                await point(at: "insightsPlace", 1, window)
                await shot("insights-place-hover")
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? 0 : document.bounds.height))
            }
            // Wide enough for the panels only without the sidebar: they come and go at once, with nothing half faded.
            window.setContentSize(NSSize(width: 1100, height: 1000))
            await wait(0.6)
            for name in ["insights-panels-in", "insights-panels-out"] {
                tap(model.sidebarVisible ? "hideSidebar" : "showSidebar", 0, window)
                await shot(name, after: 0.05)
            }
            window.setContentSize(NSSize(width: 1440, height: 1000))
            await wait(0.6)
            for row in [0, 1, 3] {
                tap("insightsTick", row, window, at: 0.5)
                await wait(0.3)
            }
            await shot("insights-wide-several")
            model.insights.ticked = []
            model.span = .year
            await wait(0.4)
            await shot("insights-year")
            if let scroll = shown("insightsYear").first?.enclosingScrollView, let document = scroll.documentView {
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? 420 : document.bounds.height - 420))
                await shot("insights-year-months")
            }
            model.span = .month
            window.setFrame(size, display: true)
        }

        // What repeats, for every kind of period.
        model.insights.showsRecurring = true
        await go(to: .insights, model)
        await shot("recurring-empty")
        model.data.seedDemoRecurring()
        try? model.context.save()
        await wait(1)
        await shot("recurring-month")
        await click("recurringDay", "tour, a day's charges", window) { !shown("recurringLine").isEmpty }
        if let day = shown("recurringLine").compactMap({ $0.window }).first(where: { $0 !== window }) { await shot("recurring-day", of: day) }
        FloatingPanel.closeCurrent()
        await click("recurringNext", "tour, next month's charges", window) { true }
        await shot("recurring-next-month")
        for (span, name) in [(Span.week, "week"), (.quarter, "quarter"), (.year, "year"), (.day, "today")] {
            model.span = span
            await wait(0.4)
            await shot("recurring-\(name)")
        }
        let today = Calendar.current.startOfDay(for: .now)
        for (days, name) in [(20, "custom-days"), (100, "custom-months"), (800, "custom-years")] {
            model.show(DayRange(Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today, today, calendar: model.calendar))
            await wait(0.4)
            await shot("recurring-\(name)")
        }
        model.span = .month
        model.offset = 0
        model.insights.showsRecurring = false

        await go(to: .plan, model)
        await point(at: "planRow", 0, window)
        await shot("plan-hover")
        await rapidly("planRow", "Plan", [0, 2, 1, 3, 0], window)
        await shot("plan-open")
        await click("overallHistory", "tour, the overall budget's history", window) { marker("overallOpen") != nil }
        await shot("plan-overall-open")
        await click("overallHistory", "tour, and closes", window) { marker("overallOpen") == nil }

        await go(to: .accounts, model)
        // The month before this one.
        await point(at: "netWorthChart", 0, window, at: 0.84)
        await shot("accounts-net-worth")
        // Hovering says which month a click goes to.
        tap("netWorthChart", 0, window, at: 0.84)
        await expect("Accounts, a month's net worth opens it in the Log") { model.page == .log && model.span == .month && model.offset < 0 }
        model.offset = 0
        await go(to: .accounts, model)
        await point(at: "accountRow", 0, window)
        await shot("accounts-hover")
        await rapidly("accountRow", "Accounts", [0, 2, 1, 3, 0, 1], window)
        await rapidly("accountRow", "Accounts, one row", [1, 1, 1, 1], window)
        await shot("accounts-open")
        tap("accountRow", 1, window)

        for (width, isHidden) in [(700.0, true), (700, false)] {
            window.setContentSize(NSSize(width: width, height: 640))
            await wait(0.6)
            if model.sidebarVisible == isHidden { model.toggleSidebar() }
            for page in [MacPage.log, .insights] {
                await go(to: page, model)
                if page == .log { model.logFilters.categories = [.uncategorised] }
                await shot("narrow-\(page.rawValue)-\(isHidden ? "hidden" : "shown")")
                model.logFilters = Filters()
                if page == .log {
                    model.search = "gro"
                    await shot("narrow-search-\(isHidden ? "hidden" : "shown")")
                    model.search = ""
                }
            }
            // A goal has the most buttons.
            await go(to: .accounts, model)
            tap("accountRow", 4, window)
            await shot("narrow-goal-\(isHidden ? "hidden" : "shown")")
            tap("accountRow", 4, window)
        }

        window.setContentSize(NSSize(width: 1280, height: 800))
        await tourViews(model: model, window: window, folder: folder)
        await EditorWalk.run(model: model, window: window, folder: folder)
        await EditorWalk.tags(model: model, window: window, folder: folder)
        await EditorWalk.accounts(model: model, window: window, folder: folder)
        await EditorWalk.periods(model: model, window: window, folder: folder)
        await EditorWalk.signs(model: model, window: window, folder: folder)

        // Opened by `-macSettings YES`.
        if let settings = NSApp.windows.first(where: { $0.isVisible && $0 !== window && $0.styleMask.contains(.titled) }) {
            settings.makeKeyAndOrderFront(nil)
            for tab in 0 ... 5 {
                UserDefaults.standard.set(tab, forKey: SettingsView.tabKey)
                await shot("settings-\(tab)", of: settings)
                guard !shown("categoryRow").isEmpty else { continue }
                await rapidly("categoryRow", "Categories", [0, 2, 1, 3, 1], settings)
                await shot("settings-category-open", of: settings)
                say("TOUR: name field \(editorPlace(settings))")
            }
            await EditorWalk.settings(settings, folder: folder)
        }
    }

    /// Where the text being edited sits in its field: anything but 0 down is out of line with the row.
    private static func editorPlace(_ window: NSWindow) -> String {
        guard let editor = window.firstResponder as? NSTextView, let clip = editor.superview as? NSClipView else { return "has no keyboard" }
        return "scrolled \(clip.bounds.origin), clip \(clip.frame), text \(editor.frame), field \(clip.superview?.frame ?? .zero)"
    }

    /// Clicks these rows a quarter of a second apart, counted from the top of those on screen now.
    private static func rapidly(_ id: String, _ name: String, _ rows: [Int], _ window: NSWindow) async {
        say("TOUR: \(name) from \(Date().timeIntervalSince1970)")
        // By the row, not the place: they move as others open.
        let views = shown(id)
        for row in rows where row < views.count {
            tap(views[row], window)
            await wait(0.25)
        }
        await wait(0.8)
        say("TOUR: \(name) to \(Date().timeIntervalSince1970)")
    }

    /// Presses on one row, moves over the ones between and lets go on another.
    private static func drag(_ id: String, from first: Int, to last: Int, _ window: NSWindow) {
        let views = shown(id)
        guard first < views.count, last < views.count else { return say("TOUR: no \(id) \(last)") }
        func middle(_ view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.width * 0.4, y: view.bounds.midY), to: nil) }
        let (start, end) = (middle(views[first]), middle(views[last]))
        func post(_ type: NSEvent.EventType, _ point: NSPoint) {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        post(.leftMouseDown, start)
        for step in 1 ... 20 {
            let part = CGFloat(step) / 20
            post(.leftMouseDragged, NSPoint(x: start.x, y: start.y + (end.y - start.y) * part))
        }
        post(.leftMouseUp, end)
    }

    private static func tap(_ id: String, _ row: Int, _ window: NSWindow, times: Int = 1, at part: CGFloat = 0.4) {
        let views = shown(id)
        if row < views.count { tap(views[row], window, times: times, at: part) } else { say("TOUR: no \(id) \(row)") }
    }

    private static func tap(_ view: NSView, _ window: NSWindow, times: Int = 1, at part: CGFloat = 0.4) {
        let point = view.convert(NSPoint(x: view.bounds.width * part, y: view.bounds.midY), to: nil)
        for count in 1 ... times {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count,
                                                  pressure: type == .leftMouseDown ? 1 : 0) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
    }

    private static func point(at id: String, _ row: Int, _ window: NSWindow, at part: CGFloat = 0.4) async {
        let views = shown(id)
        guard row < views.count, let screen = NSScreen.screens.first else { return say("TOUR: no \(id) \(row)") }
        let view = views[row]
        let place = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.width * part, y: view.bounds.midY), to: nil))
        CGWarpMouseCursorPosition(CGPoint(x: place.x, y: screen.frame.height - place.y))
        CGAssociateMouseAndMouseCursorPosition(1)
        // A warp alone doesn't say the pointer moved, so nothing after the first would be hovered.
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: place.x, y: screen.frame.height - place.y), mouseButton: .left)?
            .post(tap: .cghidEventTap)
        await wait(0.3)
    }

    /// The controls with this name that are on screen, top to bottom.
    private static func shown(_ name: String) -> [NSView] {
        markers.filter { $0.name == name }.compactMap(\.view.view).filter { $0.window != nil && !$0.visibleRect.isEmpty }
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    }

    private static func checkEveryPage(_ size: String, model: MacModel, window: NSWindow, hidesSidebar: Bool) async {
        // Each round leaves the sidebar as its own clicks put it.
        if model.sidebarVisible && hidesSidebar {
            await click("hideSidebar", "\(size), hide sidebar", window) { !model.sidebarVisible }
        } else if !model.sidebarVisible && !hidesSidebar {
            await click("showSidebar", "\(size), show sidebar", window) { model.sidebarVisible }
        }
        let name = "\(size), sidebar \(model.sidebarVisible ? "shown" : "hidden")"

        await go(to: .log, model)
        await periodControls("\(name), Log", model, window)
        await clickToOpen("filter", "\(name), Log filter", window)
        await wait(0.3)
        window.makeFirstResponder(nil)
        await click("search", "\(name), Log search", window) { window.firstResponder is NSTextView }
        window.makeFirstResponder(nil)
        await clickToOpen("newTransaction", "\(name), Log New", window)
        await click("logRow", "\(name), Log row, double-click", window, times: 2) { marker("logOpen") != nil }

        await go(to: .insights, model)
        await periodControls("\(name), Insights", model, window)
        await clickToOpen("filter", "\(name), Insights filter", window)
        await clickToOpen("share", "\(name), Insights share", window)
        await click("insightsRow", "\(name), Insights category", window) { marker("insightsOpen") != nil }
        await wait(0.6)
        // A group opens to its categories instead.
        if marker("insightsEntry") != nil {
            await click("insightsEntry", "\(name), Insights transaction", window) { marker("logOpen") != nil && model.page == .insights }
        }

        await go(to: .plan, model)
        await clickToOpen("newPlan", "\(name), Plan New", window)
        await click("planRow", "\(name), Plan budget", window) { marker("planOpen") != nil }

        await go(to: .accounts, model)
        await clickToOpen("newAccount", "\(name), Accounts New", window)
        // One left open by an earlier check closes first, which can scroll the page back under the pointer.
        if !model.selectedAccountKey.isEmpty {
            model.selectedAccountKey = ""
            await wait(0.6)
        }
        await click("accountRow", "\(name), Accounts row", window) { !model.selectedAccountKey.isEmpty }
        model.selectedAccountKey = ""
        await click("goBack", "\(name), back", window) { model.page == .plan }
        await click("goForward", "\(name), forward", window) { model.page == .accounts }

        if !model.sidebarVisible {
            for page in MacPage.allCases {
                await go(to: page, model)
                await click("showSidebar", "\(name), \(page) show sidebar", window) { model.sidebarVisible }
                if model.sidebarVisible {
                    model.toggleSidebar()
                    await wait(0.4)
                }
            }
        }
    }

    private static func periodControls(_ name: String, _ model: MacModel, _ window: NSWindow) async {
        await clickToOpen("periodButton", "\(name) period panel", window)
        let offset = model.offset
        await click("previousPeriod", "\(name) previous period", window) { model.offset == offset - 1 }
        await click("nextPeriod", "\(name) next period", window) { model.offset == offset }
    }

    /// The bar's controls keep their places for every week, month and year.
    private static func checkFramesStayPut(model: MacModel) async {
        await go(to: .log, model)
        let names = ["previousPeriod", "nextPeriod", "filter", "search", "newTransaction"]
        func frames() -> [NSRect] { names.map { marker($0).map { $0.convert($0.bounds, to: nil) } ?? .zero } }
        let (span, offset) = (model.span, model.offset)
        var first = frames()
        var moved: [String] = []
        for span in [Span.week, .month, .year] {
            model.span = span
            await wait(0.15)
            // The left arrow is as far away as this kind of period is wide.
            first[0] = frames()[0]
            for offset in stride(from: 0, through: -12, by: -1) {
                model.offset = offset
                await wait(0.15)
                for (index, frame) in frames().enumerated() where frame != first[index] {
                    moved.append("\(names[index]) at \(span) \(offset): \(first[index]) to \(frame)")
                }
            }
        }
        (model.span, model.offset) = (span, offset)
        if first.contains(.zero) || !moved.isEmpty { failed += 1 } else { worked += 1 }
        say("FRAMES: \(first.contains(.zero) ? "a control is missing" : moved.isEmpty ? "nothing moved" : moved.joined(separator: "; "))")
    }

    // MARK: Saved views

    private static func checkViews(model: MacModel, window: NSWindow, food: Category) async {
        func views() -> [SavedView] { model.savedViews.views }
        func names() -> [String] { views().map(\.name) }
        let only = Filters(categories: [.category(food.objectID)])
        model.closeOpenRow?()
        (model.logFilters, model.insightsFilters, model.search, model.span, model.offset) = (Filters(), Filters(), "", .month, 0)
        await go(to: .log, model)
        let everything = model.logOrder.count

        // Nothing to save yet, so New View asks for filters.
        await click("newView", "Views, New View opens the filters", window) { !shown("filterCategory").isEmpty }
        FloatingPanel.closeCurrent()
        await wait(0.4)

        model.logFilters = only
        await wait(0.5)
        await click("saveView", "Views, Save View opens its panel", window) { !shown("saveViewDone").isEmpty }
        await wait(0.4)
        if let panel = shown("saveViewDone").first?.window {
            await expect("Views, the name is ready to type in") { panel.firstResponder is NSTextView }
            await click("viewEmoji", "Views, the emoji opens the picker", panel) { shown("saveViewDone").isEmpty }
            FloatingPanel.closeCurrent()
            await wait(0.4)
        }
        await click("saveView", "Views, and again", window) { !shown("saveViewDone").isEmpty }
        await wait(0.4)
        if let panel = shown("saveViewDone").first?.window {
            await click("saveViewDone", "Views, Save adds it and opens it", panel) {
                names() == [food.wrappedName] && model.openViewID == views().first?.id && model.logFilters == only
            }
        }
        await wait(0.5)
        await expect("Views, it adds up what was spent") { views().first.flatMap { model.amount(of: $0) }?.amount ?? 0 > 0 }
        await click("viewAs-insights", "Views, its charts", window) { model.page == .insights && model.insightsFilters == only && model.openViewID != nil }
        await click("viewAs-log", "Views, its list", window) { model.page == .log && model.logFilters == only && model.openViewID != nil }

        // Changing its filters keeps the saved ones until Update View.
        model.logFilters.minimum = 20
        await wait(0.5)
        await click("resetView", "Views, Reset", window) { model.logFilters == only && !model.isViewChanged }
        model.logFilters.minimum = 20
        await wait(0.5)
        await click("updateView", "Views, Update View", window) { views().first?.minimum == 20 && !model.isViewChanged }
        await wait(0.3)
        command("z", window)
        await expect("Views, undo puts its filters back") { views().first?.minimum == nil && model.logFilters == only }

        await click("sidebar-log", "Views, Log leaves it", window) { model.openViewID == nil && model.logFilters.isEmpty && model.logOrder.count == everything }
        await click("savedView", "Views, its row opens it", window, across: 0.3) { model.openViewID != nil && model.logFilters == only }
        await click("goBack", "Views, Back leaves it", window) { model.openViewID == nil && model.logFilters.isEmpty }
        await click("goForward", "Views, Forward returns to it", window) { model.openViewID != nil && model.logFilters == only }
        await click("sidebar-plan", "Views, another page leaves it", window) { model.page == .plan && model.openViewID == nil }

        // One that always shows last month.
        await go(to: .log, model)
        (model.logFilters, model.offset) = (Filters(weekdays: [1, 7]), -1)
        await wait(0.4)
        model.saveView(name: "Probe fixed", emoji: "🎄", fixed: true, undoManager: window.undoManager)
        await wait(0.4)
        model.open(MacPage.log)
        await wait(0.4)
        await expect("Views, the Log keeps its month") { model.logFilters.isEmpty && model.offset == -1 }
        model.offset = 0
        if let fixed = views().last { model.open(fixed) }
        await expect("Views, a fixed one opens on its month") { model.offset == -1 && model.span == .month && !model.isViewChanged }

        // Moving the first below the second, with the pointer.
        let order = views().map(\.id)
        if let row = shown("savedView").max(by: { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }) {
            await drag(row, by: row.bounds.height * 1.1, window)
            await expect("Views, a drag moves one down") { views().map(\.id) == Array(order.reversed()) }
            await expect("Views, and doesn't open it") { model.openViewID == order.last }
            command("z", window)
            await expect("Views, undo moves it back") { views().map(\.id) == order }
        }

        // Deleting the one on screen, and undoing it.
        if let last = views().last {
            model.delete(last, undoManager: window.undoManager)
            await expect("Views, deleting the open one leaves it") { views().count == 1 && model.openViewID == nil && model.page == .log }
            await wait(0.3)
            command("z", window)
            await expect("Views, undo brings it back") { views().map(\.id) == order }
        }
        for view in views() { model.delete(view, undoManager: nil) }
        await expect("Views, all gone") { views().isEmpty && model.openViewID == nil }
        (model.logFilters, model.span, model.offset) = (Filters(), .month, 0)
        await wait(0.3)
    }

    /// Presses on a view, moves the pointer down by `distance` in steps, and lets go.
    private static func drag(_ view: NSView, by distance: CGFloat, _ window: NSWindow) async {
        let start = view.convert(NSPoint(x: view.bounds.width * 0.4, y: view.bounds.midY), to: nil)
        for step in 0 ... 13 {
            let type: NSEvent.EventType = step == 0 ? .leftMouseDown : step == 13 ? .leftMouseUp : .leftMouseDragged
            let point = NSPoint(x: start.x, y: start.y - distance * CGFloat(min(max(step - 1, 0), 11)) / 11)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: step == 13 ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
            await wait(0.03)
        }
        await wait(0.4)
    }

    /// Pictures of views as someone would have them.
    private static func tourViews(model: MacModel, window: NSWindow, folder: String) async {
        func shot(_ name: String, of shown: NSWindow? = nil) async {
            await wait(0.6)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l\((shown ?? window).windowNumber)", "\(folder)/\(name).png"]
            try? process.run()
            while process.isRunning { await wait(0.05) }
        }
        let categories = model.data.getAllCategories(income: false)
        func ids(_ names: [String]) -> Set<CategoryFilter> { Set(categories.filter { names.contains($0.wrappedName) }.map { .category($0.objectID) }) }
        func save(_ name: String, _ emoji: String, _ filters: Filters, offset: Int = 0) {
            model.open(MacPage.log)
            (model.logFilters, model.span, model.offset) = (filters, .month, offset)
            model.saveView(name: name, emoji: emoji, fixed: offset != 0, undoManager: nil)
        }
        window.setContentSize(NSSize(width: 1280, height: 800))
        (model.logFilters, model.insightsFilters, model.span, model.offset) = (Filters(), Filters(), .month, 0)
        await go(to: .log, model)
        await shot("views-none")
        save("Eating Out", "🍜", Filters(categories: ids(["Food", "Coffee"])))
        save("On the Card", "💳", Filters(accounts: Set(model.everydayChoices.filter { $0.name == "Card" }.map(\.key))))
        save("Weekends", "🎉", Filters(weekdays: [1, 7]))
        save("Subscriptions and bills last month", "🧾", Filters(categories: ids(["Bills", "Entertainment"])), offset: -1)
        guard let first = model.savedViews.views.first, let last = model.savedViews.views.last else { return }
        model.open(first)
        await shot("views-log")
        await point(at: "savedView", 1, window)
        await wait(0.6)
        await shot("views-row-hover")
        model.show(viewOn: .insights)
        await shot("views-insights")
        model.show(viewOn: .log)
        model.logFilters.minimum = 10
        await shot("views-changed")
        model.resetView()
        model.open(last)
        await shot("views-long-name")
        model.open(MacPage.log)
        model.logFilters = Filters(categories: ids(["Groceries"]))
        // All of it on the screen, which is 1024 wide on the build machine, or the panel is moved to fit.
        window.setContentSize(NSSize(width: 1000, height: 640))
        if let area = window.screen?.visibleFrame { window.setFrameTopLeftPoint(NSPoint(x: area.minX, y: area.maxY)) }
        await wait(0.6)
        await click("saveView", "tour, save panel", window) { !shown("saveViewDone").isEmpty }
        await wait(0.3)
        await shot("views-save-row")
        if let panel = shown("saveViewDone").first?.window { await shot("views-save-panel", of: panel) }
        FloatingPanel.closeCurrent()
        model.logFilters = Filters()
        for (width, isHidden) in [(700.0, true), (700, false), (900, false)] {
            window.setContentSize(NSSize(width: width, height: 640))
            await wait(0.6)
            if model.sidebarVisible == isHidden { model.toggleSidebar() }
            model.open(first)
            model.logFilters.minimum = 10
            await shot("views-\(Int(width))-\(isHidden ? "hidden" : "shown")")
            model.show(viewOn: .insights)
            await shot("views-\(Int(width))-\(isHidden ? "hidden" : "shown")-insights")
            model.open(MacPage.insights)
        }
        for view in model.savedViews.views { model.delete(view, undoManager: nil) }
        window.setContentSize(NSSize(width: 1280, height: 800))
        await wait(0.6)
        if !model.sidebarVisible { model.toggleSidebar() }
        await go(to: .log, model)
    }

    // MARK: Clicking

    /// Says what a picked suggestion did to the field, and whether the text on screen followed.
    static func notePick(from old: String, to new: String, now draft: @escaping () -> String) {
        guard isRequested else { return }
        say("PICK: \"\(old)\" to \"\(new)\"")
        for delay in [0.05, 0.5] {
            Task { @MainActor in
                await wait(delay)
                let editor = NSApp.keyWindow?.firstResponder as? NSTextView
                say("PICK: after \(delay) s the form has \"\(draft())\", the field \"\(editor?.string ?? "no keyboard")\", cursor \(editor.map { "\($0.selectedRange())" } ?? "none")")
            }
        }
    }

    /// Where a control is in its window.
    static func place(_ name: String) -> NSRect? { marker(name).map { $0.convert($0.bounds, to: nil) } }

    private static func marker(_ name: String) -> NSView? {
        // The top row of a list, which may be reached after a row further down was drawn.
        let shown = markers.filter { $0.name == name && $0.view.view?.window != nil }.compactMap(\.view.view)
        return shown.max { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }
    }

    /// Clicks the control and waits up to two seconds for `check`. The hit view shows what took the click.
    @discardableResult
    static func click(_ id: String, _ name: String, _ window: NSWindow, across: CGFloat = 0.5, times: Int = 1, expecting check: () -> Bool) async -> Bool {
        // Once it has stopped moving: on a busy Mac a page's bar can still be where the last page had it.
        var place = marker(id).map { $0.convert($0.bounds, to: nil) }
        for _ in 0 ..< 20 {
            await wait(0.1)
            let now = marker(id).map { $0.convert($0.bounds, to: nil) }
            if now != nil, now == place { break }
            place = now
        }
        if let content = window.contentView, let header = marker(id).map({ $0.convert($0.bounds, to: nil) }),
           header.minX < 0 || header.maxX > content.bounds.width {
            failed += 1
            say("CLIPPED: \(name), \(Int(header.minX)) to \(Int(header.maxX)) in \(Int(content.bounds.width))")
        }
        guard let view = marker(id) else {
            failed += 1
            say("MISSING: \(name)")
            return false
        }
        let point = view.convert(NSPoint(x: view.bounds.width * across, y: view.bounds.midY), to: nil)
        let hit = window.contentView?.superview?.hitTest(point).map { String(describing: type(of: $0)) } ?? "nothing"
        for count in 1 ... times {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count,
                                                  pressure: type == .leftMouseDown ? 1 : 0) {
                    NSApp.postEvent(event, atStart: false)
                }
                await wait(0.05)
            }
        }
        var happened = check()
        for _ in 0..<20 where !happened {
            await wait(0.1)
            happened = check()
        }
        if happened { worked += 1 } else { failed += 1 }
        say("\(happened ? "CLICKED" : "DEAD"): \(name) at \(Int(point.x)),\(Int(window.frame.height - point.y)), hit \(hit)")
        return happened
    }

    /// Clicks a control that opens a menu, popover or sheet, then closes it again.
    static func clickToOpen(_ id: String, _ name: String, _ window: NSWindow) async {
        let menus = menusOpened
        let windows = visibleWindows()
        await click(id, name, window) {
            menusOpened > menus || window.attachedSheet != nil || !visibleWindows().subtracting(windows).isEmpty
        }
        openMenu?.cancelTracking()
        openMenu = nil
        await wait(0.3)
        for _ in 0..<3 {
            let extra = NSApp.windows.first { $0.isVisible && !windows.contains($0.windowNumber) && $0 !== window }
            guard let target = window.attachedSheet ?? extra else { break }
            if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: target.windowNumber, context: nil, characters: "\u{1b}",
                                             charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                NSApp.postEvent(escape, atStart: false)
            }
            await wait(0.6)
        }
        if window.attachedSheet != nil { say("PROBE: \(name) didn't close with Esc") }
        window.makeKeyAndOrderFront(nil)
        await wait(0.2)
    }

    private static func visibleWindows() -> Set<Int> {
        Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
    }

    static func go(to page: MacPage, _ model: MacModel) async {
        model.page = page
        await wait(0.5)
    }

    private static func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func say(_ line: String) {
        print(line)
        fflush(stdout)
    }
}
#endif
