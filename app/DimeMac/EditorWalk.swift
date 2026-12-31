//
//  EditorWalk.swift
//  DimeMac
//
//  Debug only, part of `-macTour`: types a sum and picks a suggested name in New Transaction with real key presses,
//  and checks what was saved. See ClickProbe.swift.
//

#if DEBUG
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

@MainActor
enum EditorWalk {
    static func run(model: MacModel, window: NSWindow, folder: String) async {
        let wasOn = dimeDefaults?.bool(forKey: NameSuggestions.key) ?? false
        dimeDefaults?.set(true, forKey: NameSuggestions.key)
        defer { dimeDefaults?.set(wasOn, forKey: NameSuggestions.key) }
        func all() -> [Transaction] {
            model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture)
        }
        let before = Set(all().map(\.objectID))
        func added() -> [Transaction] { all().filter { !before.contains($0.objectID) } }

        model.editor = EditorRequest()
        guard await expect("New Transaction opens", { window.attachedSheet != nil }), let sheet = window.attachedSheet else { return }
        await wait(0.6)

        // A sum that can't be an amount doesn't save.
        type("5/0", in: sheet)
        await picture("editor-divide-by-zero", folder)
        press("\r", 36, in: sheet)
        await wait(0.6)
        await expect("a sum over zero isn't saved") { window.attachedSheet != nil && added().isEmpty }
        for _ in 0 ..< 3 { press("\u{7f}", 51, in: sheet) }

        type("120.55+86.40+13.05+7.25+19.99/3", in: sheet)
        await picture("editor-long-sum", folder)
        for _ in 0 ..< 31 { press("\u{7f}", 51, in: sheet) }

        type("86.40/3", in: sheet)
        await wait(0.3)
        await picture("editor-sum", folder)

        // Suggestions: Esc closes only the list, typing on brings it back, and ↓ Return picks.
        press("\t", 48, in: sheet)
        await wait(0.4)
        type("Gro", in: sheet)
        await expect("names are suggested") { list != nil }
        await picture("editor-suggestions", folder)
        press("\u{1b}", 53, in: sheet)
        await expect("Esc closes only the suggestions") { list == nil && window.attachedSheet != nil }
        type("c", in: sheet)
        await expect("typing brings them back") { list != nil }
        press("\u{F701}", 125, in: sheet)
        await wait(0.3)
        await picture("editor-suggestion-highlighted", folder)
        press("\r", 36, in: sheet)
        await expect("Return picks one and doesn't save yet") { list == nil && window.attachedSheet != nil && added().isEmpty }
        await picture("editor-suggestion-picked", folder)
        press("\r", 36, in: sheet)
        await expect("the sum's total is saved with the picked name and its category") {
            window.attachedSheet == nil && added().count == 1 && added()[0].wrappedAmount == 28.8
                && added()[0].wrappedNote.lowercased().contains("groceries") && added()[0].category != nil
        }
        if let saved = added().first { print("TOUR: saved \(saved.wrappedNote), \(saved.wrappedAmount), \(saved.category?.wrappedName ?? "no category")") }
        await wait(0.6)

