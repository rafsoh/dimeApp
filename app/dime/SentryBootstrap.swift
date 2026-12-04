//
//  SentryBootstrap.swift
//  dime
//
//  Starts Sentry before the persistent store loads. Debug builds and unit tests do not send events.
//

import Foundation
import Sentry
import SwiftUI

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
                scrub(event: event)
            }
        }

        DataIntegrityLog.flushPending()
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
