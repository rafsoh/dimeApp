//
//  SavedViews.swift
//  DimeMac
//
//  Saved views on screen. Opening one puts its filters and dates on the Log or Insights, and leaving it puts back what
//  was there before. Changing the filters of an open view changes only what's on screen until Update View.
//

import CoreData
import SwiftUI

/// What a view adds up to in its period.
struct ViewAmount: Equatable {
    var amount: Double
    /// Money that came in, for a view with no spending in it.
    var isIncome = false
}

extension MacModel {
    // MARK: Opening and leaving

    var openView: SavedView? {
        openViewID.flatMap { id in savedViews.views.first { $0.id == id } }
    }

    private var pageFilters: Filters { page == .insights ? insightsFilters : logFilters }

    /// Opens a view on the page it was saved from, or on the one given.
    func open(_ view: SavedView, on page: MacPage? = nil) {
        let page = page ?? (view.page == .insights ? .insights : .log)
        if view.id == openViewID {
            show(viewOn: page)
            return
        }
        closeOpenRow?()
        // From one view to another, what's put back later is still how the pages were before the first.
        if desk == nil {
            desk = Desk(logFilters: logFilters, insightsFilters: insightsFilters, span: span, offset: offset, pickedDays: pickedDays,
                        search: search, searchesPeriod: searchesPeriod, insights: insights)
        }
        openViewID = view.id
        apply(view)
        search = ""
        insights = InsightsView()
        select(nil)
        change(to: page)
    }

    /// The open view's list or its charts, with whatever has been changed in it.
    func show(viewOn page: MacPage) {
        guard openViewID != nil, page != self.page else { return }
        closeOpenRow?()
        let filters = pageFilters
        logFilters = filters
        insightsFilters = filters
        change(to: page)
    }

    private func change(to page: MacPage) {
        keepsView = true
        self.page = page
        keepsView = false
    }

    /// A page from the sidebar or the View menu: the Log or Insights themselves when a view is open.
    func open(_ page: MacPage) {
        guard openViewID != nil else {
            self.page = page
            return
        }
        closeOpenRow?()
        if page == self.page { putBackDesk() } else { self.page = page }
    }

    /// Leaves the open view, with the Log and Insights as they were before it.
    func putBackDesk() {
        guard openViewID != nil else { return }
        openViewID = nil
        select(nil)
        guard let desk else { return }
        self.desk = nil
        logFilters = withoutMissing(desk.logFilters)
        insightsFilters = withoutMissing(desk.insightsFilters)
        (span, offset, pickedDays) = (desk.span, desk.offset, desk.pickedDays)
        search = desk.search
        searchesPeriod = desk.searchesPeriod
        insights = desk.insights
    }

    /// Leaves the open view for the Log, on the same dates: what's opened there from a view's charts isn't the view.
    func leaveViewForLog() {
        guard openViewID != nil else { return }
        openViewID = nil
        if let desk {
            insightsFilters = withoutMissing(desk.insightsFilters)
            insights = desk.insights
        }
        desk = nil
    }

    private func apply(_ view: SavedView) {
        let filters = filters(of: view)
        logFilters = filters
        insightsFilters = filters
        let dates = dates(of: view)
        pickedDays = dates.pickedDays
        offset = dates.offset
        span = dates.span
        brokenViewID = isBroken(view) ? view.id : nil
    }

    /// After something changed underneath: leaves a view that was deleted, and fills in one whose accounts or
    /// categories have only now arrived from iCloud.
    func checkOpenView() {
        guard openViewID != nil else { return }
        guard let view = openView else { return putBackDesk() }
        let filters = filters(of: view)
        if pageFilters.isEmpty, !filters.isEmpty, view.id == brokenViewID {
            logFilters = filters
            insightsFilters = filters
        }
        brokenViewID = isBroken(view) ? view.id : nil
    }

    // MARK: Changes to an open view

