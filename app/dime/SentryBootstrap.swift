//
//  SentryBootstrap.swift
//  dime
//
//  Starts Sentry before the persistent store loads. Debug builds and unit tests do not send events.
//

import Foundation
import Sentry
import SwiftUI
import UIKit

enum SentryBootstrap {
    /// Public client DSN. An auth token is not part of this value and must not be committed.
    static let dsn = "https://5fdecbeabf0c674b906c7205c6160707@o4512495284846592.ingest.us.sentry.io/4512495286812672"

    private static let keptAutomaticBreadcrumbCategories: Set<String> = [
        "app.lifecycle",
        "device.event",
        "ui.lifecycle"
    ]

    private static let keptScreenKeys: Set<String> = ["screen"]

    static func start() {
        // Hosted tests launch the app. Leave the SDK uninitialized so swizzling stays out of the suite.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        SentrySDK.start { options in
            options.dsn = dsn
            options.debug = false
            options.sendDefaultPii = false
            options.enableScopePersistence = false
            options.initialScope = { scope in
                scope.setUser(nil)
                return scope
            }

            let bundle = Bundle.main
            let identifier = bundle.bundleIdentifier ?? "com.rafaelsoh.dime"
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            options.releaseName = "\(identifier)@\(version)+\(build)"

            #if DEBUG
            // Debug launches stay off so local development does not consume the free event quota.
            options.enabled = false
            options.environment = "debug"
            #else
            options.enabled = true
            options.environment = "production"
            #endif

            options.enableCrashHandler = true
            options.enableAppHangTracking = true
            options.appHangTimeoutInterval = 2
            options.enableWatchdogTerminationTracking = true
            options.enablePersistingTracesWhenCrashing = true
            options.tracesSampleRate = NSNumber(value: 0.1)
            options.enableAutoPerformanceTracing = true
            options.enableUIViewControllerTracing = true
            options.enableSwizzling = true

            // Screenshots, view hierarchies, and session replay contain amounts, notes, and names.
            options.attachScreenshot = false
            options.attachViewHierarchy = false
            options.beforeCaptureScreenshot = { _ in false }
            options.beforeCaptureViewHierarchy = { _ in false }
            options.sessionReplay.sessionSampleRate = 0
            options.sessionReplay.onErrorSampleRate = 0

            // These automatic integrations copy user-entered text into spans or breadcrumbs:
            // Core Data predicates, file paths, network bodies, and control labels.
            options.enableUserInteractionTracing = false
            options.enableCoreDataTracing = false
            options.enableFileIOTracing = false
            options.enableDataSwizzling = false
            options.enableFileManagerSwizzling = false
            options.enableNetworkTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableCaptureFailedRequests = false

            options.beforeBreadcrumb = { crumb in
                scrub(breadcrumb: crumb)
            }
            options.beforeSend = { event in
                annotateHang(scrub(event: event))
            }
        }

