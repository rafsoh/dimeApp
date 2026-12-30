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

    /// Settings' last group, which the tour's pictures don't reach, and what's in the Help menu.
    static func settings(_ window: NSWindow, folder: String) async {
        UserDefaults.standard.set(SettingsView.dataTab, forKey: SettingsView.tabKey)
        await wait(0.8)
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        for scroll in window.contentView.map(scrollViews) ?? [] {
            guard let document = scroll.documentView else { continue }
            document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.height : 0))
        }
        await picture("settings-data-end", folder)
        print("TOUR: Help menu \(NSApp.mainMenu?.items.last?.submenu?.items.map(\.title) ?? [])")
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