    /// Whether what's on screen is more than another period of the open view.
    var isViewChanged: Bool {
        guard let view = openView else { return false }
        return pageFilters != filters(of: view) || span != dates(of: view).span || (span == .custom && pickedDays != dates(of: view).pickedDays)
    }

    func resetView() {
        guard let view = openView else { return }
        closeOpenRow?()
        apply(view)
    }

    func updateView(undoManager: UndoManager?) {
        guard let view = openView else { return }
        var new = view
        set(pageFilters, on: &new)
        if span != dates(of: view).span || span == .custom { setDates(on: &new, fixed: !isCurrentPeriod) }
        replace(view, with: new, actionName: String(localized: "Update View"), undoManager: undoManager)
        // Dates that were stepped to are the ones it has now.
        if span == .custom { apply(new) }
    }

    // MARK: Saving

    /// There's something to save: a page as it always is isn't a view.
    var canSaveView: Bool {
        (page == .log || page == .insights) && (!pageFilters.isEmpty || span == .custom)
    }

    /// New View: saves what's on screen when that's something new, and otherwise asks for filters first. True when
    /// there's something to name.
    func startNewView() -> Bool {
        if canSaveView, openViewID == nil || isViewChanged { return true }
        open(page == .insights ? MacPage.insights : MacPage.log)
        asksForFilters = true
        return false
    }

    /// Saves what's on screen, at the end of the list, and opens it.
    func saveView(name: String, emoji: String, fixed: Bool, undoManager: UndoManager?) {
        var view = SavedView(name: name, emoji: emoji, page: page == .insights ? .insights : .log, span: span.rawValue,
                             position: (savedViews.views.last?.position ?? -1) + 1)
        set(pageFilters, on: &view)
        setDates(on: &view, fixed: fixed)
        savedViews.put(view)
        registerUndo(from: nil, to: view, actionName: String(localized: "Save View"), undoManager: undoManager)
        // The page goes back to how it is without filters, and the view is where they are now.
        let shown = offset
        var plain = Desk(logFilters: logFilters, insightsFilters: insightsFilters, span: span == .custom ? .month : span, offset: span == .custom ? 0 : offset,
                         search: "", insights: page == .insights ? InsightsView() : insights)
        if page == .insights { plain.insightsFilters = Filters() } else { plain.logFilters = Filters() }
        if desk == nil { desk = plain }
        let filters = pageFilters
        logFilters = filters
        insightsFilters = filters
        openViewID = view.id
        if !fixed, shown != 0 { offset = 0 }
    }

    /// A view's name, emoji and dates. `fixed` is nil to leave the dates as they are.
    func edit(_ view: SavedView, name: String, emoji: String, fixed: Bool?, undoManager: UndoManager?) {
        var new = view
        new.name = name
        new.emoji = emoji
        if let fixed, Span(rawValue: view.span) != .custom {
            new.firstDay = fixed ? view.firstDay ?? SavedView.text(for: fixedPeriod(for: view).start, calendar: calendar) : nil
        }
        guard new != view else { return }
        replace(view, with: new, actionName: String(localized: "Edit “\(view.name)”"), undoManager: undoManager)
        if new.firstDay != view.firstDay, openViewID == view.id { offset = dates(of: new).offset }
    }

    /// The period a view would stay on: the one it stays on already, the one on screen if it's open, or the current one.
    func fixedPeriod(for view: SavedView) -> DateInterval {
        let dates = dates(of: view)
        if view.firstDay == nil, openViewID == view.id, span == dates.span { return interval() }
        return interval(dates.span, offset: dates.offset)
    }

    func duplicate(_ view: SavedView, undoManager: UndoManager?) {
        let views = savedViews.views
        var copy = view
        copy.id = UUID()
        copy.position = SavedView.position(at: (views.firstIndex { $0.id == view.id } ?? views.count - 1) + 1, in: views)
        savedViews.put(copy)
        registerUndo(from: nil, to: copy, actionName: String(localized: "Duplicate"), undoManager: undoManager)
    }