        DataIntegrityLog.flushPending()
        HangWatchdog.shared.start()
    }

    /// Exception types Sentry gives app hangs, such as "App Hang Fully Blocked" and "Fatal App Hang Non Fully Blocked".
    static func isHang(_ type: String) -> Bool {
        type.contains("App Hang") || type.contains("App Hanging")
    }

    /// Adds what the hang watchdog saw to an app hang: as tags, so hangs can be searched by them, and as context.
    /// A hang whose stack has no app frames but `main` is also grouped by them, rather than all together under
    /// `dimeApp.$main` (DIME-IOS-9, DIME-IOS-A), where a paused process and a busy main thread looked the same.
    static func annotateHang(_ event: Event) -> Event {
        guard let type = event.exceptions?.first?.type, isHang(type) else {
            return event
        }

        let fatal = type.hasPrefix("Fatal")
        guard let report = HangWatchdog.shared.stallReport(fatal: fatal) else {
            var tags = event.tags ?? [:]
            tags["hang.watchdog"] = "none"
            event.tags = tags
            return event
        }

        var tags = event.tags ?? [:]
        for (key, value) in HangWatchdog.tags(from: report) {
            tags[key] = value
        }
        tags["hang.watchdog"] = "seen"
        event.tags = tags

        var context = event.context ?? [:]
        context["main_thread"] = report
        event.context = context

        if !hasAppFrames(event) {
            let kind = fatal ? "fatal" : (type.contains("Non Fully") ? "partial" : "full")
            event.fingerprint = [
                "app-hang-without-app-frames",
                kind,
                report["paused"] == "true" ? "paused" : (report["runLoop"] ?? "unknown"),
                report["operation"] ?? "none"
            ]
        }
        return event
    }

    /// Whether the hang's stack shows any of Dime's own code besides its entry point.
    private static func hasAppFrames(_ event: Event) -> Bool {
        var frames = event.exceptions?.flatMap { $0.stacktrace?.frames ?? [] } ?? []
        for thread in event.threads ?? [] where thread.crashed?.boolValue == true || thread.current?.boolValue == true {
            frames += thread.stacktrace?.frames ?? []
        }
        return frames.contains { frame in
            guard frame.inApp?.boolValue == true, let function = frame.function else { return false }
            return function != "main" && !function.hasSuffix("$main") && !function.contains("Sentry")
        }
    }

    @MainActor private static var lastSheet: (name: String, uptime: TimeInterval)?

    @MainActor fileprivate static func recordSheetPresentation(_ name: StaticString) {
        let route = String(describing: name)
        let uptime = ProcessInfo.processInfo.systemUptime
        // SwiftUI can ask for the same content more than once during a transition.
        if let lastSheet, lastSheet.name == route, uptime - lastSheet.uptime < 1 {
            return
        }

        lastSheet = (route, uptime)
        DataIntegrityLog.breadcrumb("presenting sheet", tokens: ["sheet": route])
    }

    static func scrub(event: Event) -> Event {
        event.user = nil
        event.request = nil
        event.serverName = nil

        if var context = event.context {
            for (section, values) in context {
                var values = values
                for key in ["name", "id", "vendor_id", "device_app_hash", "email", "username", "ip_address"] {
                    values.removeValue(forKey: key)
                }
                context[section] = values
            }
            context.removeValue(forKey: "User Interaction")
            context.removeValue(forKey: "view_hierarchy")
            event.context = context
        }

        // An exception's reason can describe the record involved, with its amount, note and dates.
        for exception in event.exceptions ?? [] {
            if let value = exception.value as String? {
                exception.value = DataIntegrityLog.redactedExceptionReason(value)
            }
        }

        event.breadcrumbs = event.breadcrumbs?.compactMap { scrub(breadcrumb: $0) }
        return event
    }

    static func scrub(breadcrumb crumb: Breadcrumb) -> Breadcrumb? {
        if crumb.category == "data.integrity" {
            return crumb
        }

        guard keptAutomaticBreadcrumbCategories.contains(crumb.category) else {
            return nil
        }

        if let message = crumb.message, !isSafeAutomaticMessage(message) {
            return nil
        }

        if let data = crumb.data {
            for (key, value) in data {
                // A view controller's class name says which screen was open, which is what the 3.1 (8)
                // SwiftUI renderer crash (DIME-IOS-22) and the hangs without app frames need. It's kept when
                // it reads as a class name; everything else is removed.
                if Self.keptScreenKeys.contains(key), let name = value as? String, isSafeAutomaticMessage(name) {
                    continue
                }

                crumb.setData(value: nil, key: key)
            }
        }
        return crumb
    }

    /// View-controller class names and lifecycle words. Digits and quotes are rejected so a label
    /// that includes an amount or a note cannot ride along.
    private static func isSafeAutomaticMessage(_ message: String) -> Bool {
        guard message.count <= 180 else {
            return false
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._ <>:-")
        return message.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

extension View {
    @MainActor
    func diagnosedSheet<Sheet: View>(
        _ name: StaticString,
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping @MainActor () -> Sheet
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            let _ = SentryBootstrap.recordSheetPresentation(name)
            content()
        }
    }

    @MainActor
    func diagnosedSheet<Item: Identifiable, Sheet: View>(
        _ name: StaticString,
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping @MainActor (Item) -> Sheet
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { selection in
            let _ = SentryBootstrap.recordSheetPresentation(name)
            content(selection)
        }
    }
}

// MARK: - Hang watchdog

/// Notes, as breadcrumbs and tags, what was going on when the main thread stopped answering, so a hang without app
/// frames can still be told apart. Most of DIME-IOS-9's reports show the main thread asleep in its run loop, which
/// is either the whole process paused by iOS (not a hang Dime can fix) or the main queue waiting behind something
/// that isn't on the stack. The watchdog says which:
///
/// - `runLoop`: whether the main run loop was asleep or awake, and its mode, which names a modal or nested loop.
/// - `paused`: whether the watchdog's own thread stopped too, meaning the process was paused, not the main thread.
/// - `operation`, `entity`, `site`: the fetch, count or save running on the main thread (`MainThreadActivity`).
/// - `cloudKit`: the CloudKit events in flight, `appState` and `screen`, and the memory in use.
///
/// It sends no events of its own. Breadcrumbs go out with the hang Sentry reports, and the hang's tags and context
/// are filled in by `SentryBootstrap.annotateHang`, from the stall saved here, the run before for a fatal hang.
final class HangWatchdog {
    static let shared = HangWatchdog()

    /// When a stall is first noted: before Sentry's own 2-second threshold, so the breadcrumb is in its report.
    private static let stages: [TimeInterval] = [1, 4, 10, 30]
    private static let tickInterval: TimeInterval = 0.25
    /// How often the main thread is asked to answer. Each ask wakes it, so not on every tick.
    private static let pingInterval: TimeInterval = 0.5
    /// A tick this late means the watchdog's thread was stopped too: the process was paused.
    private static let pauseThreshold: TimeInterval = 1
    private static let savedStallKey = "dime.hangWatchdog.lastStall"

    struct Stall {
        var startedAt: TimeInterval
        var stage = 0
        var paused = false
        var report: [String: String] = [:]
    }

    private let lock = NSLock()
    private var started = false
    private var lastTick: TimeInterval = 0
    private var lastPauseEnd: TimeInterval = 0
    private var pingSentAt: TimeInterval?
    private var lastAnsweredAt: TimeInterval = 0
    private var stall: Stall?
    private var runLoopAsleep = false
    private var runLoopChangedAt: TimeInterval = 0
    private var appState = "launching"
    private var clearTagsWork: DispatchWorkItem?

    /// The last stall of this run, for a hang Sentry reports once the main thread answers again.
    private var lastStallReport: [String: String]?
    /// The stall the run before ended in, for a fatal hang Sentry sends from it at this launch.
    private(set) var previousRunStall: [String: String]?

    private static var uptime: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// Call once, on the main thread, after Sentry has started.
    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !started else { return }
        started = true

        let defaults = UserDefaults.standard
        previousRunStall = defaults.dictionary(forKey: Self.savedStallKey) as? [String: String]
        defaults.removeObject(forKey: Self.savedStallKey)

        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue,
            true,
            CFIndex.max
        ) { [weak self] _, activity in
            self?.runLoopChanged(asleep: activity == .beforeWaiting)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)

        let center = NotificationCenter.default
        let states: [(Notification.Name, String)] = [
            (UIApplication.didBecomeActiveNotification, "active"),
            (UIApplication.willResignActiveNotification, "inactive"),
            (UIApplication.didEnterBackgroundNotification, "background"),
            (UIApplication.willEnterForegroundNotification, "foregrounding")
        ]
        for (name, state) in states {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.setAppState(state)
            }
        }
        DispatchQueue.main.async { [weak self] in
            switch UIApplication.shared.applicationState {
            case .active: self?.setAppState("active")
            case .inactive: self?.setAppState("inactive")
            case .background: self?.setAppState("background")
            @unknown default: break
            }
        }

        lastTick = Self.uptime
        // The watchdog lives as long as the app, so its thread holds on to it.
        let thread = Thread { [self] in
            while true {
                tick()
                Thread.sleep(forTimeInterval: Self.tickInterval)
            }
        }
        thread.name = "dime.hang-watchdog"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func runLoopChanged(asleep: Bool) {
        lock.lock()
        runLoopAsleep = asleep
        runLoopChangedAt = Self.uptime
        lock.unlock()
    }

    private func setAppState(_ state: String) {
        lock.lock()
        appState = state
        lock.unlock()

        if state == "background" || state == "foregrounding" {
            MainThreadActivity.setInBackground(state == "background")
        }

        Self.setSentryHangTracking(pausedFor: state)
    }

    /// Sentry's own hang tracking is paused while the app is in the background, and picks up again as it comes back.
    ///
    /// iOS suspends a backgrounded app, and a Mac running the iPad app naps it once its window is hidden. Sentry's
    /// detector thread stops along with the main thread, so when it wakes it counts the whole time asleep as the main
    /// thread blocked, and a process ended while suspended is sent at the next launch as a fatal hang. Those made up
    /// most of DIME-IOS-9 and A, and the Mac reports (iPad8,6) in DIME-IOS-86, 87, 88 and 8C, whose breadcrumbs show
    /// `process paused` with `appState` background right before them. Nothing in the app was running.
    /// `HangWatchdog` keeps watching in the background, so a real stall there still leaves its breadcrumbs.
    private static var sentryHangTrackingPaused = false

    private static func setSentryHangTracking(pausedFor state: String) {
        let pause: Bool
        switch state {
        case "background": pause = true
        case "foregrounding", "active": pause = false
        default: return
        }

        DispatchQueue.main.async {
            guard pause != sentryHangTrackingPaused else { return }
            sentryHangTrackingPaused = pause
            if pause {
                SentrySDK.pauseAppHangTracking()
            } else {
                SentrySDK.resumeAppHangTracking()
            }
            DataIntegrityLog.breadcrumb(pause ? "hang tracking paused" : "hang tracking resumed")
        }
    }

    private func tick() {
        let now = Self.uptime

        lock.lock()
        let gap = now - lastTick
        lastTick = now
        if gap > Self.pauseThreshold {
            // Every thread stopped, this one too: iOS paused the process, as it does in the background. That's not
            // the main thread hanging, so a ping still out is sent again rather than counted from before the pause.
            lastPauseEnd = now
            let answerPending = pingSentAt != nil
            let state = appState
            if var current = stall {
                current.paused = true
                stall = current
            } else {
                pingSentAt = nil
            }
            lock.unlock()
            MainThreadActivity.processPaused()
            DataIntegrityLog.breadcrumb(
                "process paused",
                numbers: ["ms": Int(gap * 1000)],
                flags: ["mainAnswerPending": answerPending],
                tokens: ["appState": state]
            )
            return
        }

        guard let sentAt = pingSentAt else {
            guard now - lastAnsweredAt >= Self.pingInterval else {
                lock.unlock()
                return
            }
            pingSentAt = now
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                self?.answered()
            }
            return
        }

        let waited = now - sentAt
        let stage = stall?.stage ?? 0
        let due = stage < Self.stages.count && waited >= Self.stages[stage]
        lock.unlock()

        guard due else { return }

        // Read without holding the lock: the run loop's own lock and the activity's are taken here, and the main
        // thread's run loop observer takes this one.
        let activity = MainThreadActivity.snapshot()
        let mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()).map { $0.rawValue as String } ?? "none"
        let memory = Self.memoryFootprintMegabytes()

        lock.lock()
        // The main thread may have answered meanwhile.
        guard pingSentAt == sentAt else {
            lock.unlock()
            return
        }
        // The process was paused during the wait if the last pause ended after the ping went out.
        var current = stall ?? Stall(startedAt: sentAt, paused: lastPauseEnd > sentAt)
        current.stage = stage + 1
        current.report = report(waitedFor: waited, stall: current, now: now, activity: activity, mode: mode, memory: memory)
        stall = current
        let report = current.report
        lastStallReport = report
        clearTagsWork?.cancel()
        clearTagsWork = nil
        lock.unlock()

        UserDefaults.standard.set(report, forKey: Self.savedStallKey)
        record(report, message: "main thread stalled")
    }

    /// On the main thread, when it gets to the watchdog's ping.
    private func answered() {
        let now = Self.uptime

        lock.lock()
        pingSentAt = nil
        lastAnsweredAt = now
        guard let finished = stall else {
            lock.unlock()
            return
        }
        stall = nil
        var report = finished.report
        report["recoveredAfterMs"] = String(Int((now - finished.startedAt) * 1000))
        report["paused"] = String(finished.paused)
        lastStallReport = report

        // Sentry sends the hang once it sees the main thread answer, a moment after this; the tags stay a while for it.
        let work = DispatchWorkItem { [weak self] in
            SentrySDK.configureScope { scope in
                for key in HangWatchdog.tagKeys {
                    scope.removeTag(key: key)
                }
            }
            self?.lock.lock()
            self?.clearTagsWork = nil
            self?.lock.unlock()
        }
        clearTagsWork = work
        lock.unlock()

        UserDefaults.standard.removeObject(forKey: Self.savedStallKey)
        DataIntegrityLog.breadcrumb(
            "main thread recovered",
            numbers: ["ms": Int((now - finished.startedAt) * 1000)],
            flags: ["paused": finished.paused],
            tokens: ["operation": report["operation"] ?? "none"]
        )
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: work)
    }

    /// Called with the lock held.
    private func report(waitedFor waited: TimeInterval, stall: Stall, now: TimeInterval, activity: MainThreadActivity.Snapshot, mode: String, memory: Int?) -> [String: String] {

        var report: [String: String] = [
            "waitedMs": String(Int(waited * 1000)),
            "runLoop": runLoopAsleep ? "asleep" : "awake",
            "runLoopUnchangedMs": String(Int((now - runLoopChangedAt) * 1000)),
            "runLoopMode": DataIntegrityLog.safeToken(mode),
            "paused": String(stall.paused),
            "appState": appState,
            "operation": activity.operation.map { [$0, activity.entity].compactMap { $0 }.joined(separator: ":") } ?? "none",
            "cloudKit": activity.cloudKit.isEmpty ? "none" : activity.cloudKit.joined(separator: "+"),
            "screen": activity.screen.map(DataIntegrityLog.safeToken) ?? "unknown"
        ]

        if let since = activity.since {
            report["operationMs"] = String(Int((now - since) * 1000))
        }
        if let file = activity.file {
            let name = file.split(separator: "/").last.map(String.init) ?? file
            let function = activity.function.map { String($0.prefix { $0 != "(" }) } ?? "?"
            report["site"] = DataIntegrityLog.safeToken("\(name):\(function)")
        }
        if let memory {
            report["memoryMB"] = String(memory)
        }
        return report
    }

    static let tagKeys = ["hang.runloop", "hang.paused", "hang.operation", "hang.cloudkit", "hang.appstate", "hang.screen"]

    static func tags(from report: [String: String]) -> [String: String] {
        [
            "hang.runloop": report["runLoop"] ?? "unknown",
            "hang.paused": report["paused"] ?? "unknown",
            "hang.operation": report["operation"] ?? "none",
            "hang.cloudkit": report["cloudKit"] ?? "none",
            "hang.appstate": report["appState"] ?? "unknown",
            "hang.screen": report["screen"] ?? "unknown"
        ]
    }

    private func record(_ report: [String: String], message: String) {
        var numbers: [String: Int] = [:]
        var tokens: [String: String] = [:]
        for (key, value) in report {
            if let number = Int(value) {
                numbers[key] = number
            } else {
                tokens[key] = value
            }
        }
        DataIntegrityLog.breadcrumb(message, numbers: numbers, tokens: tokens)

        let tags = Self.tags(from: report)
        SentrySDK.configureScope { scope in
            for (key, value) in tags {
                scope.setTag(value: value, key: key)
            }
        }
    }

    /// The stall for a hang Sentry reports now: this run's, or for a fatal hang the one the run before ended in.
    func stallReport(fatal: Bool) -> [String: String]? {
        if fatal {
            return previousRunStall
        }
        lock.lock()
        defer { lock.unlock() }
        return stall?.report ?? lastStallReport
    }

    /// The app's memory footprint, as Xcode and the watchdog count it.
    static func memoryFootprintMegabytes() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int(info.phys_footprint / 1_048_576)
    }
}
