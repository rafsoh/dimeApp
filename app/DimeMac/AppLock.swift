//
//  AppLock.swift
//  DimeMac
//
//  App Lock on the Mac: Touch ID, Apple Watch or the Mac's password. The rules and the grace period are the iPhone's.
//  Locking hides what every Dime window shows, sheets and the menu bar panel included, and puts a lock in its place.
//  Nothing is closed, so an unfinished transaction is still there after unlocking.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class MacAppLock: ObservableObject {
    static let shared = MacAppLock()

    @Published private(set) var isLocked = false

    private let lock = AppLockViewModel.shared
    private var cancellables: Set<AnyCancellable> = []
    /// The lock view over each window.
    private var covers: [ObjectIdentifier: Cover] = [:]
    /// Asked once each time it locks. After cancelling, Unlock asks again, not every click on a window.
    private var hasAsked = false

    private struct Cover {
        weak var window: NSWindow?
        weak var content: NSView?
        let view: NSView
    }

    func start() {
        guard cancellables.isEmpty else { return }

        lock.$isAppLockEnabled.combineLatest(lock.$isAppUnLocked)
            .map { enabled, unlocked in enabled && !unlocked }
            .removeDuplicates()
            .sink { [weak self] locked in self?.set(locked) }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.lock.sceneWillResignActive() }
            .store(in: &cancellables)
        center.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.lock.sceneDidBecomeActive()
                self?.askOnce()
            }
            .store(in: &cancellables)
        // A window or panel opened while locked is covered before it's drawn.
        for name in [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            center.publisher(for: name)
                .sink { [weak self] note in
                    guard let self, self.isLocked, let window = note.object as? NSWindow else { return }
                    self.cover(window)
                }
                .store(in: &cancellables)
        }
    }

    func unlock() { lock.appLockValidation() }

    /// Quick Add opens over other apps without Dime becoming active, which is when the grace period is checked.
    func lockIfExpired() {
        guard NSApp?.isActive != true else { return }
        lock.sceneWillEnterForeground()
    }

    private func set(_ locked: Bool) {
        isLocked = locked
        if locked {
            hasAsked = false
            NSApp?.windows.forEach(cover)
            if NSApp?.isActive == true { askOnce() }
        } else {
            for cover in covers.values {
                cover.view.removeFromSuperview()
                cover.content?.isHidden = false
            }
            covers = [:]
        }
    }

    private func askOnce() {
        guard isLocked, !hasAsked else { return }
        hasAsked = true
        // After the event that locked or activated Dime.
        DispatchQueue.main.async { [weak self] in self?.unlock() }
    }

    private func cover(_ window: NSWindow) {
        // Not the menu bar icon itself, an open menu, or a system panel.
        guard window.className != "NSStatusBarWindow", window.level != .popUpMenu, !(window is NSSavePanel),
              let content = window.contentView, let frame = content.superview,
              covers[ObjectIdentifier(window)]?.content !== content else { return }
        covers[ObjectIdentifier(window)]?.view.removeFromSuperview()

        window.makeFirstResponder(nil)
        let view = NSHostingView(rootView: AppLockCover())
        view.sizingOptions = []
        view.frame = content.frame
        view.autoresizingMask = [.width, .height]
        // Hidden, not only drawn over: nothing under it can be clicked, tabbed to or read out.
        content.isHidden = true
        // Above the content but under the window's own buttons, which still work.
        frame.addSubview(view, positioned: .above, relativeTo: content)
        covers[ObjectIdentifier(window)] = Cover(window: window, content: content, view: view)
    }
}

/// What a locked window shows.
private struct AppLockCover: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(DM.secondary)
            Text("Dime is locked").dmText(.heading)
            Button("Unlock…") { MacAppLock.shared.unlock() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("unlockDime")
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DM.background)
        .ignoresSafeArea()
    }
}

// MARK: - Settings

struct AppLockRows: View {
    @ObservedObject private var lock = AppLockViewModel.shared

    var body: some View {
        SettingsGroup(title: String(localized: "Privacy")) {
            SettingsRow(title: String(localized: "App Lock"), detail: detail) {
                // Shows the saved state: it only changes once Touch ID or the password succeeds.
                Toggle("App Lock", isOn: Binding(get: { lock.isAppLockEnabled }, set: { lock.appLockStateChange(appLockState: $0) }))
                    .labelsHidden()
            }
            // Always there, so turning App Lock on moves nothing.
            SettingsRow(title: String(localized: "Grace period"), detail: String(localized: "How long you can use other apps before Dime locks again.")) {
                MenuField(options: AppLockGracePeriod.allCases.map { ($0, $0.title) }, selection: $lock.gracePeriod)
                    .frame(width: 150)
                    .disabled(!lock.isAppLockEnabled)
            }
        }
    }

    private var detail: String {
        lock.enrollmentError
            ? String(localized: "This Mac has no Touch ID or password to lock Dime with. Set a password in System Settings first.")
            : String(localized: "Ask for Touch ID or your Mac’s password to see Dime.")
    }
}