    func delete(_ view: SavedView, undoManager: UndoManager?) {
        var gone = view
        gone.isDeleted = true
        if openViewID == view.id { closeOpenRow?() }
        replace(view, with: gone, actionName: String(localized: "Delete “\(view.name)”"), undoManager: undoManager)
        checkOpenView()
    }

    /// Moves a view to `index` in the list without it.
    func move(_ view: SavedView, to index: Int, undoManager: UndoManager?) {
        let views = savedViews.views
        guard let from = views.firstIndex(where: { $0.id == view.id }), from != index else { return }
        var moved = view
        moved.position = SavedView.position(at: index, in: views.filter { $0.id != view.id })
        replace(view, with: moved, actionName: String(localized: "Move “\(view.name)”"), undoManager: undoManager)
    }

    private func replace(_ old: SavedView, with new: SavedView, actionName: String, undoManager: UndoManager?) {
        savedViews.put(new)
        registerUndo(from: old, to: new, actionName: actionName, undoManager: undoManager)
    }

    /// Undo puts the version before back, or takes away one that was new; Redo does the change again.
    private func registerUndo(from old: SavedView?, to new: SavedView, actionName: String, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            var before = old ?? new
            if old == nil { before.isDeleted = true }
            // With the filters it has back, unless they were being changed.
            let follows = model.openViewID == before.id && !model.isViewChanged
            model.savedViews.put(before)
            model.registerUndo(from: new, to: before, actionName: actionName, undoManager: undoManager)
            if follows, !before.isDeleted { model.apply(before) }
            model.checkOpenView()
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: What's stored

    private func set(_ filters: Filters, on view: inout SavedView) {
        view.accounts = filters.accounts.sorted()
        view.categories = filters.categories.compactMap { reference($0) }.sorted { $0.text < $1.text }
        view.tags = filters.tags.isEmpty ? nil : filters.tags.sorted()
        (view.minimum, view.maximum) = (filters.minimum, filters.maximum)
        view.weekdays = filters.weekdays.sorted()
    }

    private func setDates(on view: inout SavedView, fixed: Bool) {
        view.span = span.rawValue
        let interval = interval()
        view.lastDay = nil
        if span == .custom {
            view.firstDay = SavedView.text(for: interval.start, calendar: calendar)
            view.lastDay = SavedView.text(for: interval.end.addingTimeInterval(-1), calendar: calendar)
        } else {
            view.firstDay = fixed ? SavedView.text(for: interval.start, calendar: calendar) : nil
        }
    }

    private func reference(_ filter: CategoryFilter) -> SavedView.CategoryReference? {
        switch filter {
        case .uncategorised: return .uncategorised
        case let .uncategorisedOnly(income): return income ? .uncategorisedIncome : .uncategorisedExpenses
        case let .category(id): return ((try? context.existingObject(with: id)) as? Category)?.id.map(SavedView.CategoryReference.category)
        case let .group(id): return ((try? context.existingObject(with: id)) as? CategoryGroup)?.id.map(SavedView.CategoryReference.group)
        }
    }

    /// A view's filters here, without what no longer exists.
    func filters(of view: SavedView) -> Filters {
        var filters = Filters(accounts: Set(view.accounts), tags: Set(view.tags ?? []), minimum: view.minimum, maximum: view.maximum, weekdays: Set(view.weekdays))
        if !filters.accounts.isEmpty { filters.accounts = filters.accounts.filter { choice(forKey: $0).key == $0 } }
        filters.categories = Set(view.categories.compactMap { (reference: SavedView.CategoryReference) -> CategoryFilter? in
            switch reference {
            case let .category(id): return object("Category", id).map(CategoryFilter.category)
            case let .group(id): return object("CategoryGroup", id).map(CategoryFilter.group)
            case .uncategorised: return .uncategorised
            case .uncategorisedExpenses: return .uncategorisedOnly(income: false)
            case .uncategorisedIncome: return .uncategorisedOnly(income: true)
            case .unknown: return nil
            }
        })
        return filters
    }

    private func object(_ entity: String, _ id: UUID) -> NSManagedObjectID? {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return ((try? context.fetch(request)) ?? []).first { !$0.isGone }?.objectID
    }

    /// Every account, or every category, a view was narrowed to is gone. It would show everything, so it shows nothing.
    func isBroken(_ view: SavedView) -> Bool {
        let filters = filters(of: view)
        return (!view.accounts.isEmpty && filters.accounts.isEmpty) || (!view.categories.isEmpty && filters.categories.isEmpty)
    }

    /// The open view, while it has nothing to show for want of what it was narrowed to.
    var isOpenViewBroken: Bool { openView.map { isBroken($0) && !isViewChanged } ?? false }

    /// The dates a view opens on.
    private func dates(of view: SavedView) -> (span: Span, offset: Int, pickedDays: DayRange?) {
        let span = Span(rawValue: view.span) ?? .month
        let first = SavedView.day(from: view.firstDay, calendar: calendar)
        if span == .custom {
            let last = SavedView.day(from: view.lastDay, calendar: calendar)
            return (span, 0, first.map { DayRange($0, last ?? $0, calendar: calendar) } ?? DayRange.initial(calendar: calendar))
        }
        return (span, first.map { min(offset(containing: $0, span: span), 0) } ?? 0, pickedDays)
    }

    // MARK: Amounts

    /// What a view adds up to in the period it opens on: what was spent, or what came in when nothing was. Nil when it
    /// has nothing to show.
    func amount(of view: SavedView) -> ViewAmount? {
        // Asked for again once it's open.
        guard data.isStoreLoaded else { return nil }
        let views = savedViews.views
        if let known = viewAmounts, known.revision == revision, known.views == views { return known.amounts[view.id] }
        var amounts: [UUID: ViewAmount] = [:]
        var periods: [DateInterval: [Transaction]] = [:]
        for view in views where !isBroken(view) {
            let dates = dates(of: view)
            let period = dates.span == .custom ? (dates.pickedDays ?? .initial(calendar: calendar)).interval(calendar: calendar)
                : interval(dates.span, offset: dates.offset)
            let transactions = periods[period] ?? self.transactions(in: period)
            periods[period] = transactions
            let matches = matcher(filters(of: view))
            let shown = transactions.filter { matches($0, $0.wrappedDate) }
            let spent = self.spent(shown)
            let earned = spent == 0 ? self.earned(shown) : 0
            amounts[view.id] = ViewAmount(amount: earned > 0 ? earned : spent, isIncome: earned > 0)
        }
        viewAmounts = (revision, views, amounts)
        return amounts[view.id]
    }

    // MARK: Words

    /// "Always this month", for a view that follows the current period.
    func followingTitle(_ span: Span) -> String {
        switch span {
        case .day: return String(localized: "Always today")
        case .week: return String(localized: "Always this week")
        case .month, .custom: return String(localized: "Always this month")
        case .quarter: return String(localized: "Always this quarter")
        case .year: return String(localized: "Always this year")
        }
    }

    /// A name and emoji to start from: the only category's, or the only account's name.
    func suggestedView() -> (name: String, emoji: String) {
        let summaries = summaries(of: pageFilters)
        let emoji = summaries.first { $0.kind == .categories }?.emojis.first ?? "⭐️"
        guard summaries.count == 1, let only = summaries.first else { return ("", emoji) }
        let isOne = (only.kind == .categories && pageFilters.categories.count == 1) || (only.kind == .accounts && pageFilters.accounts.count == 1)
            || (only.kind == .tags && pageFilters.tags.count == 1) || only.kind == .weekdays
        return (isOne ? only.text : "", emoji)
    }
}
