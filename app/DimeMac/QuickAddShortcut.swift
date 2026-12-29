//
//  QuickAddShortcut.swift
//  DimeMac
//
//  Quick Add from anywhere: a keyboard shortcut, off until one is set in Settings, that opens the menu bar's form in a
//  panel over whatever app is in front. It needs no permission: macOS hands Dime only this one combination.
//

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// A key with its modifiers, as Carbon numbers them, and how to write it.
struct KeyShortcutValue: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String

    enum Problem: Error { case needsModifiers, usedByDime }

    /// Carbon's virtual key codes for F1 to F20, in order.
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    /// Reads a key press. One modifier alone would take a shortcut like ⌘C from every app, and macOS refuses ones made
    /// of only ⌥ and ⇧.
    static func reading(_ event: NSEvent) -> Result<KeyShortcutValue, Problem> {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let code = Int(event.keyCode)
        let functionKey = functionKeys.firstIndex(of: code)
        if functionKey == nil {
            let count = [NSEvent.ModifierFlags.command, .control, .option, .shift].filter(flags.contains).count
            guard count >= 2, flags.contains(.command) || flags.contains(.control) else { return .failure(.needsModifiers) }
        }

        let key: String
        if let functionKey {
            key = "F\(functionKey + 1)"
        } else {
            switch code {
            case kVK_Space: key = String(localized: "Space")
            case kVK_Return: key = "↩"
            case kVK_ANSI_KeypadEnter: key = "⌅"
            case kVK_Tab: key = "⇥"
            case kVK_Delete: key = "⌫"
            case kVK_ForwardDelete: key = "⌦"
            case kVK_LeftArrow: key = "←"
            case kVK_RightArrow: key = "→"
            case kVK_UpArrow: key = "↑"
            case kVK_DownArrow: key = "↓"
            case kVK_Home: key = "↖"
            case kVK_End: key = "↘"
            case kVK_PageUp: key = "⇞"
            case kVK_PageDown: key = "⇟"
            default:
                // What the key types on this keyboard layout.
                let typed = event.characters(byApplyingModifiers: []) ?? ""
                guard !typed.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).isEmpty else { return .failure(.needsModifiers) }
                key = typed.uppercased()
            }
        }

        var modifiers = 0
        var label = ""
        if flags.contains(.control) { modifiers |= controlKey; label += "⌃" }
        if flags.contains(.option) { modifiers |= optionKey; label += "⌥" }
        if flags.contains(.shift) { modifiers |= shiftKey; label += "⇧" }
        if flags.contains(.command) { modifiers |= cmdKey; label += "⌘" }

        if let menu = NSApp.mainMenu, uses(event, flags: flags, in: menu) { return .failure(.usedByDime) }
        return .success(KeyShortcutValue(keyCode: UInt32(code), modifiers: UInt32(modifiers), label: label + key))
    }

    /// Whether a menu item already has this combination, which would stop working inside Dime.
    private static func uses(_ event: NSEvent, flags: NSEvent.ModifierFlags, in menu: NSMenu) -> Bool {
        let key = (event.characters(byApplyingModifiers: []) ?? "").lowercased()
        return menu.items.contains { item in
            if let submenu = item.submenu { return uses(event, flags: flags, in: submenu) }
            guard !item.keyEquivalent.isEmpty else { return false }
            var itemFlags = item.keyEquivalentModifierMask.intersection([.command, .control, .option, .shift])
            // A capital letter is how a menu can say Shift.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { itemFlags.insert(.shift) }
            return item.keyEquivalent.lowercased() == key && itemFlags == flags
        }
    }
}

/// Holds the shortcut, listens for it, and shows the panel.
@MainActor
final class QuickAddShortcut: ObservableObject {
    static let shared = QuickAddShortcut()

    @Published private(set) var shortcut: KeyShortcutValue?
    /// The saved shortcut couldn't be taken: something else on this Mac has it.
    @Published private(set) var isUnavailable = false

    private static let key = "macQuickAddShortcut"
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var makePanel: (() -> QuickAddPanel)?
    private var panel: QuickAddPanel?
    private var canShow: () -> Bool = { true }

    private init() {
        shortcut = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(KeyShortcutValue.self, from: $0) }
    }

    func start(data: DataController, model: MacModel, onboarding: MacOnboarding) {
        guard makePanel == nil else { return }
        makePanel = { QuickAddPanel(data: data, model: model) }
        // As with the menu bar's: a transaction logged during onboarding would look like data arriving from iCloud.
        canShow = { [weak onboarding] in onboarding?.isActive == false }
        // Called while the app is still being made.
        DispatchQueue.main.async { [weak self] in self?.listen() }
    }

    func set(_ new: KeyShortcutValue?) {
        shortcut = new
        UserDefaults.standard.set(new.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
        listen()
    }

    /// Off while a new one is being typed, so the old one can be typed again.
    func pause() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    func listen() {
        pause()
        isUnavailable = false
        guard let shortcut else { return }
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                // Carbon calls this on the main thread.
                DispatchQueue.main.async { QuickAddShortcut.shared.toggle() }
                return noErr
            }, 1, &pressed, nil, &handler)
        }
        // "DIME"
        let id = EventHotKeyID(signature: 0x4449_4D45, id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        isUnavailable = status != noErr
    }

    /// The shortcut again puts it away.
    private func toggle() {
        if let panel, panel.isVisible { return panel.hide() }
        guard canShow() else {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // Kept once made, so something half typed is still there next time.
        if panel == nil { panel = makePanel?() }
        panel?.show()
    }
}