        // With the amount left empty, a click fills it in too, and Return with nothing highlighted saves what's typed.
        model.editor = EditorRequest()
        guard await expect("New Transaction opens again", { window.attachedSheet != nil }), let second = window.attachedSheet else { return }
        await wait(0.6)
        press("\t", 48, in: second)
        await wait(0.3)
        type("Gro", in: second)
        await expect("names are suggested again") { list != nil }
        if let list {
            await wait(0.3)
            let point = NSPoint(x: 60, y: list.frame.height - DMFloating.inset - DMFloating.rowHeight / 2)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: list.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                  pressure: kind == .leftMouseDown ? 1 : 0) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        await expect("a click picks one") { list == nil && window.attachedSheet != nil }
        await picture("editor-suggestion-clicked", folder)
        press("\r", 36, in: second)
        await expect("its amount came with it") { window.attachedSheet == nil && added().count == 2 && added().allSatisfy { $0.wrappedAmount > 0 } }
        model.editor = nil
        await wait(0.6)
    }

    /// Pictures of tags: in the Log, wide and narrow, in an open row, suggested, in the filter panel and filtered to.
    static func tags(model: MacModel, window: NSWindow, folder: String) async {
        let all = model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture)
        var before: [(Transaction, String?)] = []
        for (name, tags) in [("Thai with Mia", "#japan2027"), ("Taxi home", "#japan2027 #work"), ("Ramen", "#japan2027"), ("Cinema", "#date-night")] {
            guard let found = all.first(where: { $0.wrappedNote == name }) else { continue }
            before.append((found, found.note))
            found.note = name + " " + tags
        }
        model.data.save()
        defer {
            for (transaction, note) in before { transaction.note = note }
            model.data.save()
            window.setContentSize(NSSize(width: 1280, height: 800))
        }
        (model.logFilters, model.insightsFilters, model.search, model.span, model.offset) = (Filters(), Filters(), "", .month, 0)
        // All of it on the screen, or the filter panel is moved to fit.
        window.setContentSize(NSSize(width: 1000, height: 640))
        if let area = window.screen?.visibleFrame { window.setFrameTopLeftPoint(NSPoint(x: area.minX, y: area.maxY)) }
        await ClickProbe.go(to: .log, model)
        await picture("tags-log", folder)
        await ClickProbe.click("logRow", "tour, a tagged row opens", window, times: 2) { model.selectedID != nil }
        await picture("tags-row-open", folder)
        model.closeOpenRow?()
        model.select(nil)

        await ClickProbe.click("filter", "tour, filters with tags", window) { list != nil }
        await picture("tags-filter-panel", folder)
        FloatingPanel.closeCurrent()
        model.logFilters.tags = ["japan2027"]
        await picture("tags-filtered", folder)
        model.logFilters.tags = ["japan2027", "date-night"]
        await picture("tags-filtered-two", folder)
        model.logFilters = Filters()
        window.setContentSize(NSSize(width: 700, height: 640))
        await picture("tags-narrow", folder)

        model.editor = EditorRequest()
        guard await expect("New Transaction opens for a tag", { window.attachedSheet != nil }), let sheet = window.attachedSheet else { return }
        await wait(0.6)
        await ClickProbe.click("addTag", "tour, every tag after a #", sheet) { list != nil }
        await picture("tags-suggested", folder)
        type("kyoto", in: sheet)
        await picture("tags-new", folder)
        FloatingPanel.closeCurrent()
        model.editor = nil
        await wait(0.6)
    }

    /// Adds an account in a currency of its own, gives another one and a goal a new currency, and turns a transfer around.
    static func accounts(model: MacModel, window: NSWindow, folder: String) async {
        let data = model.data
        func pick(_ code: String, _ name: String, in sheet: NSWindow) async {
            await ClickProbe.click("currencyField", "tour, currency of \(name)", sheet) { list != nil }
            await wait(0.4)
            guard let panel = list else { return }
            // Found by typing, as most of the list is out of sight.
            type(code, in: panel)
            await wait(0.4)
            await picture("account-currency-\(name)", folder)
            await ClickProbe.click("currency-\(code)", "tour, \(code) for \(name)", panel) { list == nil }
            await wait(0.4)
        }
        func answer(_ title: String, in sheet: NSWindow) async {
            func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
            await expect("asks whether to convert") { sheet.attachedSheet != nil }
            await picture("account-convert", folder)
            let found = sheet.attachedSheet?.contentView.map(buttons)?.first { $0.title == title }
            await expect("offers \(title)") { found != nil }
            found?.performClick(nil)
            await wait(0.6)
        }

        (model.logFilters, model.search, model.span, model.offset) = (Filters(), "", .month, 0)
        model.selectedAccountKey = ""
        await ClickProbe.go(to: .accounts, model)

        // A new one, from the New menu's first item.
        let before = Set(data.accounts().map(\.key))
        await ClickProbe.click("newAccount", "tour, New on Accounts", window) { true }
        await wait(0.5)
        press("\u{F701}", 125, in: window)
        await wait(0.2)
        press("\r", 36, in: window)
        if await expect("New Account opens", { window.attachedSheet != nil }), let sheet = window.attachedSheet {
            await wait(0.6)
            type("Lisbon card", in: sheet)
            await picture("account-new", folder)
            await pick("EUR", "new", in: sheet)
            press("\r", 36, in: sheet)
            await expect("a new account keeps the currency and the icon its name suggests") {
                let new = data.accounts().first { !before.contains($0.key) }
                return window.attachedSheet == nil && new?.wrappedName == "Lisbon card" && new?.currencyCode == "EUR" && new?.symbol == "creditcard"
            }
        }
        await wait(0.6)
        if let new = data.accounts().first(where: { !before.contains($0.key) }) { data.deleteAccount(new, fate: .delete) }

        // One with money from before Dime, and a goal: both ask whether to convert it.
        let rate = model.converter.rate(from: "USD", to: "EUR", on: .now)
        print("TOUR: USD to EUR \(rate.map { "\($0)" } ?? "has no rate")")
        for (name, isGoal) in [("Cash", false), ("Japan trip", true)] {
            guard let account = data.accounts().first(where: { $0.wrappedName == name }) else { continue }
            let old = (account.currencyCode, account.startingBalance, account.targetAmount)
            model.selectedAccountKey = account.key
            await wait(1)
            await ClickProbe.click("editAccount", "tour, Edit \(name)", window) { window.attachedSheet != nil }
            guard let sheet = window.attachedSheet else { continue }
            await wait(0.6)
            await picture(isGoal ? "goal-edit" : "account-edit", folder)
            // The icons keep clear of the fields around them.
            await expect("\(name)'s icons stay above its currency") {
                guard let last = ClickProbe.place("accountIcon-pawprint"), let field = ClickProbe.place("currencyField") else { return false }
                return last.minY >= field.maxY
            }
            await pick("EUR", isGoal ? "goal" : "account", in: sheet)
            // The goal's amounts are on show, so it asks at once. An account's aren't, so it asks when it's saved.
            if isGoal, rate != nil { await answer("Convert to EUR", in: sheet) }
            await picture(isGoal ? "goal-converted" : "account-picked", folder)
            press("\r", 36, in: sheet)
            await wait(0.4)
            if !isGoal, rate != nil { await answer("Convert to EUR", in: sheet) }
            await expect("\(name) is in euros, with what it held converted") {
                window.attachedSheet == nil && account.currencyCode == "EUR"
                    && abs(account.startingBalance - old.1 * (rate ?? 1)) < 0.01 && abs(account.targetAmount - old.2 * (rate ?? 1)) < 0.01
            }
            (account.currencyCode, account.startingBalance, account.targetAmount) = old
            data.save()
            model.selectedAccountKey = ""
            await wait(0.8)
        }

        // The arrow turns a transfer around.
        let logged = Set(model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture).map(\.objectID))
        model.editor = EditorRequest(transfer: true)
        guard await expect("New Transfer opens", { window.attachedSheet != nil }), let sheet = window.attachedSheet else { return }
        await wait(0.6)
        type("12", in: sheet)
        await picture("transfer-before-swap", folder)
        await ClickProbe.click("swapAccounts", "tour, swap a transfer's accounts", sheet) { true }
        await picture("transfer-swapped", folder)
        press("\r", 36, in: sheet)
        func added() -> [Transaction] {
            model.transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture).filter { !logged.contains($0.objectID) }
        }
        await expect("the swapped transfer goes into Main") { window.attachedSheet == nil && added().first?.transferAccounts?.to == .main }
        await wait(0.6)
        window.undoManager?.undo()
        await expect("undo takes the transfer out") { added().isEmpty }
        await ClickProbe.go(to: .log, model)
    }

    /// Opens the period panel, looks at every kind of period in it, and picks dates on the calendar by clicking and by key.
    static func periods(model: MacModel, window: NSWindow, folder: String) async {
        let calendar = model.calendar
        (model.logFilters, model.insightsFilters, model.search, model.span, model.offset) = (Filters(), Filters(), "", .month, 0)
        await ClickProbe.go(to: .insights, model)
        func open() async -> NSWindow? {
            await ClickProbe.click("periodButton", "Period, opens", window) { list != nil }
            await wait(0.3)
            return list
        }
        guard let panel = await open() else { return }
        let size = panel.frame.size
        for span in Span.allCases {
            await ClickProbe.click("span-\(span)", "Period, \(span)", panel) { true }
            await picture("period-\(span)", folder)
            await expect("the panel keeps its size for \(span)") { panel.frame.size == size }
        }

        // The 20th first and then the 5th of last month: either order works.
        await ClickProbe.click("calendarBack", "Period, last month", panel) { true }
        await wait(0.3)
        await ClickProbe.click("day-20", "Period, one day", panel) { true }
        await wait(0.3)
        await expect("one click doesn't pick yet") { list != nil && model.span == .month }
        await picture("period-custom-first", folder)
        await ClickProbe.click("day-5", "Period, the other day", panel) { model.span == .custom && list == nil }
        let picked = model.interval()
        await expect("it covers the 5th to the end of the 20th") {
            calendar.component(.day, from: picked.start) == 5 && calendar.component(.day, from: picked.end) == 21
                && calendar.isDate(picked.start, equalTo: calendar.date(byAdding: .month, value: -1, to: .now) ?? .now, toGranularity: .month)
        }
        await picture("insights-custom", folder)
        await ClickProbe.click("nextPeriod", "Period, next step of picked dates", window) { model.interval().start == picked.end }
        await ClickProbe.click("previousPeriod", "Period, and back", window) { model.interval() == picked }
        await ClickProbe.go(to: .log, model)
        await expect("the Log has only those dates") {
            !model.logOrder.isEmpty && model.logOrder.allSatisfy { model.transaction(with: $0).map { $0.wrappedDate >= picked.start && $0.wrappedDate < picked.end } ?? false }
        }
        await picture("log-custom", folder)

        // A week back from today, by key.
        if let panel = await open() {
            press("\r", 36, in: panel)
            await wait(0.2)
            press("\u{F700}", 126, in: panel)
            await wait(0.3)
            await picture("period-custom-keys", folder)
            press("\r", 36, in: panel)
            await expect("dates picked by key") { list == nil && model.span == .custom && model.interval() != picked }
        }
        for (span, name) in [(Span.day, "day"), (.quarter, "quarter")] {
            (model.span, model.offset) = (span, span == .day ? -1 : 0)
            await ClickProbe.go(to: .insights, model)
            await picture("insights-\(name)", folder)
            await ClickProbe.go(to: .log, model)
            await picture("log-\(name)", folder)
        }
        if let long = calendar.date(byAdding: .month, value: -9, to: .now) {
            model.show(DayRange(long, .now, calendar: calendar))
            await ClickProbe.go(to: .insights, model)
            await picture("insights-custom-long", folder)
        }
        window.setContentSize(NSSize(width: 700, height: 640))
        await wait(0.6)
        await picture("insights-custom-narrow", folder)
        await ClickProbe.go(to: .log, model)
        await picture("log-custom-narrow", folder)
        window.setContentSize(NSSize(width: 1280, height: 800))
        (model.span, model.offset, model.pickedDays) = (.month, 0, nil)
        await wait(0.6)
    }

    /// The Log without a minus in front of what was spent, closed and with some income open.
    static func signs(model: MacModel, window: NSWindow, folder: String) async {
        // Narrow enough, and far enough left, for a whole row to be on the build Mac's screen.
        window.setContentSize(NSSize(width: 700, height: 640))
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: window.screen?.visibleFrame.minX ?? 0, y: frame.minY))
        let key = "showExpenseOrIncomeSign"
        dimeDefaults?.set(false, forKey: key)
        await ClickProbe.go(to: .log, model)
        await picture("log-no-signs", folder)
        savePicture(of: model, name: "day-picture-no-signs", folder)
        if let income = model.logOrder.first(where: { model.transaction(with: $0).map { $0.income && !$0.isTransfer } ?? false }) {
            model.openRequest = income
            await wait(0.8)
            await picture("log-no-signs-open", folder)
            model.closeOpenRow?()
        }
        dimeDefaults?.removeObject(forKey: key)
        await wait(0.4)
        savePicture(of: model, name: "day-picture", folder)
        await autoCategorise(model: model, folder: folder)
        await receipts(model: model, folder: folder)
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.setFrameOrigin(frame.origin)
        await wait(0.6)
    }

    /// Auto-Categorise, with `MacDemo` answering for Apple Intelligence: one it knows, one it doesn't, and one whose
    /// category was taken away.
    private static func autoCategorise(model: MacModel, folder: String) async {
        dimeDefaults?.set(true, forKey: AutoCategoryQueue.enabledKey)
        func add(_ note: String) -> Transaction? {
            let form = TransactionForm()
            form.load(EditorRequest(), model: model, data: model.data)
            form.draft.name = note
            form.draft.amountText = "3.20"
            form.save(undoManager: nil)
            let request = Transaction.fetchRequest()
            request.predicate = NSPredicate(format: "note == %@", note)
            return try? model.data.container.viewContext.fetch(request).first
        }
        dimeDefaults?.set(true, forKey: Celebration.enabledKey)
        let celebrated = model.celebrations
        guard let known = add("Train ticket") else { return print("DEAD: Editor, Auto-Categorise's first transaction") }
        await expect("Auto-Categorise starts on a new one") { AutoCategorizer.shared.pending.contains(known.objectID) }
        print("TOUR: Reduce Motion \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion), Celebrate Expenses \(Celebration.isOn)")
        await expect("a new one is celebrated") { model.celebrations == celebrated + 1 }
        await picture("log-categorising", folder)
        dimeDefaults?.set(false, forKey: Celebration.enabledKey)
        guard let unknown = add("Qwzx") else { return print("DEAD: Editor, Auto-Categorise's second transaction") }
        await wait(3)
        await expect("it's filed under Transport") { known.category?.wrappedName == "Transport" }
        await expect("one it can't tell is left alone") { unknown.category == nil && !AutoCategorizer.shared.pending.contains(unknown.objectID) }
        await picture("log-categorised", folder)

        let form = TransactionForm()
        form.load(EditorRequest(editing: known.objectID), model: model, data: model.data)
        form.draft.categoryID = nil
        form.save(undoManager: nil)
        await wait(3)
        await expect("a category taken away stays away") { known.category == nil }
        model.delete([known, unknown], undoManager: nil)
        dimeDefaults?.set(false, forKey: AutoCategoryQueue.enabledKey)
        await wait(0.4)
    }

    /// Two pictures dropped on the Log, a receipt and an empty page, with `MacDemo` answering for Apple Intelligence.
    private static func receipts(model: MacModel, folder: String) async {
        dimeDefaults?.set(true, forKey: ReceiptScanner.enabledKey)
        func drawn(_ lines: [String]) -> NSItemProvider? {
            let image = NSImage(size: NSSize(width: 900, height: 1200), flipped: true) { rect in
                NSColor.white.setFill()
                rect.fill()
                for (index, line) in lines.enumerated() {
                    (line as NSString).draw(at: NSPoint(x: 60, y: 80 + index * 110), withAttributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 54, weight: .medium), .foregroundColor: NSColor.black,
                    ])
                }
                return true
            }
            guard let data = image.tiffRepresentation else { return nil }
            let provider = NSItemProvider()
            provider.registerDataRepresentation(for: .tiff, visibility: .all) { $0(data, nil); return nil }
            return provider
        }
        func logged() -> [Transaction] {
            let request = Transaction.fetchRequest()
            request.predicate = NSPredicate(format: "note == %@", "Corner Cafe")
            return (try? model.data.container.viewContext.fetch(request)) ?? []
        }
        let receipt = drawn(["CORNER CAFE", "Flat white  4.50", "Croissant  8.00", "TOTAL  12.50"])
        // What Vision makes of it by itself, to tell its failures from Dime's.
        _ = receipt?.loadDataRepresentation(for: .image) { data, error in
            guard let data, let photo = ReceiptPicture(data: data), let image = photo.cgImage else {
                return print("TOUR: receipt picture didn't load, \(String(describing: error))")
            }
            Task {
                do {
                    let text = try await ReceiptTextRecognizer.text(in: photo)
                    print("TOUR: receipt \(image.width)x\(image.height) reads \(text.debugDescription)")
                } catch {
                    print("TOUR: receipt \(image.width)x\(image.height) fails, \(error)")
                }
                let quick = VNRecognizeTextRequest()
                quick.recognitionLevel = .fast
                do {
                    try VNImageRequestHandler(cgImage: image).perform([quick])
                    print("TOUR: receipt, quickly, reads \((quick.results ?? []).compactMap { $0.topCandidates(1).first?.string })")
                } catch {
                    print("TOUR: receipt, quickly, fails, \(error)")
                }
                fflush(stdout)
            }
        }
        await wait(6)
        let drops = [receipt, drawn([])].compactMap { $0 }
        await expect("the Log takes dropped pictures") { ReceiptScans.drop(drops) }
        await expect("each has a row") { ReceiptScanner.shared.jobs.count == 2 }
        await picture("log-receipts", folder)
        for _ in 0 ..< 80 where ReceiptScanner.shared.jobs.contains(where: { !$0.isFailed }) { await wait(0.1) }
        print("TOUR: receipts \(ReceiptScanner.shared.jobs.map(\.phase))")
        await expect("the receipt is logged once, with its total and category") {
            logged().count == 1 && logged()[0].wrappedAmount == 12.5 && logged()[0].category?.wrappedName == "Coffee"
        }
        await expect("and it's the one selected, in sight") { logged().first.map { model.selection == [$0.objectID] } ?? false }
        await expect("the empty page says so") { ReceiptScanner.shared.jobs.map(\.phase) == [.failed(.noReceipt)] }
        await picture("log-receipts-done", folder)
        ReceiptScanner.shared.jobs.forEach { ReceiptScanner.shared.dismiss($0.id) }
        model.delete(logged(), undoManager: nil)
        dimeDefaults?.set(false, forKey: ReceiptScanner.enabledKey)
        await wait(0.4)
    }

    /// What Save as Photo makes of the day in the Log with the most in it.
    private static func savePicture(of model: MacModel, name: String, _ folder: String) {
        let days = Dictionary(grouping: model.logOrder.compactMap(model.transaction(with:))) { model.calendar.startOfDay(for: $0.wrappedDate) }
        guard let (day, transactions) = days.max(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }),
              let png = DayPicture.png(of: LogDay(day: day, transactions: transactions), model: model) else {
            print("DEAD: Log, save a day as a picture")
            return
        }
        try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        print("CLICKED: Log, save a day as a picture")
    }

    /// The last groups of Settings' long tabs, which the tour's pictures don't reach, and what's in the Help menu.
    static func settings(_ window: NSWindow, folder: String) async {
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        for (tab, name) in [(0, "general"), (SettingsView.dataTab, "data")] {
            UserDefaults.standard.set(tab, forKey: SettingsView.tabKey)
            await wait(0.8)
            for scroll in window.contentView.map(scrollViews) ?? [] {
                guard let document = scroll.documentView else { continue }
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.height : 0))
            }
            await picture("settings-\(name)-end", folder)
        }
        let help = NSApp.mainMenu?.items.last?.submenu
        print("TOUR: Help menu \(help?.items.map(\.title) ?? [])")
        if let help, let index = help.items.firstIndex(where: { $0.title == "Tip Jar" }) { help.performActionForItem(at: index) }
        await expect("the Tip Jar opens from Help") { NSApp.windows.contains { $0.isVisible && $0.title == "Tip Jar" } }
        await wait(3)
        await picture("tip-jar", folder)
        NSApp.windows.first { $0.title == "Tip Jar" }?.close()
        fflush(stdout)
    }

    /// The suggestions' window.
    private static var list: NSWindow? {
        NSApp.windows.first { $0.isVisible && String(describing: Swift.type(of: $0)).contains("FloatingWindow") }
    }

    private static func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    @discardableResult
    private static func expect(_ name: String, _ check: () -> Bool) async -> Bool {
        var isSo = check()
        for _ in 0 ..< 20 where !isSo {
            await wait(0.1)
            isSo = check()
        }
        print("\(isSo ? "CLICKED" : "DEAD"): Editor, \(name)")
        fflush(stdout)
        return isSo
    }

    private static func type(_ text: String, in window: NSWindow) {
        for character in text { press(String(character), 0, in: window) }
    }

    private static func press(_ key: String, _ code: UInt16, in window: NSWindow) {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                                            isARepeat: false, keyCode: code) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    /// The whole screen: the suggestions are in a window of their own.
    private static func picture(_ name: String, _ folder: String) async {
        await wait(0.5)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "\(folder)/\(name).png"]
        try? process.run()
        while process.isRunning { await wait(0.05) }
    }
}
#endif
