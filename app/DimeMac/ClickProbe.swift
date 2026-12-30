//
//  ClickProbe.swift
//  DimeMac
//
//  Debug only. `-demoData empty -macDemo -macClickProbe` makes the app click every control in each page's title row
//  and print whether anything happened, then quit. It covers the same ground as HeaderClickUITests for Macs that
//  can't sign a UI test runner. The clicks are ordinary mouse events put in the app's own queue, so they go through
//  the window's hit testing, where a title bar can swallow them. Add `-legacyToolbar` to try the old window.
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
        ProcessInfo.processInfo.arguments.contains("-macClickProbe") && MacDemo.isRequested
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
        await clickToOpen("accountScope", "\(name), Insights account", window)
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
        model.selectedAccountKey = ""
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

    // MARK: Clicking

    private static func marker(_ name: String) -> NSView? {
        // The top row of a list, which may be reached after a row further down was drawn.
        let shown = markers.filter { $0.name == name && $0.view.view?.window != nil }.compactMap(\.view.view)
        return shown.max { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }
    }

    /// Clicks the control and waits up to two seconds for `check`. The hit view shows what took the click.
    @discardableResult
    private static func click(_ id: String, _ name: String, _ window: NSWindow, across: CGFloat = 0.5, times: Int = 1, expecting check: () -> Bool) async -> Bool {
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
    private static func clickToOpen(_ id: String, _ name: String, _ window: NSWindow) async {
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

    private static func go(to page: MacPage, _ model: MacModel) async {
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