/// The menu bar's form in a window of its own. It takes the keyboard without bringing Dime's other windows forward.
@MainActor
final class QuickAddPanel: NSPanel {
    private var cancellables: Set<AnyCancellable> = []

    init(data: DataController, model: MacModel) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 360), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = String(localized: "Quick Add")
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        animationBehavior = .none
        hidesOnDeactivate = false

        let form = QuickAddPanelForm { [weak self] size in self?.resize(to: size) }
            .environmentObject(data)
            .environmentObject(model)
        let hosting = NSHostingView(rootView: form)
        hosting.sizingOptions = []
        contentView = hosting

        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.hideIfLeft() }
            .store(in: &cancellables)
        // Touch ID's prompt takes the keyboard: give it back once unlocked.
        MacAppLock.shared.$isLocked
            .dropFirst()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.makeKey()
            }
            .store(in: &cancellables)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc.
    override func cancelOperation(_ sender: Any?) { hide() }

    func show() {
        MacAppLock.shared.lockIfExpired()
        // A little above the middle of the screen in use.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let top = area.maxY - area.height * 0.2
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: max(area.minY, top - frame.height)))
        }
        makeKeyAndOrderFront(nil)
        // Once the form is on screen: the first time, it isn't listening yet.
        DispatchQueue.main.async { QuickAddPanelForm.shown.send() }
    }

    func hide() {
        FloatingPanel.closeCurrent()
        orderOut(nil)
        MacAppLock.shared.lockIfExpired()
    }

    /// Closes once the keyboard goes elsewhere, but not for its own menus or while Dime is being unlocked.
    private func hideIfLeft() {
        guard isVisible, !isKeyWindow, !MacAppLock.shared.isLocked else { return }
        if childWindows?.contains(where: \.isKeyWindow) == true { return }
        hide()
    }

    /// Grows and shrinks from its top edge.
    private func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0, size != frame.size else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
        invalidateShadow()
    }
}

private struct QuickAddPanelForm: View {
    /// Sent each time the panel opens, which the view it keeps can't tell by itself.
    static let shown = PassthroughSubject<Void, Never>()

    let onResize: (CGSize) -> Void
    @AppStorage("colourScheme", store: dimeDefaults) private var colourScheme = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous)
        QuickAddView(opened: Self.shown.eraseToAnyPublisher())
            .fontDesign(.rounded)
            .focusEffectDisabled()
            .clipShape(shape)
            .overlay(shape.strokeBorder(DMFloating.border, lineWidth: 1))
            .fixedSize()
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { let size = proxy.size; DispatchQueue.main.async { onResize(size) } }
                    .onChange(of: proxy.size) { _, size in DispatchQueue.main.async { onResize(size) } }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .preferredColorScheme(colourScheme == 1 ? .light : colourScheme == 2 ? .dark : nil)
    }
}

// MARK: - Settings

struct QuickAddShortcutRow: View {
    @ObservedObject private var shortcuts = QuickAddShortcut.shared
    @State private var isRecording = false
    @State private var problem: KeyShortcutValue.Problem?
    @State private var monitor: Any?

    var body: some View {
        SettingsRow(title: String(localized: "Quick Add shortcut"), detail: detail) {
            HStack(spacing: 4) {
                // Keeps its place when there's nothing to remove, so nothing moves.
                IconButton(symbol: "xmark", help: String(localized: "Remove Shortcut")) {
                    stop()
                    shortcuts.set(nil)
                }
                .opacity(shortcuts.shortcut == nil ? 0 : 1)
                .disabled(shortcuts.shortcut == nil)
                .accessibilityHidden(shortcuts.shortcut == nil)
                Button { isRecording ? stop() : record() } label: {
                    // As wide as its longest wording, so it doesn't change size while recording.
                    ZStack {
                        Text("Type shortcut…").hidden()
                        Text("Set Shortcut…").hidden()
                        Text(isRecording ? String(localized: "Type shortcut…") : shortcuts.shortcut.map { "\u{2066}\($0.label)\u{2069}" } ?? String(localized: "Set Shortcut…"))
                    }
                    .fixedSize()
                    .frame(minWidth: 116)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Quick Add shortcut")
                .accessibilityValue(isRecording ? String(localized: "Type shortcut…") : shortcuts.shortcut?.label ?? String(localized: "None"))
                .accessibilityIdentifier("quickAddShortcut")
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    /// Always one line, so the row keeps its height.
    private var detail: String {
        switch problem {
        case .needsModifiers: return String(localized: "Use ⌘ or ⌃ with another modifier, or a function key.")
        case .usedByDime: return String(localized: "Dime already uses that one. Try another.")
        case nil: return shortcuts.isUnavailable
            ? String(localized: "Another app has this shortcut. Try another.")
            : String(localized: "Opens Quick Add from any app.")
        }
    }

    private func record() {
        problem = nil
        isRecording = true
        shortcuts.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stop()
                return nil
            }
            switch KeyShortcutValue.reading(event) {
            case let .success(value):
                stop()
                shortcuts.set(value)
            case let .failure(found):
                problem = found
            }
            return nil
        }
    }

    private func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        problem = nil
        shortcuts.listen()
    }
}
