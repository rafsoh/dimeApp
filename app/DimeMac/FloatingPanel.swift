//
//  FloatingPanel.swift
//  DimeMac
//
//  The surface behind everything that drops down from a control: menus, the calendar, the emoji and currency lists
//  and the period panel. One place for its colour, corner, border, shadow, gap and motion. It's a window of its own,
//  so it can extend past Dime's window, flips above its control near the bottom of the screen, and closes on an
//  outside click, Esc, or when its window moves, resizes or loses focus.
//

import AppKit
import SwiftUI

/// Everything a drop-down's look is made of, so a new spec changes only this.
enum DMFloating {
    static let gap: CGFloat = 6
    static let radius = DM.panelRadius
    static let inset: CGFloat = 4
    /// Where text starts in a field and in its menu, so the two line up.
    static let textInset: CGFloat = 10
    static let rowHeight = DM.controlHeight
    static let rowRadius = DM.radius
    static let headerHeight: CGFloat = 26
    static let separatorHeight: CGFloat = 11
    static let searchHeight: CGFloat = 38
    static let maximumWidth: CGFloat = 340
    static let maximumHeight: CGFloat = 340
    /// What menus measure their items with: body text at the person's Text size.
    static var font: NSFont {
        let size = DMText.body.size * DMScale.clamped(dimeDefaults?.object(forKey: DMScale.key) as? Double ?? 1)
        return AppFont.current.nsFont(size: size, weight: .medium)
    }
    static let fadeIn = 0.1
    static let fadeOut = 0.08
    static let surface = DM.card
    static let highlight = DM.selectionOnCard

    static var border: Color {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? DM.secondary : DM.fillOnCard
    }
}

private final class FloatingWindow: NSPanel {
    var takesFocus = false
    override var canBecomeKey: Bool { takesFocus }
    override var canBecomeMain: Bool { false }
}

private struct FloatingSurface<Content: View>: View {
    let content: Content
    let onResize: (CGSize) -> Void

    var body: some View {
        content
            .dmFontDesign()
            .environment(\.dmOnCard, true)
            .background(DMFloating.surface)
            .clipShape(RoundedRectangle(cornerRadius: DMFloating.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DMFloating.radius, style: .continuous).strokeBorder(DMFloating.border, lineWidth: 1))
            .fixedSize()
            .background(GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size) { _, size in DispatchQueue.main.async { onResize(size) } }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("floatingPanel")
    }
}

/// Shows one drop-down at a time beside an anchor view.
@MainActor
final class FloatingPanel {
    private static var current: FloatingPanel?

    private let window: FloatingWindow
    private weak var anchor: NSView?
    private weak var parent: NSWindow?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var isAbove = false
    /// Its right edge on the anchor's, for a control at the end of a row.
    private let alignsTrailing: Bool
    private var isClosed = false
    private let onClose: () -> Void

    /// Sees every event first while open: return true to use it up. Menus take their keys and drags here.
    var handleEvent: ((NSEvent) -> Bool)?
    /// The click that closes it still does what it would have. For a list that opened by itself while typing.
    var passesClicksThrough = false

    var frame: NSRect { window.frame }

    /// Whether the event is in this panel rather than the window under it.
    func owns(_ event: NSEvent) -> Bool { event.window === window }

    static func closeCurrent() { current?.close() }

    @discardableResult
    static func show<Content: View>(_ content: Content, from anchor: NSView, takesFocus: Bool, alignsTrailing: Bool = false, onClose: @escaping () -> Void = {}) -> FloatingPanel? {
        current?.close()
        guard let parent = anchor.window else { return nil }
        let panel = FloatingPanel(content, anchor: anchor, parent: parent, takesFocus: takesFocus, alignsTrailing: alignsTrailing, onClose: onClose)
        current = panel
        return panel
    }

    private init<Content: View>(_ content: Content, anchor: NSView, parent: NSWindow, takesFocus: Bool, alignsTrailing: Bool, onClose: @escaping () -> Void) {
        self.alignsTrailing = alignsTrailing && NSApp.userInterfaceLayoutDirection != .rightToLeft
        self.anchor = anchor
        self.parent = parent
        self.onClose = onClose
        window = FloatingWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.takesFocus = takesFocus
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.appearance = parent.effectiveAppearance
        window.animationBehavior = .none
        window.acceptsMouseMovedEvents = true

        let hosting = NSHostingView(rootView: FloatingSurface(content: content) { [weak self] in self?.place(size: $0) })
        hosting.sizingOptions = []
        window.contentView = hosting
        let measured = NSHostingView(rootView: content.dmFontDesign().fixedSize()).fittingSize
        place(size: measured, choosingSide: true)

        parent.addChildWindow(window, ordered: .above)
        window.alphaValue = 0
        if takesFocus { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DMFloating.fadeIn
            window.animator().alphaValue = 1
        }
        DispatchQueue.main.async { [weak self] in self?.window.invalidateShadow() }
        watch()
    }

