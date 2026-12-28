//
//  DataIntegrityLog.swift
//  dime
//
//  Privacy-safe diagnostics for store loading, migration, sync, backup, and bulk deletion.
//  Callers may pass counts, booleans, and short tokens (error domains, event types).
//  They must not pass notes, amounts, names, or any other user-entered text.
//

import CloudKit
import CoreData
import Foundation
import os

#if canImport(Sentry)
import Sentry
#endif

enum DataIntegrityLog {
    struct FailureSummary: Equatable {
        var domain: String
        var code: Int
        /// Domains and codes only, never `userInfo` values or localized text.
        var chain: String
    }

    private static let logger = Logger(subsystem: "com.rafaelsoh.dime", category: "DataIntegrity")
    private static let lock = NSLock()
    private static let pendingKey = "dime.dataIntegrity.pending"
    private static let maximumPending = 40
    private static let suiteName = "group.com.rafaelsoh.dime"
    private static let allowedTokenCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-")

    #if canImport(Sentry)
    /// Sentry writes every breadcrumb to disk for its watchdog-termination reports, and the first cast of a
    /// record's values can stall. Done on the main thread during a CloudKit event, that ended the app
    /// (DIME-IOS-1Q). Serial, so breadcrumbs keep their order.
    private static let sentryQueue = DispatchQueue(label: "com.rafaelsoh.dime.dataIntegrity", qos: .utility)
    #endif

    /// A breadcrumb. `persist` keeps it for the app to forward when this process has no Sentry SDK
    /// (widgets and intents). Routine breadcrumbs stay in memory only.
    static func breadcrumb(
        _ message: String,
        numbers: [String: Int] = [:],
        flags: [String: Bool] = [:],
        tokens: [String: String] = [:],
        persist: Bool = false
    ) {
        deliver(message: message, capture: false, error: nil, numbers: numbers, flags: flags, tokens: tokens, persist: persist)
    }

    static func capture(
        _ message: String,
        numbers: [String: Int] = [:],
        flags: [String: Bool] = [:],
        tokens: [String: String] = [:]
    ) {
        deliver(message: message, capture: true, error: nil, numbers: numbers, flags: flags, tokens: tokens, persist: true)
    }

    static func capture(
        _ error: Error,
        message: String,
        numbers: [String: Int] = [:],
        flags: [String: Bool] = [:],
        tokens: [String: String] = [:]
    ) {
        deliver(message: message, capture: true, error: error, numbers: numbers, flags: flags, tokens: tokens, persist: true)
    }

    /// One captured event per app version for this key, shared across the app and its extensions. `chainOf`
    /// adds the error's domain and code chain without grouping the event under that error.
    static func captureOnce(
        key: String,
        message: String,
        tags: [String: String]? = nil,
        fingerprint: [String]? = nil,
        numbers: [String: Int] = [:],
        flags: [String: Bool] = [:],
        tokens: [String: String] = [:],
        chainOf error: Error? = nil
    ) {
        let storageKey = onceStorageKey(key)
        let chain = error.map { failureSummary(for: $0).chain }
        let deliverOnce = {
            // Reading and writing the app-group flag waits on the preferences daemon.
            guard markOnce(storageKey) else {
                return
            }

            deliver(message: message, capture: true, error: nil, numbers: numbers, flags: flags, tokens: tokens, persist: true, chain: chain, tags: tags, fingerprint: fingerprint)
        }

        #if canImport(Sentry)
        sentryQueue.async(execute: deliverOnce)
        #else
        // Extensions can be stopped as soon as they return, so their records are stored right away.
        deliverOnce()
        #endif
    }

    static func failureSummary(for error: Error) -> FailureSummary {
        var parts: [String] = []
        var pending: [NSError] = [error as NSError]
        var seen = 0

        while let next = pending.popLast(), seen < 8 {
            seen += 1
            parts.append("\(safeToken(next.domain)):\(next.code)")

            if let underlying = next.userInfo[NSUnderlyingErrorKey] as? Error {
                pending.append(underlying as NSError)
            }

            if let multiple = next.userInfo[NSMultipleUnderlyingErrorsKey] as? [Any] {
                pending.append(contentsOf: multiple.prefix(4).compactMap { $0 as? Error }.map { $0 as NSError })
            }

            // Partial CloudKit failures can carry the record itself. Keep the error code only.
            if let partial = next.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Any] {
                let partialErrors = partial.values.compactMap { $0 as? Error }.prefix(3)
                pending.append(contentsOf: partialErrors.map { $0 as NSError })
            }
        }

