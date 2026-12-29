//
//  MacSentry.swift
//  DimeMac
//
//  Crash and hang reports for the Mac app, with the same project and privacy rules as the iPhone's
//  SentryBootstrap: no personal data, no screenshots, no breadcrumbs that could hold what people typed.
//

import Foundation
import Sentry

enum MacSentry {
    static func start() {
        // Hosted tests launch the app. Leave the SDK uninitialized so swizzling stays out of the suite.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        SentrySDK.start { options in
            options.dsn = SentryBootstrapDSN.value
            options.debug = false
            options.sendDefaultPii = false

            let bundle = Bundle.main
            let identifier = bundle.bundleIdentifier ?? "com.rafaelsoh.dime"
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            options.releaseName = "\(identifier)@\(version)+\(build)"
            options.dist = "macos"

            #if DEBUG
            // Debug launches stay off so local development does not use up the event quota.
            options.enabled = false
            options.environment = "debug"
            #else
            options.enabled = true
            options.environment = "production"
            #endif

            options.enableCrashHandler = true
            options.enableAppHangTracking = true
            options.appHangTimeoutInterval = 2

            // Nothing that could copy amounts, notes or names into a report.
            options.tracesSampleRate = 0
            options.enableAutoPerformanceTracing = false
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableCoreDataTracing = false
            options.enableFileIOTracing = false
        }
        SentrySDK.configureScope { scope in
            scope.setTag(value: "macos", key: "platform.app")
        }
    }
}

/// The public client DSN, shared with the iPhone app's SentryBootstrap. Not a secret.
enum SentryBootstrapDSN {
    static let value = "https://5fdecbeabf0c674b906c7205c6160707@o4512495284846592.ingest.us.sentry.io/4512495286812672"
}