    /// Under the anchor with its left edge on the anchor's, or its right one, or above when there's more room there, always on screen.
    private func place(size: CGSize, choosingSide: Bool = false) {
        guard !isClosed, let anchor, let parent, size.width > 0, size.height > 0 else { return }
        let control = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = (NSScreen.screens.first { $0.frame.contains(NSPoint(x: control.midX, y: control.midY)) } ?? parent.screen ?? NSScreen.main)?
            .visibleFrame.insetBy(dx: 4, dy: 4) ?? .infinite
        let gap = DMFloating.gap
        if choosingSide {
            let below = control.minY - gap - screen.minY
            isAbove = below < size.height && screen.maxY - control.maxY - gap > below
        }
        var origin = NSPoint(x: alignsTrailing ? control.maxX - size.width : control.minX, y: isAbove ? control.maxY + gap : control.minY - gap - size.height)
        origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        origin.y = max(screen.minY, min(origin.y, screen.maxY - size.height))
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        window.invalidateShadow()
    }

    private func watch() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            guard let self, !self.isClosed else { return event }
            if self.handleEvent?(event) == true { return nil }
            switch event.type {
            case .keyDown where event.keyCode == 53:
                // Esc closes only this, not the sheet under it, unless it's cancelling text being composed.
                if let editor = self.window.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
                self.close()
                return nil
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                guard event.window !== self.window else { return event }
                // As with a system menu, the click that closes it does nothing else.
                let passes = self.passesClicksThrough
                self.close()
                return passes ? event : nil
            case .scrollWheel:
                return event.window === self.window ? event : nil
            default:
                return event
            }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.close() }) {
            monitors.append(monitor)
        }

        func close(on name: Notification.Name, of object: Any?) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
        close(on: NSWindow.willMoveNotification, of: parent)
        close(on: NSWindow.willStartLiveResizeNotification, of: parent)
        close(on: NSWindow.willCloseNotification, of: parent)
        close(on: NSApplication.didResignActiveNotification, of: nil)
        // Whichever of the two has focus, losing it means the person went elsewhere.
        close(on: NSWindow.didResignKeyNotification, of: window.takesFocus ? window : parent)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        monitors.forEach(NSEvent.removeMonitor)
        observers.forEach(NotificationCenter.default.removeObserver)
        monitors = []
        observers = []
        handleEvent = nil
        if Self.current === self { Self.current = nil }
        let hadFocus = window.isKeyWindow
        if hadFocus, let parent, parent.isVisible { parent.makeKey() }
        onClose()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = DMFloating.fadeOut
            window.animator().alphaValue = 0
        }, completionHandler: { [window, weak parent] in
            MainActor.assumeIsolated {
                parent?.removeChildWindow(window)
                window.orderOut(nil)
            }
        })
    }
}

extension View {
    /// Like `popover`, on Dime's own drop-down surface.
    func floatingPanel<Content: View>(isPresented: Binding<Bool>, alignsTrailing: Bool = false, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(FloatingPanelModifier(isPresented: isPresented, alignsTrailing: alignsTrailing, panel: content))
    }
}

private struct FloatingPanelModifier<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let alignsTrailing: Bool
    @ViewBuilder let panel: () -> Panel
    @State private var anchor: NSView?
    @State private var shown: FloatingPanel?

    func body(content: Content) -> some View {
        content
            .background(MenuAnchor(view: $anchor))
            .onChange(of: isPresented) { _, presents in
                if presents {
                    guard let anchor else { isPresented = false; return }
                    shown = FloatingPanel.show(panel(), from: anchor, takesFocus: true, alignsTrailing: alignsTrailing) { isPresented = false }
                    if shown == nil { isPresented = false }
                } else {
                    shown?.close()
                    shown = nil
                }
            }
            .onDisappear { shown?.close() }
    }
}