        let primary = error as NSError
        let chain = parts.joined(separator: " | ")
        return FailureSummary(domain: safeToken(primary.domain), code: primary.code, chain: String(chain.prefix(300)))
    }

    /// Sends diagnostics an extension stored in the app group. No-op until the app starts Sentry.
    static func flushPending() {
        #if canImport(Sentry)
        sentryQueue.async {
            for record in dequeueAll() {
                send(record)
            }
        }
        #endif
    }

    // MARK: - Delivery

    private struct PendingRecord: Codable {
        var message: String
        var capture: Bool
        var numbers: [String: Int]
        var flags: [String: Bool]
        var tokens: [String: String]
        var failureDomain: String?
        var failureCode: Int?
        var failureChain: String?
        /// Searchable Sentry tags and a grouping override. Optional so records queued by an older build still decode.
        var tags: [String: String]?
        var fingerprint: [String]?
    }

    private static func deliver(
        message: String,
        capture: Bool,
        error: Error?,
        numbers: [String: Int],
        flags: [String: Bool],
        tokens: [String: String],
        persist: Bool,
        chain: String? = nil,
        tags: [String: String]? = nil,
        fingerprint: [String]? = nil
    ) {
        var safeTokens = tokens.mapValues(safeToken)
        safeTokens["process"] = processToken

        let summary = error.map(failureSummary(for:))
        if let summary {
            safeTokens["failureDomain"] = summary.domain
        }

        let record = PendingRecord(
            message: message,
            capture: capture,
            numbers: numbers,
            flags: flags,
            tokens: safeTokens,
            failureDomain: summary?.domain,
            failureCode: summary?.code,
            failureChain: summary?.chain ?? chain,
            tags: tags?.mapValues(safeToken),
            fingerprint: fingerprint?.map(safeToken)
        )

        logLocally(record)

        #if canImport(Sentry)
        sentryQueue.async {
            send(record)
        }
        #else
        if capture || persist {
            enqueue(record)
        }
        #endif
    }

    private static var processToken: String {
        let identifier = Bundle.main.bundleIdentifier ?? "app"
        return safeToken(identifier.split(separator: ".").last.map(String.init) ?? "app")
    }

    private static func logLocally(_ record: PendingRecord) {
        let numbers = record.numbers.keys.sorted().map { "\($0)=\(record.numbers[$0] ?? 0)" }.joined(separator: " ")
        let flags = record.flags.keys.sorted().map { "\($0)=\(record.flags[$0] == true ? "1" : "0")" }.joined(separator: " ")
        let tokens = record.tokens.keys.sorted().map { "\($0)=\(record.tokens[$0] ?? "")" }.joined(separator: " ")
        logger.notice("\(record.message, privacy: .public) \(numbers, privacy: .public) \(flags, privacy: .public) \(tokens, privacy: .public) \(record.failureChain ?? "", privacy: .public)")
    }

    /// One Sentry issue per message, and per error under it, for events that name no fingerprint.
    static func defaultFingerprint(message: String, domain: String?, code: Int?) -> [String] {
        var fingerprint = ["data-integrity", message]
        if let domain, let code {
            fingerprint += [domain, String(code)]
        }
        return fingerprint
    }

    #if canImport(Sentry)
    private static func send(_ record: PendingRecord) {
        if record.capture {
            let sendEvent: (Scope) -> Void = { scope in
                scope.setContext(value: eventContext(from: record), key: "data_integrity")
                for (key, value) in record.tags ?? [:] {
                    scope.setTag(value: value, key: key)
                }
                // Without a fingerprint Sentry groups these by the thread's stack, which is the same for every
                // integrity event, so data-loss events sat inside "CloudKit sync failed" (DIME-IOS-2J). Each
                // message, and each error under it, gets its own issue.
                scope.setFingerprint(record.fingerprint ?? defaultFingerprint(message: record.message, domain: record.failureDomain, code: record.failureCode))
            }

            if let domain = record.failureDomain, let code = record.failureCode {
                let error = NSError(domain: domain, code: code, userInfo: [
                    NSLocalizedDescriptionKey: "\(domain) \(code)",
                    "chain": record.failureChain ?? ""
                ])
                SentrySDK.capture(error: error, block: sendEvent)
            } else {
                SentrySDK.capture(message: record.message, block: sendEvent)
            }
        } else {
            let crumb = Breadcrumb(level: .info, category: "data.integrity")
            crumb.type = "info"
            crumb.message = record.message
            for (key, value) in context(from: record) {
                crumb.setData(value: value, key: key)
            }
            SentrySDK.addBreadcrumb(crumb)
        }
    }

    private static func eventContext(from record: PendingRecord) -> [String: Any] {
        var renamed: [String: Any] = [:]
        for (key, value) in context(from: record) {
            renamed[eventContextKey(key)] = value
        }
        return renamed
    }

    private static func context(from record: PendingRecord) -> [String: Any] {
        var context: [String: Any] = ["event": record.message]
        for (key, value) in record.numbers {
            context[key] = value
        }
        for (key, value) in record.flags {
            context[key] = value
        }
        for (key, value) in record.tokens {
            context[key] = value
        }
        if let chain = record.failureChain {
            context["chain"] = chain
        }
        return context
    }
    #endif

    // MARK: - Failed reads

    enum ReadFailureReport: Equatable {
        case capture
        case breadcrumb(occurrence: Int)
        case skip
    }

    /// A store that can't be read fails every fetch on every screen, many times a second. Only the first few
    /// distinct failures in a launch become events, so a few people with a broken store can't use up the quota.
    static let maximumCapturedReadFailuresPerLaunch = 5

    private static var readFailureOccurrences: [String: Int] = [:]
    private static var capturedReadFailures = 0

    /// A fetch or count that failed, which the interface would otherwise show as no data. `file` and `function`
    /// name the call site, so each place that loses data is its own Sentry issue, searchable by the `data.site` tag.
    static func readFailed(
        _ error: Error,
        entity: String?,
        operation: String,
        file: String = #fileID,
        function: String = #function
    ) {
        let summary = failureSummary(for: error)
        let site = siteToken(file: file, function: function)
        let entityToken = safeToken(entity ?? "none")
        let key = "\(site).\(entityToken).\(summary.domain).\(summary.code)"

        lock.lock()
        let occurrence = (readFailureOccurrences[key] ?? 0) + 1
        readFailureOccurrences[key] = occurrence
        let report = readFailureReport(occurrence: occurrence, capturedSoFar: capturedReadFailures)
        if report == .capture {
            capturedReadFailures += 1
        }
        lock.unlock()

        let tokens = ["site": site, "entity": entityToken, "operation": operation, "failureDomain": summary.domain]
        let numbers = ["failureCode": summary.code, "occurrence": occurrence]

        switch report {
        case .capture:
            deliver(
                message: "Reading data failed in \(site)",
                capture: true,
                error: nil,
                numbers: numbers,
                flags: ["outOfSpace": isOutOfSpace(error)],
                tokens: tokens,
                persist: true,
                chain: summary.chain,
                tags: [
                    "data.site": site,
                    "data.entity": entityToken,
                    "data.error": "\(summary.domain):\(summary.code)"
                ],
                fingerprint: ["data-read-failed", site, entityToken, summary.domain, String(summary.code)]
            )
        case .breadcrumb:
            deliver(message: "reading data failed", capture: false, error: nil, numbers: numbers, flags: [:], tokens: tokens, persist: false, chain: summary.chain)
        case .skip:
            break
        }
    }

    /// Captured the first time a failure is seen in a launch, while under the launch's cap. Repeats are breadcrumbs
    /// on the 2nd, 10th, 100th… time, so a failing list doesn't push the load and sync trail out of the 100 Sentry keeps.
    static func readFailureReport(occurrence: Int, capturedSoFar: Int) -> ReadFailureReport {
        if occurrence == 1 {
            return capturedSoFar < maximumCapturedReadFailuresPerLaunch ? .capture : .breadcrumb(occurrence: 1)
        }

        var milestone = occurrence
        while milestone >= 10, milestone % 10 == 0 {
            milestone /= 10
        }
        return occurrence == 2 || milestone == 1 ? .breadcrumb(occurrence: occurrence) : .skip
    }

    /// "DataController.results" for `#fileID` "dime/DataController.swift" and `#function` "results(for:in:file:function:)".
    /// Both are written in the source, never by the person.
    static func siteToken(file: String, function: String) -> String {
        let fileName = file.split(separator: "/").last.map(String.init) ?? file
        let type = fileName.hasSuffix(".swift") ? String(fileName.dropLast(6)) : fileName
        let name = function.split(separator: "(").first.map(String.init) ?? function
        return safeToken("\(type).\(name)")
    }

    // MARK: - App group queue

    private static func defaults() -> UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    private static func enqueue(_ record: PendingRecord) {
        lock.lock()
        defer { lock.unlock() }

        var records = decodePending(defaults()?.data(forKey: pendingKey))
        records.append(record)
        if records.count > maximumPending {
            records.removeFirst(records.count - maximumPending)
        }
        defaults()?.set(encodePending(records), forKey: pendingKey)
    }

    private static func dequeueAll() -> [PendingRecord] {
        lock.lock()
        defer { lock.unlock() }

        let records = decodePending(defaults()?.data(forKey: pendingKey))
        defaults()?.removeObject(forKey: pendingKey)
        return records
    }

    private static func decodePending(_ data: Data?) -> [PendingRecord] {
        guard let data else {
            return []
        }
        return (try? JSONDecoder().decode([PendingRecord].self, from: data)) ?? []
    }

    private static func encodePending(_ records: [PendingRecord]) -> Data? {
        try? JSONEncoder().encode(records)
    }

    private static func onceStorageKey(_ key: String) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "dime.dataIntegrity.once.\(safeToken(key)).\(safeToken(version)).\(safeToken(build))"
    }

    private static func markOnce(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let defaults = defaults() else {
            return true
        }
        if defaults.bool(forKey: key) {
            return false
        }
        defaults.set(true, forKey: key)
        return true
    }

    /// The distinct per-record codes inside a CloudKit partial failure (CKError 2), such as "14_26" for
    /// serverRecordChanged and zoneNotFound. Empty when the chain has none.
    static func partialErrorCodes(in error: Error) -> String {
        var codes = Set<Int>()
        var pending: [NSError] = [error as NSError]
        var seen = 0

        while let next = pending.popLast(), seen < 24 {
            seen += 1

            if let partial = next.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Any] {
                for case let itemError as NSError in partial.values.prefix(50) {
                    // CKError 2 itself only says some records failed; the codes under it are the useful part.
                    if !(itemError.domain == CKError.errorDomain && itemError.code == CKError.Code.partialFailure.rawValue) {
                        codes.insert(itemError.code)
                    }

                    // A zone's failure can itself be a partial failure of its records.
                    if itemError.userInfo[CKPartialErrorsByItemIDKey] != nil || itemError.userInfo[NSUnderlyingErrorKey] != nil {
                        pending.append(itemError)
                    }
                }
            }

            if let underlying = next.userInfo[NSUnderlyingErrorKey] as? Error {
                pending.append(underlying as NSError)
            }

            if let multiple = next.userInfo[NSMultipleUnderlyingErrorsKey] as? [Any] {
                pending.append(contentsOf: multiple.prefix(4).compactMap { $0 as? Error }.map { $0 as NSError })
            }
        }

        return codes.sorted().prefix(5).map(String.init).joined(separator: "_")
    }

    /// Whether the store's file couldn't be read for a moment, rather than being damaged or missing: Core Data's
    /// "unknown read error" (NSCocoaErrorDomain 256), or SQLite being busy, locked, out of I/O or refused by data
    /// protection. Every read failed with 256 for two seconds after a Mac running the iPad app came back from two
    /// minutes in the background on 2% battery (DIME-IOS-8Y, 8Z, 90, 91). Never true when storage is full.
    static func isTransientReadFailure(_ error: Error) -> Bool {
        guard !isOutOfSpace(error) else {
            return false
        }

        let transientSQLiteCodes: Set<Int> = [5, 6, 10, 23]
        var pending: [NSError] = [error as NSError]
        var seen = 0

        while let next = pending.popLast(), seen < 12 {
            seen += 1

            switch (next.domain, next.code) {
            case (NSCocoaErrorDomain, NSFileReadUnknownError):
                return true
            case ("NSSQLiteErrorDomain", let code) where transientSQLiteCodes.contains(code & 0xFF):
                return true
            default:
                break
            }

            if let code = (next.userInfo["NSSQLiteErrorDomain"] as? NSNumber)?.intValue, transientSQLiteCodes.contains(code & 0xFF) {
                return true
            }

            if let underlying = next.userInfo[NSUnderlyingErrorKey] as? Error {
                pending.append(underlying as NSError)
            }
        }

        return false
    }

    /// Whether the device ran out of storage anywhere in the error chain: SQLite's "database or disk is full"
    /// (code 13, which Core Data often reports under its own error), a file write out of space, or ENOSPC.
    static func isOutOfSpace(_ error: Error) -> Bool {
        var pending: [NSError] = [error as NSError]
        var seen = 0

        while let next = pending.popLast(), seen < 12 {
            seen += 1

            switch (next.domain, next.code) {
            case ("NSSQLiteErrorDomain", 13), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
                return true
            default:
                break
            }

            if (next.userInfo["NSSQLiteErrorDomain"] as? NSNumber)?.intValue == 13 {
                return true
            }

            if let underlying = next.userInfo[NSUnderlyingErrorKey] as? Error {
                pending.append(underlying as NSError)
            }

            if let multiple = next.userInfo[NSMultipleUnderlyingErrorsKey] as? [Any] {
                pending.append(contentsOf: multiple.prefix(4).compactMap { $0 as? Error }.map { $0 as NSError })
            }
        }

        return false
    }

    /// Crash reasons can carry a whole record. Core Data's relationship and validation exceptions describe the
    /// objects involved: "(source = <Transaction: 0x…> (entity: Transaction; id: … <x-coredata://…>; data: {
    /// amount = 40; currencyCode = CHF; note = "…" … })". The sentence stays; the record, its store id and
    /// anything quoted are removed.
    static func redactedExceptionReason(_ reason: String) -> String {
        var value = reason

        if let range = value.range(of: "data: {") ?? value.range(of: "data: <") {
            value = String(value[..<range.lowerBound]) + "data: <redacted>"
        }

        value = value.replacingOccurrences(of: #"x-coredata://[^\s>]*"#, with: "x-coredata://<redacted>", options: .regularExpression)
        value = value.replacingOccurrences(of: #""[^"]*"?"#, with: "\"<redacted>\"", options: .regularExpression)

        if value.count > 400 {
            value = String(value.prefix(400)) + "…"
        }

        return value
    }

    /// Sentry reads a context's `type` as the kind of context, so a CloudKit event's type arrived as "default"
    /// on every captured event and setup, import and export couldn't be told apart (DIME-IOS-2, 15).
    /// Breadcrumb data has no such key and keeps `type`.
    static func eventContextKey(_ key: String) -> String {
        key == "type" ? "eventType" : key
    }

    /// Keeps error domains and other tokens. Anything with spaces or punctuation is dropped,
    /// because that is where a note, name, or amount would show up.
    static func safeToken(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80, trimmed.unicodeScalars.allSatisfy({ allowedTokenCharacters.contains($0) }) else {
            return "redacted"
        }
        return trimmed
    }
}

extension NSManagedObjectContext {
    /// Fetches, or reports the failure to Sentry and returns nothing. For reads whose callers would show an empty list.
    func fetchReportingFailure<T: NSFetchRequestResult>(
        _ request: NSFetchRequest<T>,
        file: String = #fileID,
        function: String = #function
    ) -> [T] {
        do {
            return try retryingTransientReadFailure(entity: request.entityName, operation: "fetch") {
                try MainThreadActivity.run("fetch", entity: request.entityName, file: file, function: function) {
                    try fetch(request)
                }
            }
        } catch {
            DataIntegrityLog.readFailed(error, entity: request.entityName, operation: "fetch", file: file, function: function)
            return []
        }
    }

    /// Runs a read again once when the file couldn't be read for a moment (see DataIntegrityLog.isTransientReadFailure).
    /// Off the main thread it waits a quarter second first; on it, it tries again straight away rather than stall.
    func retryingTransientReadFailure<T>(entity: String?, operation: String, _ read: () throws -> T) throws -> T {
        do {
            return try read()
        } catch let first where DataIntegrityLog.isTransientReadFailure(first) {
            if !Thread.isMainThread {
                Thread.sleep(forTimeInterval: 0.25)
            }

            let value = try read()
            let summary = DataIntegrityLog.failureSummary(for: first)
            DataIntegrityLog.breadcrumb(
                "read worked when tried again",
                numbers: ["failureCode": summary.code],
                tokens: ["entity": DataIntegrityLog.safeToken(entity ?? "none"), "operation": operation, "failureDomain": summary.domain]
            )
            return value
        }
    }

    /// Counts, or reports the failure to Sentry and returns nil.
    func countReportingFailure<T: NSFetchRequestResult>(
        for request: NSFetchRequest<T>,
        file: String = #fileID,
        function: String = #function
    ) -> Int? {
        do {
            return try retryingTransientReadFailure(entity: request.entityName, operation: "count") {
                try MainThreadActivity.run("count", entity: request.entityName, file: file, function: function) {
                    try count(for: request)
                }
            }
        } catch {
            DataIntegrityLog.readFailed(error, entity: request.entityName, operation: "count", file: file, function: function)
            return nil
        }
    }
}

// MARK: - Main-thread activity

/// What the main thread is doing, for the app's hang watchdog (`HangWatchdog`, in SentryBootstrap.swift). Hangs
/// without app frames (DIME-IOS-9, DIME-IOS-A) were grouped under `main` with nothing to say what was running:
/// the watchdog reads this when the main thread stops answering, and names the work in a breadcrumb. Only code
/// names, entity names and CloudKit event types are kept: never a predicate, a value or anything typed.
///
/// Cheap enough for every fetch: off the main thread it does nothing, and on it one uncontended lock.
enum MainThreadActivity {
    struct Snapshot {
        /// "fetch", "count" or "save".
        var operation: String?
        var entity: String?
        /// The calling file and function, such as "LogView.swift" and "body".
        var file: String?
        var function: String?
        /// When the operation began, in system uptime.
        var since: TimeInterval?
        /// The CloudKit events running now, such as "import".
        var cloudKit: [String]
        /// The tab on screen.
        var screen: String?
    }

    private static let lock = NSLock()
    private static var current = Snapshot(cloudKit: [])
    private static var cloudKitEvents: [UUID: String] = [:]

    /// Runs `body`, noting it as the main thread's work while it runs. Nested work is noted in turn and put back.
    static func run<T>(_ operation: String, entity: String?, file: String, function: String, _ body: () throws -> T) rethrows -> T {
        guard Thread.isMainThread else {
            return try body()
        }

        lock.lock()
        let previous = (current.operation, current.entity, current.file, current.function, current.since)
        current.operation = operation
        current.entity = entity
        current.file = file
        current.function = function
        current.since = ProcessInfo.processInfo.systemUptime
        lock.unlock()

        defer {
            lock.lock()
            (current.operation, current.entity, current.file, current.function, current.since) = previous
            lock.unlock()
        }

        return try body()
    }

    static func cloudKitEventStarted(_ id: UUID, type: String) {
        lock.lock()
        cloudKitEvents[id] = type
        current.cloudKit = cloudKitEvents.values.sorted()
        lock.unlock()
    }

    static func cloudKitEventFinished(_ id: UUID) {
        lock.lock()
        cloudKitEvents.removeValue(forKey: id)
        current.cloudKit = cloudKitEvents.values.sorted()
        lock.unlock()
    }

    static func setScreen(_ screen: String) {
        lock.lock()
        current.screen = screen
        lock.unlock()
    }

    static func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    // MARK: Interruptions

    /// When the app last went to or came back from the background, or iOS last paused the process, in system uptime.
    private static var lastInterruption: TimeInterval = 0
    private static var isInBackground = false

    /// From the hang watchdog, when it finds every thread was stopped.
    static func processPaused() {
        lock.lock()
        lastInterruption = ProcessInfo.processInfo.systemUptime
        lock.unlock()
    }

    /// From the hang watchdog, as the app goes to or comes back from the background.
    static func setInBackground(_ inBackground: Bool) {
        lock.lock()
        lastInterruption = ProcessInfo.processInfo.systemUptime
        isInBackground = inBackground
        lock.unlock()
    }

    /// Whether the app was in the background or paused at any time since `start`, a system uptime. Work timed
    /// across that, such as opening the store, counts time nobody was waiting for it (DIME-IOS-6H).
    static func wasInterrupted(since start: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isInBackground || lastInterruption >= start
    }
}
